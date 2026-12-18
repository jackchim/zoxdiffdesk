import DiffCore
import Foundation
import GitKit
@testable import AppFeature
import ReviewStore
import TestSupport

/// Counts every call into git, so tests can check that a view change does not call it (M1-14).
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func hit(_ name: String) { lock.lock(); counts[name, default: 0] += 1; lock.unlock() }
    var total: Int { lock.lock(); defer { lock.unlock() }; return counts.values.reduce(0, +) }
    func count(_ name: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[name] ?? 0 }
}

struct CountingBackend: GitBackend {
    let inner: any GitBackend
    let counter: CallCounter

    func repositoryInfo() async throws -> RepositoryInfo { counter.hit("info"); return try await inner.repositoryInfo() }
    func resolve(_ rev: String) async throws -> ObjectID { counter.hit("resolve"); return try await inner.resolve(rev) }
    func log(_ revs: [String], paths: [String], skip: Int, limit: Int) async throws -> [Commit] {
        counter.hit("log"); return try await inner.log(revs, paths: paths, skip: skip, limit: limit)
    }
    func diff(from parent: ObjectID?, to commit: ObjectID, options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error> {
        counter.hit("diff"); return inner.diff(from: parent, to: commit, options: options)
    }
    func worktreeDiff(staged: Bool, options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error> {
        counter.hit("worktreeDiff"); return inner.worktreeDiff(staged: staged, options: options)
    }
    func blob(_ oid: ObjectID) async throws -> Data { counter.hit("blob"); return try await inner.blob(oid) }
    func refs() async throws -> [Ref] { counter.hit("refs"); return try await inner.refs() }
}

/// One simulated app launch: a fresh model on the same database, recent list and defaults.
@MainActor
struct Launch {
    let model: RepositoryModel
    let counter = CallCounter()
    /// Held so the environment's folder, and the database in it, outlive the model.
    let env: AppEnvironment

    init(env: AppEnvironment, watch: Bool = false) throws {
        self.env = env
        let counter = self.counter
        let opener: RepositoryOpening = { url, decision, trust in
            switch try await RepositoryOpeners.live(url, decision, trust) {
            case .opened(var repo):
                repo.backend = CountingBackend(inner: repo.backend, counter: counter)
                return .opened(repo)
            case let other: return other
            }
        }
        model = RepositoryModel(opener: opener, store: try ReviewStore(url: env.paths.reviewDatabase),
                                paths: env.paths, defaults: env.defaults, watch: watch)
    }

    /// Opens the repository and waits for the newest commit's diff.
    func open(_ url: URL) async throws -> CommitReview {
        await model.open(url)
        if let e = model.errorMessage { throw TestFailure(e) }
        return try await selected()
    }

    /// Waits for the selected commit's diff and review data.
    func selected() async throws -> CommitReview {
        guard let r = model.review else { throw TestFailure("no commit selected") }
        await r.loaded()
        if let e = r.errorMessage { throw TestFailure(e) }
        return r
    }

    /// Selects a commit by subject.
    func select(_ subject: String) async throws -> CommitReview {
        guard let c = model.commits.first(where: { $0.subject == subject }) else { throw TestFailure("no commit \(subject)") }
        model.selection = c.oid
        return try await selected()
    }
}

/// Files that outlive one launch: the review database, the recent list and preferences.
final class AppEnvironment: @unchecked Sendable {
    let directory: URL
    let paths: AppPaths
    let defaults: UserDefaults
    private let suite: String

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        paths = AppPaths(directory: directory)
        suite = "zdd-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite) ?? .standard
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }
}

struct TestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ d: String) { description = d }
}

/// Range sessions need the M2 backend features; the counter passes them through.
extension CountingBackend: ExtendedGitBackend {
    func untrackedFiles() async throws -> [GitPath] {
        counter.hit("untracked")
        return try await (inner as? any ExtendedGitBackend)?.untrackedFiles() ?? []
    }
    func untrackedDiff(_ paths: [GitPath], options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error> {
        counter.hit("untrackedDiff")
        guard let e = inner as? any ExtendedGitBackend else { return AsyncThrowingStream { $0.finish() } }
        return e.untrackedDiff(paths, options: options)
    }
    func mergeBase(_ a: ObjectID, _ b: ObjectID) async throws -> ObjectID? {
        counter.hit("mergeBase")
        guard let e = inner as? any ExtendedGitBackend else { return nil }
        return try await e.mergeBase(a, b)
    }
    func shallowBoundary() async throws -> Set<ObjectID> {
        try await (inner as? any ExtendedGitBackend)?.shallowBoundary() ?? []
    }
    func changedPaths(from parent: ObjectID?, to commit: ObjectID) async throws -> [GitPath] {
        counter.hit("changedPaths")
        return try await (inner as? any ExtendedGitBackend)?.changedPaths(from: parent, to: commit) ?? []
    }
    func diff(from parent: ObjectID?, to commit: ObjectID, options: DiffOptions,
              paths: [GitPath]) -> AsyncThrowingStream<FileDiff, any Error> {
        counter.hit("diffPaths")
        guard let e = inner as? any ExtendedGitBackend else { return AsyncThrowingStream { $0.finish() } }
        return e.diff(from: parent, to: commit, options: options, paths: paths)
    }
}

/// Staging from the working-tree view (M2-10) goes through the counter as well.
extension CountingBackend: StagingBackend {
    func stage(_ shown: FileDiff, from source: StageSource) async throws {
        counter.hit("stage")
        guard let s = inner as? any StagingBackend else { throw TestFailure("no staging") }
        try await s.stage(shown, from: source)
    }
    func unstage(_ shown: FileDiff) async throws {
        counter.hit("unstage")
        guard let s = inner as? any StagingBackend else { throw TestFailure("no staging") }
        try await s.unstage(shown)
    }
}

/// Passes the combined diff through (1.1-03), so a counted repository can show it.
extension CountingBackend: CombinedGitBackend {
    func combinedDiff(of commit: ObjectID, options: DiffOptions) async throws -> [FileDiff] {
        counter.hit("combinedDiff")
        guard let inner = inner as? any CombinedGitBackend else { throw GitError.corrupt("no combined diff") }
        return try await inner.combinedDiff(of: commit, options: options)
    }
}

/// Notes (1.1-06) pass through, so a counted repository can save and read them.
extension CountingBackend: NotesGitBackend {
    func note(ref: String, on commit: ObjectID, limit: Int) async throws -> Data? {
        counter.hit("note")
        guard let inner = inner as? any NotesGitBackend else { throw GitError.corrupt("no notes") }
        return try await inner.note(ref: ref, on: commit, limit: limit)
    }
    func setNote(ref: String, on commit: ObjectID, data: Data) async throws {
        counter.hit("setNote")
        guard let inner = inner as? any NotesGitBackend else { throw GitError.corrupt("no notes") }
        try await inner.setNote(ref: ref, on: commit, data: data)
    }
}

/// Blob sizes (1.1-07) pass through, so the image size check runs in tests.
extension CountingBackend: BlobSizeGitBackend {
    func blobSize(_ oid: ObjectID) async throws -> Int {
        counter.hit("blobSize")
        guard let inner = inner as? any BlobSizeGitBackend else { throw GitError.corrupt("no blob sizes") }
        return try await inner.blobSize(oid)
    }
}
