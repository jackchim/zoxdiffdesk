import DiffCore
import Foundation

/// Backend features added in M2 (design plan appendix A.3). They are a separate protocol
/// so that contract C1 (`GitBackend`, frozen at M1-01) and every backend written against it
/// stay unchanged.
public protocol ExtendedGitBackend: GitBackend {
    /// Untracked files that `.gitignore` and the exclude files do not hide, relative to the top
    /// level (`git ls-files -z --others --exclude-standard`). A nested repository is listed as
    /// its directory with a trailing slash, as git lists it.
    func untrackedFiles() async throws -> [GitPath]
    /// Each untracked path as a new file, in the given order.
    func untrackedDiff(_ paths: [GitPath], options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error>
    /// The best common ancestor of two commits (`git merge-base`), or `nil` when the histories
    /// are unrelated. A range review `base...head` is the diff from this commit to `head` (M2-03).
    func mergeBase(_ a: ObjectID, _ b: ObjectID) async throws -> ObjectID?
    /// Commits whose parents are not in a shallow clone (the `shallow` file); empty for a full
    /// clone. git lists them without parents, so their diff is a root diff (§4.8).
    func shallowBoundary() async throws -> Set<ObjectID>
    /// The paths a diff touches, read from the trees alone (no rename detection), so it works
    /// when blobs are missing or damaged (§4.8, partial clones).
    func changedPaths(from parent: ObjectID?, to commit: ObjectID) async throws -> [GitPath]
    /// `diff(from:to:options:)` limited to literal paths, so one unreadable file does not hide
    /// the others.
    func diff(from parent: ObjectID?, to commit: ObjectID, options: DiffOptions, paths: [GitPath]) -> AsyncThrowingStream<FileDiff, any Error>
}

extension CLIGitBackend: ExtendedGitBackend {
    /// Untracked files larger than this are shown as binary instead of being read (M2-06).
    public static let maxUntrackedBytes = 32 << 20

    public func mergeBase(_ a: ObjectID, _ b: ObjectID) async throws -> ObjectID? {
        let r = try await runner.runStatus(["merge-base", a.hex, b.hex])
        switch r.status {
        case 0:
            let hex = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let oid = ObjectID(hex: hex) else { throw GitError.corrupt("merge-base printed \(hex)") }
            return oid
        case 1 where r.stdout.isEmpty && r.stderr.isEmpty:
            return nil
        default:
            throw GitError.failed(status: r.status, stderr: r.stderr, arguments: ["merge-base", a.hex, b.hex])
        }
    }

    public func shallowBoundary() async throws -> Set<ObjectID> {
        let info = try await repositoryInfo()
        guard info.isShallow else { return [] }
        let file = info.commonDir.appendingPathComponent("shallow")
        guard let data = FileManager.default.contents(atPath: file.path) else { return [] }
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { ObjectID(hex: String($0)) })
    }

    public func changedPaths(from parent: ObjectID?, to commit: ObjectID) async throws -> [GitPath] {
        var a = ["diff-tree", "-r", "-z", "--no-commit-id", "--name-only", "--no-renames", "--no-ext-diff"]
        if let p = parent { a += [p.hex, commit.hex] } else { a += ["--root", commit.hex] }
        a.append("--")
        let out = try await runner.run(a)
        return out.split(separator: 0).map { GitPath(bytes: Array($0)) }
    }

    public func diff(from parent: ObjectID?, to commit: ObjectID, options: DiffOptions,
                     paths: [GitPath]) -> AsyncThrowingStream<FileDiff, any Error> {
        // `:(literal)` keeps names with `*` or `[` from being read as patterns. A name that is
        // not UTF-8 cannot be passed as an argument; it is left out and reported missing.
        let specs = paths.compactMap { $0.utf8String.map { ":(literal)" + $0 } }
        guard !specs.isEmpty else { return AsyncThrowingStream { $0.finish() } }
        return parsedStream(Self.diffTreeArguments(from: parent, to: commit, options: options) + specs,
                            deferring: options.deferLargeBodies ? .standard : nil)
    }

    public func untrackedFiles() async throws -> [GitPath] {
        let out = try await runner.run(["ls-files", "-z", "--others", "--exclude-standard"])
        return out.split(separator: 0).map { GitPath(bytes: Array($0)) }
    }

    /// Reads each file from the working tree; the runner's directory is the top level (the
    /// opener starts it there). Symbolic links are never followed: their target is the content.
    public func untrackedDiff(_ paths: [GitPath], options: DiffOptions = DiffOptions()) -> AsyncThrowingStream<FileDiff, any Error> {
        let (stream, cont) = AsyncThrowingStream<FileDiff, any Error>.makeStream()
        let backend = self
        let task = Task {
            do {
                let info = try await backend.repositoryInfo()
                let oidLength = info.objectFormat == "sha256" ? 64 : 40
                let noDiff = try await backend.binaryByAttribute(paths.filter { $0.bytes.last != 0x2F })
                for p in paths {
                    try Task.checkCancellation()
                    // A file deleted since it was listed is skipped; the watcher reports the change.
                    if let f = try Self.untracked(p, top: backend.runner.repo, attributeBinary: noDiff.contains(p),
                                                  oidLength: oidLength) {
                        cont.yield(f)
                    }
                }
                cont.finish()
            } catch {
                cont.finish(throwing: error)
            }
        }
        cont.onTermination = { @Sendable _ in task.cancel() }
        return stream
    }

    /// Paths whose `diff` attribute is unset (`-diff`, or the `binary` macro).
    func binaryByAttribute(_ paths: [GitPath]) async throws -> Set<GitPath> {
        guard !paths.isEmpty else { return [] }
        var input: [UInt8] = []
        for p in paths { input += p.bytes; input.append(0) }
        let out = try await runner.run(["check-attr", "-z", "--stdin", "diff"], input: .data(Data(input)))
        let fields = out.split(separator: 0, omittingEmptySubsequences: false)
        var result: Set<GitPath> = []
        var i = 0
        while i + 2 < fields.count {
            if Array(fields[i + 2]) == Array("unset".utf8) { result.insert(GitPath(bytes: Array(fields[i]))) }
            i += 3
        }
        return result
    }

    static func untracked(_ path: GitPath, top: URL, attributeBinary: Bool, oidLength: Int) throws -> FileDiff? {
        let zero = String(repeating: "0", count: oidLength)
        if path.bytes.last == 0x2F {
            // A nested repository: git shows it as a directory; there is no patch to show.
            let p = GitPath(bytes: Array(path.bytes.dropLast()))
            return FileDiff(raw: RawEntry(oldMode: "000000", newMode: "160000", oldOID: zero, newOID: zero,
                                          status: .added, scoreDigits: "", oldPath: p, newPath: p))
        }
        let full = Array(top.path.utf8) + [0x2F] + path.bytes
        let fm = FileManager.default
        let name = full.withUnsafeBufferPointer { buf in
            buf.baseAddress.map { base in
                base.withMemoryRebound(to: CChar.self, capacity: buf.count) {
                    fm.string(withFileSystemRepresentation: $0, length: buf.count)
                }
            }
        }
        guard let name else { throw GitError.failed(status: 1, stderr: "unreadable path \(path)", arguments: []) }
        guard let attrs = try? fm.attributesOfItem(atPath: name) else { return nil }
        let contents: [UInt8]
        let mode: UntrackedPatch.Mode
        var binary = attributeBinary
        if attrs[.type] as? FileAttributeType == .typeSymbolicLink {
            mode = .symlink
            contents = Array(try fm.destinationOfSymbolicLink(atPath: name).utf8)
            binary = false
        } else {
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
            mode = perms & 0o100 != 0 ? .executable : .regular
            guard let handle = FileHandle(forReadingAtPath: name) else {
                throw GitError.failed(status: 1, stderr: "cannot read \(path)", arguments: [])
            }
            defer { try? handle.close() }
            let data = try handle.read(upToCount: maxUntrackedBytes + 1) ?? Data()
            if data.count > maxUntrackedBytes {
                binary = true
                contents = Array(data.prefix(8000))
            } else {
                contents = Array(data)
            }
            binary = binary || UntrackedPatch.looksBinary(contents)
        }
        return try UntrackedPatch.file(path: path, contents: contents, mode: mode, binary: binary, oidLength: oidLength)
    }
}
