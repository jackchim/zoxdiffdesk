import Foundation

/// An in-memory `GitBackend` built from fixture data (M1-01). The UI develops and tests
/// against it without a real repository; `capture(_:)` snapshots a real repository into a
/// fixture, and the contract tests check that both backends answer the same.
public struct FakeGitBackend: GitBackend {
    public struct DiffKey: Hashable, Sendable {
        public var parent: ObjectID?
        public var commit: ObjectID
        public init(parent: ObjectID?, commit: ObjectID) { self.parent = parent; self.commit = commit }
    }

    public var info: RepositoryInfo
    /// Newest first, in the order `log` returns them (git's default order).
    public var commits: [Commit]
    public var diffs: [DiffKey: [FileDiff]]
    public var unstaged: [FileDiff]
    public var staged: [FileDiff]
    public var blobs: [ObjectID: Data]
    public var refs: [Ref]
    /// Symbolic names such as `HEAD` or `main`, resolved before object names.
    public var names: [String: ObjectID]

    public init(info: RepositoryInfo, commits: [Commit] = [], diffs: [DiffKey: [FileDiff]] = [:],
                unstaged: [FileDiff] = [], staged: [FileDiff] = [], blobs: [ObjectID: Data] = [:],
                refs: [Ref] = [], names: [String: ObjectID] = [:]) {
        self.info = info; self.commits = commits; self.diffs = diffs; self.unstaged = unstaged
        self.staged = staged; self.blobs = blobs; self.refs = refs; self.names = names
    }

    public func repositoryInfo() async throws -> RepositoryInfo { info }

    public func resolve(_ rev: String) async throws -> ObjectID {
        if let oid = names[rev] { return oid }
        let lower = rev.lowercased()
        let matches = commits.filter { $0.oid.hex.hasPrefix(lower) }
        guard lower.count >= 4, matches.count == 1 else {
            throw GitError.failed(status: 1, stderr: "", arguments: ["rev-parse", "--verify", "--quiet", "\(rev)^{commit}"])
        }
        return matches[0].oid
    }

    /// Commits reachable from `revs` (default `HEAD`), newest first, touching any of `paths`
    /// (path prefixes, compared with the first-parent diff) when paths are given.
    public func log(_ revs: [String], paths: [String], skip: Int, limit: Int) async throws -> [Commit] {
        var reachable = Set<ObjectID>()
        var stack: [ObjectID] = []
        for r in revs.isEmpty ? ["HEAD"] : revs { stack.append(try await resolve(r)) }
        let byID = Dictionary(commits.map { ($0.oid, $0) }, uniquingKeysWith: { a, _ in a })
        while let oid = stack.popLast() {
            guard reachable.insert(oid).inserted, let c = byID[oid] else { continue }
            stack.append(contentsOf: c.parents)
        }
        var out = commits.filter { reachable.contains($0.oid) }
        if !paths.isEmpty {
            out = out.filter { c in
                let files = diffs[DiffKey(parent: c.parents.first, commit: c.oid)] ?? []
                return files.contains { f in
                    [f.oldPath, f.newPath].compactMap { $0?.description }.contains { p in
                        paths.contains { p == $0 || p.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
                    }
                }
            }
        }
        return Array(out.dropFirst(skip).prefix(limit))
    }

    public func diff(from parent: ObjectID?, to commit: ObjectID, options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error> {
        let files = diffs[DiffKey(parent: parent, commit: commit)]
        return AsyncThrowingStream { c in
            if let files { for f in files { c.yield(f) }; c.finish() }
            else { c.finish(throwing: GitError.missingObject("no fixture diff \(parent?.hex ?? "root")..\(commit.hex)")) }
        }
    }

    public func worktreeDiff(staged: Bool, options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error> {
        let files = staged ? self.staged : unstaged
        return AsyncThrowingStream { c in for f in files { c.yield(f) }; c.finish() }
    }

    public func blob(_ oid: ObjectID) async throws -> Data {
        guard let d = blobs[oid] else { throw GitError.missingObject(oid.hex) }
        return d
    }

    public func refs() async throws -> [Ref] { refs }
}

extension FakeGitBackend {
    /// Snapshots up to `limit` commits of a real repository (each with its first-parent diff),
    /// its refs, its worktree diffs and every blob the diffs name.
    public static func capture(_ backend: any GitBackend, revs: [String] = ["HEAD"], limit: Int = 200,
                               options: DiffOptions = DiffOptions()) async throws -> FakeGitBackend {
        let info = try await backend.repositoryInfo()
        let commits = try await backend.log(revs, paths: [], skip: 0, limit: limit)
        var diffs: [DiffKey: [FileDiff]] = [:]
        var blobIDs = Set<String>()
        func collect(_ s: AsyncThrowingStream<FileDiff, any Error>) async throws -> [FileDiff] {
            var out: [FileDiff] = []
            for try await f in s {
                out.append(f)
                for o in [f.raw?.oldOID, f.raw?.newOID].compactMap({ $0 }) where !(ObjectID(hex: o)?.isZero ?? true) {
                    blobIDs.insert(o)
                }
            }
            return out
        }
        for c in commits {
            let p = c.parents.first
            diffs[DiffKey(parent: p, commit: c.oid)] = try await collect(backend.diff(from: p, to: c.oid, options: options))
        }
        let unstaged = try await collect(backend.worktreeDiff(staged: false, options: options))
        let staged = try await collect(backend.worktreeDiff(staged: true, options: options))
        var blobs: [ObjectID: Data] = [:]
        for hex in blobIDs {
            if let oid = ObjectID(hex: hex), let d = try? await backend.blob(oid) { blobs[oid] = d }
        }
        let refs = try await backend.refs()
        var names: [String: ObjectID] = [:]
        for r in revs { names[r] = try await backend.resolve(r) }
        for r in refs {
            let target = r.peeled ?? r.target
            names[r.name] = target
            for prefix in ["refs/heads/", "refs/tags/", "refs/remotes/"] where r.name.hasPrefix(prefix) {
                names[String(r.name.dropFirst(prefix.count))] = target
            }
        }
        return FakeGitBackend(info: info, commits: commits, diffs: diffs, unstaged: unstaged, staged: staged,
                              blobs: blobs, refs: refs, names: names)
    }
}

/// Builds a linear-history fixture from patch text, for UI previews and tests.
///
///     var b = FakeRepositoryBuilder()
///     try b.commit("Add parser", patch: "diff --git a/p.swift b/p.swift\n...")
///     let backend = b.build()
public struct FakeRepositoryBuilder: Sendable {
    private var commits: [Commit] = []
    private var diffs: [FakeGitBackend.DiffKey: [FileDiff]] = [:]
    private var blobs: [ObjectID: Data] = [:]
    private var refs: [Ref] = []
    private var counter = 0
    public var unstaged: [FileDiff] = []
    public var staged: [FileDiff] = []
    public var info: RepositoryInfo
    public var author = ("Ada Lovelace", "ada@example.invalid")
    public var startDate = Date(timeIntervalSince1970: 1_700_000_000)

    public init(path: String = "/tmp/fixture-repo") {
        let top = URL(fileURLWithPath: path)
        info = RepositoryInfo(topLevel: top, gitDir: top.appendingPathComponent(".git"),
                              commonDir: top.appendingPathComponent(".git"), isShallow: false, objectFormat: "sha1")
    }

    /// Deterministic fake object names: `0…01`, `0…02`, …
    private mutating func nextID() -> ObjectID {
        counter += 1
        let hex = String(counter, radix: 16)
        return ObjectID(hex: String(repeating: "0", count: 40 - hex.count) + hex)!
    }

    /// Appends a commit whose parent is the previous commit; `patch` is `git diff` output.
    @discardableResult
    public mutating func commit(_ subject: String, body: String = "", patch: String) throws -> ObjectID {
        let oid = nextID()
        let parent = commits.first?.oid
        let date = startDate.addingTimeInterval(Double(commits.count) * 3600)
        commits.insert(Commit(oid: oid, parents: parent.map { [$0] } ?? [], authorName: author.0,
                              authorEmail: author.1, authorDate: date, committerName: author.0,
                              committerDate: date, subject: subject, body: body), at: 0)
        diffs[FakeGitBackend.DiffKey(parent: parent, commit: oid)] = try DiffStreamParser.parse(Array(patch.utf8)).files
        return oid
    }

    public mutating func blob(_ data: Data) -> ObjectID {
        let oid = nextID()
        blobs[oid] = data
        return oid
    }

    public mutating func tag(_ name: String, at oid: ObjectID) {
        refs.append(Ref(name: "refs/tags/\(name)", target: oid))
    }

    public func build() -> FakeGitBackend {
        var names: [String: ObjectID] = [:]
        var refs = self.refs
        if let head = commits.first?.oid {
            names["HEAD"] = head
            names["main"] = head
            refs.insert(Ref(name: "refs/heads/main", target: head), at: 0)
        }
        for r in self.refs { names[r.name] = r.target; names[String(r.name.split(separator: "/").last ?? "")] = r.target }
        return FakeGitBackend(info: info, commits: commits, diffs: diffs, unstaged: unstaged, staged: staged,
                              blobs: blobs, refs: refs, names: names)
    }
}
