import DiffCore
import Foundation

/// Why a file was not staged or unstaged. Nothing was written to the index in any of these cases.
public enum StagingError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The file or its index entry changed after the diff was shown; refresh and look again.
    case changedSinceShown(GitPath)
    /// The path has a merge conflict; resolving it is left to the user's own tools.
    case unmerged(GitPath)
    /// Safe mode turned off this filter driver, so staging would store unfiltered content.
    case filterDisabled(path: GitPath, driver: String)
    /// A repository nested in the working tree; adding it would record a gitlink.
    case nestedRepository(GitPath)
    /// The path is not UTF-8 and cannot be passed to git as an argument.
    case unsupportedPath(GitPath)

    /// A stable code for the log and the error table (design plan §4.8).
    public var code: String {
        switch self {
        case .changedSinceShown: "stage.changedSinceShown"
        case .unmerged: "stage.unmerged"
        case .filterDisabled: "stage.filterDisabled"
        case .nestedRepository: "stage.nestedRepository"
        case .unsupportedPath: "stage.unsupportedPath"
        }
    }

    /// The code and the path, for the log.
    public var description: String {
        switch self {
        case .changedSinceShown(let p), .unmerged(let p), .nestedRepository(let p), .unsupportedPath(let p):
            "\(code) \(p)"
        case .filterDisabled(let p, let d): "\(code) \(p) driver=\(d)"
        }
    }
}

/// Where a file shown in the working-tree view comes from.
public enum StageSource: Sendable {
    /// A tracked file with changes that are not staged (`git diff-files`).
    case unstaged
    /// A file git does not track yet (`git ls-files --others`).
    case untracked
}

/// Per-file staging (M2-05, design plan appendix A.3 and §9.2). This is the only code in the app
/// that writes to the user's repository, so every write follows the same rules:
///
/// - **Only what was shown.** Before writing, the file is read again and compared with the diff
///   the user saw. If anything differs, nothing is written and `changedSinceShown` is thrown.
/// - **One command per write, fed on stdin.** Staging a tracked file is `git apply --cached` of
///   the patch just compared; staging an untracked file and unstaging are one
///   `git update-index -z --index-info` each. Paths travel as bytes, never as patterns.
/// - **No side effects.** Hooks, fsmonitor and transports stay off (`ProcessRunner`); the
///   working tree is never touched; repository and user config cannot change how a patch applies.
/// - **The index lock is waited for, never removed** (`IndexLock.retrying`, §4.8).
public protocol StagingBackend: Sendable {
    /// Stages the whole file `shown`, exactly as it was shown.
    func stage(_ shown: FileDiff, from source: StageSource) async throws
    /// Puts the index entries of `shown` (a staged file, `git diff-index --cached HEAD`) back to
    /// what HEAD has; the working tree keeps its content.
    func unstage(_ shown: FileDiff) async throws
}

extension CLIGitBackend: StagingBackend {
    /// Extended header lines that say which content and modes a patch is about.
    static let identityPrefixes = ["old mode ", "new mode ", "deleted file mode ", "new file mode ", "index "]

    /// The header lines of a patch block that `identityPrefixes` select, in order.
    static func identity(_ headerLines: [ArraySlice<UInt8>]) -> [[UInt8]] {
        headerLines.map(Array.init).filter { line in identityPrefixes.contains { line.starts(with: Array($0.utf8)) } }
    }

    /// The same selection for each file block of a patch: the lines after `diff --git` and
    /// before the block's body starts.
    static func identity(ofPatch patch: Data) -> [[[UInt8]]] {
        var blocks: [[[UInt8]]] = [], inHeader = false
        for line in patch.split(separator: 0x0A, omittingEmptySubsequences: false).map(Array.init) {
            if line.starts(with: Array("diff --git ".utf8)) { blocks.append([]); inHeader = true; continue }
            guard inHeader, !blocks.isEmpty else { continue }
            if line.starts(with: Array("--- ".utf8)) || line.starts(with: Array("@@".utf8))
                || line.starts(with: Array("GIT binary patch".utf8)) || line.starts(with: Array("Binary files ".utf8)) {
                inHeader = false
                continue
            }
            if identityPrefixes.contains(where: { line.starts(with: Array($0.utf8)) }) { blocks[blocks.count - 1].append(line) }
        }
        return blocks
    }

    /// `:(literal)` pathspec, so `*` and `[` in a name are not patterns.
    static func literal(_ path: GitPath) throws -> String {
        guard let s = path.utf8String, !s.contains("\0") else { throw StagingError.unsupportedPath(path) }
        return ":(literal)" + s
    }

    public func stage(_ shown: FileDiff, from source: StageSource) async throws {
        guard let raw = shown.raw else { throw GitError.badOutput("stage: a file without a raw record") }
        if raw.status == .unmerged { throw StagingError.unmerged(raw.newPath) }
        let path = raw.newPath
        try await checkFilters(path)
        switch source {
        case .unstaged: try await stageTracked(shown, path: path)
        case .untracked: try await stageUntracked(shown, path: path)
        }
    }

    /// Repository-local filter drivers that safe mode neutralised (`RepositoryTrust`).
    var disabledFilterDrivers: Set<String> {
        var out = Set<String>()
        for arg in runner.configOverrides where arg.hasPrefix("filter.") && arg.hasSuffix(".clean=") {
            out.insert(String(arg.dropFirst("filter.".count).dropLast(".clean=".count)))
        }
        return out
    }

    /// Refuses a path whose `filter` attribute names a driver that safe mode turned off: what
    /// git would store differs from what the diff showed.
    func checkFilters(_ path: GitPath) async throws {
        let disabled = disabledFilterDrivers
        guard !disabled.isEmpty else { return }
        let out = try await runner.run(["check-attr", "-z", "--stdin", "filter"], input: .data(Data(path.bytes + [0])))
        let fields = out.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if fields.count >= 3, disabled.contains(fields[2]) { throw StagingError.filterDisabled(path: path, driver: fields[2]) }
    }

    func stageTracked(_ shown: FileDiff, path: GitPath) async throws {
        let spec = try Self.literal(path)
        // `--binary` so a binary file applies too; the identity lines are the same either way.
        let patch = try await runner.run(["diff-files", "-p", "--binary", "--full-index", "--no-ext-diff",
                                          "--no-textconv", "--", spec])
        let now = Self.identity(ofPatch: patch), was = Self.identity(shown.headerLines)
        // A type change (file to symbolic link, say) is two blocks, deletion and addition, and
        // the view shows each as a file; staging either stages the change as a whole.
        let same = now == [was] || (shown.status == .typeChanged && now.count == 2 && now.contains(was))
        guard same else { throw StagingError.changedSinceShown(path) }
        // git apply also checks that the patch's old side still matches the index.
        try await IndexLock.retrying {
            _ = try await runner.run(["-c", "apply.ignoreWhitespace=no", "apply", "--cached", "--whitespace=nowarn", "-"],
                                     input: .data(patch))
        }
    }

    func stageUntracked(_ shown: FileDiff, path: GitPath) async throws {
        if path.bytes.last == 0x2F || shown.raw?.newMode == "160000" { throw StagingError.nestedRepository(path) }
        let spec = try Self.literal(path)
        guard try await indexEntries(spec, path: path).isEmpty else { throw StagingError.changedSinceShown(path) }
        let info = try await repositoryInfo()
        let oidLength = info.objectFormat == "sha256" ? 64 : 40
        let file = try Self.readUntracked(path, top: runner.repo, oidLength: oidLength, shownAsBinary: shown.isBinary)
        guard let file, file.diff.storage == shown.storage else { throw StagingError.changedSinceShown(path) }

        let oid: String
        switch file.content {
        case .bytes(let bytes):
            // A symbolic link's target is stored as it is; a file goes through the same
            // attribute-driven conversion (`core.autocrlf`, filters) as `git add`.
            let filters = file.mode == .symlink ? ["--no-filters"] : ["--path=" + String(spec.dropFirst(":(literal)".count))]
            oid = try await hashObject(["hash-object", "-w", "--stdin"] + filters, input: .data(Data(bytes)))
        case .tooLargeToHold:
            // Shown as binary from its first bytes only; git reads the file itself.
            let rel = String(spec.dropFirst(":(literal)".count))
            oid = try await hashObject(["hash-object", "-w", "--path=" + rel, "--", rel], input: .none)
        }
        var entry = Array("\(file.mode.rawValue) \(oid)\t".utf8) + path.bytes
        entry.append(0)
        try await writeIndexInfo(entry)
    }

    public func unstage(_ shown: FileDiff) async throws {
        guard let raw = shown.raw else { throw GitError.badOutput("unstage: a file without a raw record") }
        if raw.status == .unmerged { throw StagingError.unmerged(raw.newPath) }
        let info = try await repositoryInfo()
        let zero = String(repeating: "0", count: info.objectFormat == "sha256" ? 64 : 40)
        func entry(_ mode: String, _ oid: String) -> IndexEntry? { mode == "000000" ? nil : IndexEntry(mode: mode, oid: oid) }

        // What the index and HEAD must hold for each path, going by the diff that was shown.
        // A copy leaves its source alone, so only its destination is put back.
        var expected: [(path: GitPath, index: IndexEntry?, head: IndexEntry?)] = []
        switch raw.status {
        case .renamed:
            expected.append((raw.oldPath, nil, entry(raw.oldMode, raw.oldOID)))
            expected.append((raw.newPath, entry(raw.newMode, raw.newOID), nil))
        case .copied:
            expected.append((raw.newPath, entry(raw.newMode, raw.newOID), nil))
        default:
            expected.append((raw.newPath, entry(raw.newMode, raw.newOID), entry(raw.oldMode, raw.oldOID)))
        }

        let headExists = try await runner.runStatus(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"]).status == 0
        var input: [UInt8] = []
        for e in expected {
            let spec = try Self.literal(e.path)
            let index = try await indexEntries(spec, path: e.path)
            var head: IndexEntry?
            if headExists { head = try await headEntry(spec, path: e.path) }
            guard index.count <= 1, (index.first?.stage ?? 0) == 0 else { throw StagingError.unmerged(e.path) }
            guard index.first?.entry == e.index, head == e.head else { throw StagingError.changedSinceShown(e.path) }
            let line = head.map { "\($0.mode) \($0.oid)\t" } ?? "0 \(zero)\t"
            input += Array(line.utf8) + e.path.bytes
            input.append(0)
        }
        try await writeIndexInfo(input)
    }

    struct IndexEntry: Equatable {
        var mode: String
        var oid: String
    }

    /// The index entries of exactly `path` (`git ls-files -s`); more than one means a conflict.
    func indexEntries(_ spec: String, path: GitPath) async throws -> [(entry: IndexEntry, stage: Int)] {
        let out = try await runner.run(["ls-files", "-s", "-z", "--", spec])
        var result: [(entry: IndexEntry, stage: Int)] = []
        for record in out.split(separator: 0) {
            // "<mode> <oid> <stage>\t<path>"
            guard let tab = record.firstIndex(of: 0x09), Array(record[(tab + 1)...]) == path.bytes else { continue }
            let fields = String(decoding: record[..<tab], as: UTF8.self).split(separator: " ")
            guard fields.count == 3, let stage = Int(fields[2]) else { throw GitError.badOutput("ls-files: \(fields)") }
            result.append((IndexEntry(mode: String(fields[0]), oid: String(fields[1])), stage))
        }
        return result
    }

    /// HEAD's entry for exactly `path` (`git ls-tree -r`), or `nil` when HEAD has no such path.
    func headEntry(_ spec: String, path: GitPath) async throws -> IndexEntry? {
        let out = try await runner.run(["ls-tree", "-r", "-z", "HEAD", "--", spec])
        for record in out.split(separator: 0) {
            // "<mode> <type> <oid>\t<path>"
            guard let tab = record.firstIndex(of: 0x09), Array(record[(tab + 1)...]) == path.bytes else { continue }
            let fields = String(decoding: record[..<tab], as: UTF8.self).split(separator: " ")
            guard fields.count == 3 else { throw GitError.badOutput("ls-tree: \(fields)") }
            return IndexEntry(mode: String(fields[0]), oid: String(fields[2]))
        }
        return nil
    }

    func hashObject(_ args: [String], input: ProcessRunner.Input) async throws -> String {
        let out = try await runner.run(args, input: input)
        let oid = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard ObjectID(hex: oid) != nil else { throw GitError.badOutput("hash-object printed \(oid)") }
        return oid
    }

    /// One `update-index -z --index-info` call: every entry is written under one index lock.
    func writeIndexInfo(_ input: [UInt8]) async throws {
        try await IndexLock.retrying {
            _ = try await runner.run(["update-index", "-z", "--index-info"], input: .data(Data(input)))
        }
    }

    /// An untracked file read once: the diff built from these bytes is compared with the one
    /// shown, and the same bytes are staged.
    struct UntrackedRead {
        enum Content { case bytes([UInt8]), tooLargeToHold }
        var diff: FileDiff
        var mode: UntrackedPatch.Mode
        var content: Content
    }

    /// Files larger than this are not held in memory to be staged; git reads them itself.
    static let maxStagedInMemory = 256 << 20

    /// Reads an untracked path the way `untracked(_:top:attributeBinary:oidLength:)` shows it.
    /// Returns `nil` when the path is gone or is no longer a file or a symbolic link.
    static func readUntracked(_ path: GitPath, top: URL, oidLength: Int, shownAsBinary: Bool) throws -> UntrackedRead? {
        let full = Array(top.path.utf8) + [0x2F] + path.bytes
        let fm = FileManager.default
        let name = full.withUnsafeBufferPointer { buf in
            buf.baseAddress.map { base in
                base.withMemoryRebound(to: CChar.self, capacity: buf.count) {
                    fm.string(withFileSystemRepresentation: $0, length: buf.count)
                }
            }
        }
        guard let name, let attrs = try? fm.attributesOfItem(atPath: name) else { return nil }
        if attrs[.type] as? FileAttributeType == .typeSymbolicLink {
            let target = Array(try fm.destinationOfSymbolicLink(atPath: name).utf8)
            let diff = try UntrackedPatch.file(path: path, contents: target, mode: .symlink, binary: false, oidLength: oidLength)
            return UntrackedRead(diff: diff, mode: .symlink, content: .bytes(target))
        }
        guard attrs[.type] as? FileAttributeType == .typeRegular else { return nil }
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
        let mode: UntrackedPatch.Mode = perms & 0o100 != 0 ? .executable : .regular
        guard let handle = FileHandle(forReadingAtPath: name) else {
            throw GitError.failed(status: 1, stderr: "cannot read \(path)", arguments: [])
        }
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxStagedInMemory + 1) ?? Data()
        let bytes = Array(data)
        let shownBytes = bytes.count > maxUntrackedBytes ? Array(bytes.prefix(8000)) : bytes
        // A file shown as binary (git's NUL test, the `-diff` attribute or its size) is compared
        // by its path and mode alone; the attribute changes only how it is shown.
        let binary = shownAsBinary || bytes.count > maxUntrackedBytes || UntrackedPatch.looksBinary(shownBytes)
        let diff = try UntrackedPatch.file(path: path, contents: shownBytes, mode: mode, binary: binary, oidLength: oidLength)
        return UntrackedRead(diff: diff, mode: mode,
                             content: bytes.count > maxStagedInMemory ? .tooLargeToHold : .bytes(bytes))
    }
}
