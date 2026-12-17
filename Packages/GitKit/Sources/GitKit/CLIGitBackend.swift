import Foundation

/// `GitBackend` on top of the git command line (decision D2). Uses plumbing commands only.
public struct CLIGitBackend: GitBackend {
    public let runner: ProcessRunner
    /// When set, `blob(_:)` goes through long-lived `cat-file --batch` processes (M1-06).
    public let blobPool: CatFilePool?

    public init(runner: ProcessRunner, blobPool: CatFilePool? = nil) {
        self.runner = runner
        self.blobPool = blobPool
    }

    public init(git: GitExecutable, repo: URL, configOverrides: [String] = [], blobPoolSize: Int = 0) {
        let runner = ProcessRunner(git: git.url, repo: repo, configOverrides: configOverrides)
        self.init(runner: runner, blobPool: blobPoolSize > 0 ? CatFilePool(runner: runner, size: blobPoolSize) : nil)
    }

    // MARK: Repository

    public func repositoryInfo() async throws -> RepositoryInfo {
        let out = try await runner.run(["rev-parse", "--show-toplevel", "--git-dir", "--git-common-dir",
                                        "--is-shallow-repository", "--show-object-format"])
        let lines = String(decoding: out, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 5 else { throw GitError.badOutput("rev-parse: \(lines)") }
        func url(_ s: Substring) -> URL {
            s.hasPrefix("/") ? URL(fileURLWithPath: String(s)) : runner.repo.appendingPathComponent(String(s))
        }
        return RepositoryInfo(topLevel: url(lines[0]), gitDir: url(lines[1]).standardizedFileURL,
                              commonDir: url(lines[2]).standardizedFileURL,
                              isShallow: lines[3] == "true", objectFormat: String(lines[4]))
    }

    public func resolve(_ rev: String) async throws -> ObjectID {
        try Self.checkRevision(rev)
        let out = try await runner.run(["rev-parse", "--verify", "--quiet", "\(rev)^{commit}"])
        let s = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let oid = ObjectID(hex: s) else { throw GitError.badOutput("rev-parse: \(s)") }
        return oid
    }

    /// Revisions come from the UI; never let one be read as an option.
    static func checkRevision(_ rev: String) throws {
        if rev.isEmpty || rev.hasPrefix("-") || rev.contains("\0") { throw GitError.invalidObjectID(rev) }
    }

    // MARK: History

    public static let logFormat = "%H%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%cn%x1f%ct%x1f%s%x1f%b"

    public func log(_ revs: [String], paths: [String] = [], skip: Int = 0, limit: Int = 500) async throws -> [Commit] {
        for r in revs { try Self.checkRevision(r) }
        return try LogParser.parse(try await runner.run(Self.logArguments(revs, paths: paths, skip: skip, limit: limit)))
    }

    /// Arguments for one page of `log`, in git's default order (newest commit date first).
    ///
    /// No `--topo-order` or `--date-order`: both make git walk the whole history before it
    /// prints the first commit unless it can use a commit-graph file, which a fresh clone lacks
    /// and a shallow clone can't use. The default order streams, so the first page costs the
    /// same in a repository of any size; it is fixed for a given set of refs, so `--skip`
    /// pages join up (docs/M2-decisions.md).
    public static func logArguments(_ revs: [String], paths: [String], skip: Int, limit: Int) -> [String] {
        var args = ["log", "-z", "--format=\(logFormat)",
                    "--skip=\(skip)", "--max-count=\(limit)", "--end-of-options"]
        args += revs.isEmpty ? ["HEAD"] : revs
        args += ["--"] + paths
        return args
    }

    public func refs() async throws -> [Ref] {
        let out = try await runner.run(["for-each-ref",
            "--format=%(refname)%00%(objectname)%00%(*objectname)%00%(upstream:short)"])
        return try RefParser.parse(out)
    }

    // MARK: Diffs

    public static func diffTreeArguments(from parent: ObjectID?, to commit: ObjectID, options o: DiffOptions) -> [String] {
        var a = ["diff-tree", "-p", "--raw", "-z", "--no-commit-id", "--full-index",
                 "--no-ext-diff", "--no-textconv",
                 "-M\(o.renameThreshold)%", "--diff-algorithm=\(o.algorithm.rawValue)", "-U\(o.context)"]
        if o.ignoreWhitespace { a.append("-w") }
        if let p = parent { a += [p.hex, commit.hex] } else { a += ["--root", commit.hex] }
        a.append("--")
        return a
    }

    /// `--numstat -z` with the same pair, renames and algorithm as `diffTreeArguments`; the
    /// counts must agree with the parsed patch (M1-04) and feed the file tree (M1-13).
    public static func numstatArguments(from parent: ObjectID?, to commit: ObjectID, options o: DiffOptions) -> [String] {
        var a = ["diff-tree", "--numstat", "-z", "--no-commit-id", "--no-ext-diff", "--no-textconv",
                 "-M\(o.renameThreshold)%", "--diff-algorithm=\(o.algorithm.rawValue)"]
        if o.ignoreWhitespace { a.append("-w") }
        if let p = parent { a += [p.hex, commit.hex] } else { a += ["--root", commit.hex] }
        a.append("--")
        return a
    }

    /// `diff-index --cached HEAD` (staged) or `diff-files` (not staged). `-0` lists a conflicted
    /// path as unmerged, with no patch, instead of a combined diff the parser does not read.
    /// - Parameter base: what staged changes are compared with: HEAD, or the empty tree before
    ///   the first commit.
    public static func worktreeArguments(staged: Bool, options o: DiffOptions, base: String = "HEAD") -> [String] {
        var a = staged
            ? ["diff-index", "--cached", "-p", "--raw", "-z", "--full-index", "--no-ext-diff", "--no-textconv",
               "-M\(o.renameThreshold)%"]
            : ["diff-files", "-0", "-p", "--raw", "-z", "--full-index", "--no-ext-diff", "--no-textconv"]
        a += ["--diff-algorithm=\(o.algorithm.rawValue)", "-U\(o.context)"]
        if o.ignoreWhitespace { a.append("-w") }
        if staged { a.append(base) }
        a.append("--")
        return a
    }

    public func diff(from parent: ObjectID?, to commit: ObjectID, options: DiffOptions = DiffOptions()) -> AsyncThrowingStream<FileDiff, any Error> {
        parsedStream(Self.diffTreeArguments(from: parent, to: commit, options: options),
                     deferring: options.deferLargeBodies ? .standard : nil)
    }

    public func worktreeDiff(staged: Bool, options: DiffOptions = DiffOptions()) -> AsyncThrowingStream<FileDiff, any Error> {
        let limit: LargeFileLimit? = options.deferLargeBodies ? .standard : nil
        if staged { return stagedDiff(options: options, deferring: limit) }
        let stream = parsedStream(Self.worktreeArguments(staged: false, options: options), deferring: limit)
        // Under -w a file with only whitespace changes also comes without a patch; keep those.
        guard !options.ignoreWhitespace else { return stream }
        return Self.filtered(stream) { !Self.isStatOnly($0) }
    }

    /// The index against HEAD. Before the first commit there is no HEAD, so everything in the
    /// index is compared with the empty tree and shows as added (M2-10).
    func stagedDiff(options: DiffOptions, deferring limit: LargeFileLimit?) -> AsyncThrowingStream<FileDiff, any Error> {
        let (out, cont) = AsyncThrowingStream<FileDiff, any Error>.makeStream()
        let backend = self
        let task = Task {
            do {
                let base = try await backend.stagedBase()
                let args = Self.worktreeArguments(staged: true, options: options, base: base)
                for try await f in backend.parsedStream(args, deferring: limit) { cont.yield(f) }
                cont.finish()
            } catch {
                cont.finish(throwing: error)
            }
        }
        cont.onTermination = { @Sendable _ in task.cancel() }
        return out
    }

    /// "HEAD", or the empty tree's object name when HEAD has no commit yet. The empty tree is
    /// hashed without writing it.
    func stagedBase() async throws -> String {
        let head = try await runner.runStatus(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"])
        if head.status == 0 { return "HEAD" }
        let out = try await runner.run(["hash-object", "-t", "tree", "--stdin"], input: .data(Data()))
        let hex = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard ObjectID(hex: hex) != nil else { throw GitError.badOutput("hash-object printed \(hex)") }
        return hex
    }

    /// `diff-files` lists a file whose stat data in the index is stale but whose content and
    /// mode are unchanged as a raw record with no patch: after `touch`, or after an index entry
    /// was written without stat data (staging, M2-05). `git status` refreshes these away; the
    /// app never writes the index to do that, so it leaves them out instead.
    static func isStatOnly(_ f: FileDiff) -> Bool {
        guard f.gitHeaderRange == nil, let raw = f.raw else { return false }
        return raw.status == .modified && raw.oldMode == raw.newMode
    }

    /// The files of `stream` that `keep` accepts. Cancelling the result cancels `stream`.
    static func filtered(_ stream: AsyncThrowingStream<FileDiff, any Error>,
                         keep: @escaping @Sendable (FileDiff) -> Bool) -> AsyncThrowingStream<FileDiff, any Error> {
        let (out, cont) = AsyncThrowingStream<FileDiff, any Error>.makeStream()
        let task = Task {
            do {
                for try await f in stream where keep(f) { cont.yield(f) }
                cont.finish()
            } catch {
                cont.finish(throwing: error)
            }
        }
        cont.onTermination = { @Sendable _ in task.cancel() }
        return out
    }

    /// Feeds git's stdout to the parser chunk by chunk; files are yielded as soon as they are
    /// complete. Cancelling the consumer cancels the task, which terminates git.
    func parsedStream(_ args: [String], deferring limit: LargeFileLimit? = nil) -> AsyncThrowingStream<FileDiff, any Error> {
        let (stream, cont) = AsyncThrowingStream<FileDiff, any Error>.makeStream()
        let runner = self.runner
        let task = Task {
            var parser = DiffStreamParser(deferringBodiesOver: limit)
            do {
                for try await chunk in runner.stream(args) {
                    for f in try parser.feed(chunk) { cont.yield(f) }
                }
                try Task.checkCancellation()
                for f in try parser.finish() { cont.yield(f) }
                cont.finish()
            } catch {
                cont.finish(throwing: error)
            }
        }
        cont.onTermination = { @Sendable _ in task.cancel() }
        return stream
    }

    /// Collects a whole diff (convenience for tests and tools).
    public func collect(_ s: AsyncThrowingStream<FileDiff, any Error>) async throws -> [FileDiff] {
        var files: [FileDiff] = []
        for try await f in s { files.append(f) }
        return files
    }

    // MARK: Objects

    public func blob(_ oid: ObjectID) async throws -> Data {
        if let pool = blobPool { return try await pool.blob(oid) }
        return try await runner.run(["cat-file", "blob", oid.hex])
    }
}

// MARK: - Output parsers

enum LogParser {
    static func parse(_ data: Data) throws -> [Commit] {
        var commits: [Commit] = []
        for rec in data.split(separator: 0, omittingEmptySubsequences: true) {
            let f = rec.split(separator: 0x1F, maxSplits: 8, omittingEmptySubsequences: false)
            guard f.count == 9, let oid = ObjectID(hex: String(decoding: f[0], as: UTF8.self)) else {
                throw GitError.badOutput("log record: \(String(decoding: rec.prefix(80), as: UTF8.self))")
            }
            func s(_ i: Int) -> String { String(decoding: f[i], as: UTF8.self) }
            func date(_ i: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(s(i)) ?? 0) }
            let parents = s(1).split(separator: " ").compactMap { ObjectID(hex: $0) }
            var body = s(8)
            while body.hasSuffix("\n") { body.removeLast() }
            commits.append(Commit(oid: oid, parents: parents, authorName: s(2), authorEmail: s(3),
                                  authorDate: date(4), committerName: s(5), committerDate: date(6),
                                  subject: s(7), body: body))
        }
        return commits
    }
}

enum RefParser {
    static func parse(_ data: Data) throws -> [Ref] {
        var refs: [Ref] = []
        for line in data.split(separator: 10, omittingEmptySubsequences: true) {
            let f = line.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard f.count == 4, let target = ObjectID(hex: f[1]) else {
                throw GitError.badOutput("for-each-ref: \(String(decoding: line, as: UTF8.self))")
            }
            refs.append(Ref(name: f[0], target: target, peeled: ObjectID(hex: f[2]),
                            upstream: f[3].isEmpty ? nil : f[3]))
        }
        return refs
    }
}
