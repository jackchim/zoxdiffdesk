import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// M2-23: the git side of the error table (design plan §4.8, table "出错与降级处理"). Each test
/// builds the situation with real git; the app-level behaviour is in AppFeature's ErrorTableTests.
@Suite(.timeLimit(.minutes(3)))
struct ErrorTableGitTests {
    private func oid(_ repo: TestRepo, _ rev: String) throws -> ObjectID {
        let hex = try repo.output(["rev-parse", rev]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let o = ObjectID(hex: hex) else { throw TestFailure("bad oid \(hex)") }
        return o
    }

    /// Row "浅克隆": the boundary commit is listed without parents and diffs as a root commit.
    @Test func shallowCloneBoundary() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n"); try repo.commit("one")
        try repo.write("a.txt", "2\n"); try repo.write("b.txt", "b\n"); try repo.commit("two")
        try repo.write("a.txt", "3\n"); try repo.commit("three")
        let shallow = try repo.clone(as: "shallow", extra: ["--depth", "2"])
        let backend = CLIGitBackend(git: try await locateGit(), repo: shallow)
        #expect(try await backend.repositoryInfo().isShallow)
        let log = try await backend.log(["HEAD"], paths: [], skip: 0, limit: 10)
        #expect(log.map(\.subject) == ["three", "two"])
        let boundary = try await backend.shallowBoundary()
        #expect(boundary == [log[1].oid])
        #expect(log[1].parents.isEmpty)
        let files = try await backend.collect(backend.diff(from: nil, to: log[1].oid, options: DiffOptions()))
        #expect(files.map { $0.raw?.status } == [.added, .added])
        // A full clone has no boundary.
        #expect(try await CLIGitBackend(git: try await locateGit(), repo: repo.url).shallowBoundary().isEmpty)
    }

    /// Row "部分克隆缺少对象": the whole diff fails, but each path can be tried alone and only the
    /// path whose blob is missing fails. Nothing is fetched.
    @Test func partialCloneMissingBlob() async throws {
        let repo = try TestRepo()
        try repo.run(["config", "uploadpack.allowFilter", "true"])
        try repo.write("a.txt", "old a\n"); try repo.write("b.txt", "b\n"); try repo.commit("one")
        try repo.write("a.txt", "new a\n"); try repo.write("c.txt", "c\n"); try repo.commit("two")
        let partial = try repo.clone(as: "partial", extra: ["--filter=blob:none"])
        let backend = CLIGitBackend(git: try await locateGit(), repo: partial)
        let head = try await backend.resolve("HEAD")
        let parent = try await backend.resolve("HEAD~1")
        do {
            _ = try await backend.collect(backend.diff(from: parent, to: head, options: DiffOptions()))
            Issue.record("expected the old blob of a.txt to be missing")
        } catch let e as GitError {
            #expect(e.isObjectLevel, "\(e)")
        }
        let paths = try await backend.changedPaths(from: parent, to: head)
        #expect(paths.map(\.description) == ["a.txt", "c.txt"])
        let c = try await backend.collect(backend.diff(from: parent, to: head, options: DiffOptions(), paths: [paths[1]]))
        #expect(c.map { $0.raw?.newPath.description } == ["c.txt"])
        do {
            _ = try await backend.collect(backend.diff(from: parent, to: head, options: DiffOptions(), paths: [paths[0]]))
            Issue.record("expected a.txt to fail")
        } catch let e as GitError {
            #expect(e.isObjectLevel, "\(e)")
        }
        // Still missing: the failed reads fetched nothing.
        let a = try repo.output(["rev-parse", "HEAD~1:a.txt"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let check = try TestRepo.exec(repo.git, ["-c", "protocol.allow=never", "cat-file", "-e", a], cwd: partial,
                                      env: ["GIT_NO_LAZY_FETCH": "1"])
        #expect(check.0 != 0)
    }

    /// Row "对象或仓库损坏": a damaged blob fails only the commit and the file that use it.
    @Test func corruptLooseObject() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n"); try repo.commit("one")
        try repo.write("b.txt", "only in two\n"); try repo.commit("two")
        // Changed again, so git can't read the damaged version from the working tree instead.
        try repo.write("b.txt", "three\n"); try repo.commit("three")
        let blob = try repo.output(["rev-parse", "HEAD~1:b.txt"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let file = repo.url.appendingPathComponent(".git/objects/\(blob.prefix(2))/\(blob.dropFirst(2))")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try Data("this is not a zlib stream".utf8).write(to: file)

        let backend = CLIGitBackend(git: try await locateGit(), repo: repo.url)
        let one = try oid(repo, "HEAD~2"), two = try oid(repo, "HEAD~1")
        let ok = try await backend.collect(backend.diff(from: nil, to: one, options: DiffOptions()))
        #expect(ok.count == 1)
        do {
            _ = try await backend.collect(backend.diff(from: one, to: two, options: DiffOptions()))
            Issue.record("expected the damaged blob to fail")
        } catch let e as GitError {
            #expect(e.code == "git.corrupt", "\(e)")
        }
        #expect(try await backend.changedPaths(from: one, to: two).map(\.description) == ["b.txt"])
    }

    /// Row "索引被锁": read commands work while another process holds index.lock, and the lock
    /// file is left alone.
    @Test func readsIgnoreIndexLock() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n"); try repo.commit("one")
        try repo.write("a.txt", "2\n"); try repo.commit("two")
        try repo.write("a.txt", "3\n")   // an unstaged change, so the working tree is read too
        let lock = IndexLock.file(gitDir: repo.url.appendingPathComponent(".git"))
        try Data().write(to: lock)
        let backend = CLIGitBackend(git: try await locateGit(), repo: repo.url)
        #expect(try await backend.log(["HEAD"], paths: [], skip: 0, limit: 5).count == 2)
        let head = try oid(repo, "HEAD"), parent = try oid(repo, "HEAD~1")
        #expect(try await backend.collect(backend.diff(from: parent, to: head, options: DiffOptions())).count == 1)
        #expect(try await backend.collect(backend.worktreeDiff(staged: false, options: DiffOptions())).count == 1)
        #expect(FileManager.default.fileExists(atPath: lock.path))
        // A command that needs the lock is classified so staging can wait and retry.
        await #expect(throws: GitError.indexLocked) { _ = try await backend.runner.run(["add", "a.txt"]) }
        #expect(FileManager.default.fileExists(atPath: lock.path))
    }

    @Test func indexLockRetriesThreeTimes() async throws {
        let calls = Counter()
        let value = try await IndexLock.retrying(interval: .milliseconds(1)) {
            if calls.next() < 3 { throw GitError.indexLocked }
            return "staged"
        }
        #expect(value == "staged" && calls.value == 4)   // three failures, then success
        let always = Counter()
        await #expect(throws: GitError.indexLocked) {
            _ = try await IndexLock.retrying(interval: .milliseconds(1)) { () async throws -> Int in
                _ = always.next(); throw GitError.indexLocked
            }
        }
        #expect(always.value == 1 + IndexLock.retries)
        // Other errors are not retried.
        let other = Counter()
        await #expect(throws: GitError.notARepository) {
            _ = try await IndexLock.retrying(interval: .milliseconds(1)) { () async throws -> Int in
                _ = other.next(); throw GitError.notARepository
            }
        }
        #expect(other.value == 1)
    }

    @Test func lazyFetchMessagesMeanMissingObjects() {
        #expect(GitError.classify(status: 128, stderr: "error: lazy fetching disabled; some objects may not be available\nfatal: unable to read 1234", arguments: []).code == "git.missingObject")
        #expect(GitError.classify(status: 128, stderr: "fatal: could not fetch 1234 from promisor remote", arguments: []).code == "git.missingObject")
        #expect(GitError.classify(status: 128, stderr: "error: inflate: data stream error (incorrect header check)\nerror: unable to unpack 22de header\nfatal: unable to read 22de", arguments: []).code == "git.corrupt")
        #expect(!GitError.notARepository.isObjectLevel)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var value = 0
    /// Counts a call; returns the count before it.
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value - 1 }
}

private struct TestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ d: String) { description = d }
}
