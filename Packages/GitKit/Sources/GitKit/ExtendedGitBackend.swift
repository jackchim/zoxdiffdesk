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
