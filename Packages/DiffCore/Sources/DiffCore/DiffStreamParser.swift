import Foundation

public enum DiffParseError: Error, Equatable, Sendable {
    case badRawRecord(String)
    case badHunkHeader(String)
    case unexpectedLine(String)
    case truncatedHunk(file: String)
}

/// Incremental parser for the output of
/// `git diff-tree -p --raw -z --full-index …` (design plan §6.2).
///
/// Input arrives in arbitrary chunks. The NUL-separated `--raw` summary comes first, then one
/// `diff --git` block per file. Hunks end when the counts in the `@@` header are used up, never by
/// looking at line prefixes, so content that itself starts with `diff --git` cannot confuse it.
/// Paths are taken from the raw summary, which needs no unquoting.
public struct DiffStreamParser: Sendable {
    private enum Phase: Sendable { case start, raw, patch }
    private enum RawExpect: Sendable { case meta, path1, path2 }
    private enum State: Sendable { case header, hunk(oldLeft: Int, newLeft: Int) }

    public private(set) var rawEntries: [RawEntry] = []

    private var phase = Phase.start
    private var rawExpect = RawExpect.meta
    private var pendingMeta: (oldMode: String, newMode: String, oldOID: String, newOID: String,
                              status: FileStatus, score: String)?
    private var pendingPath1: GitPath?

    private var buffer: [UInt8] = []
    private var state = State.header
    private var current: FileDiff?
    private var oldLine = 0, newLine = 0

    /// Raw entries not yet matched to a patch block, by index into `rawEntries`.
    private var unmatched: [Int] = []
    /// Type changes are printed as two blocks (deletion + creation); remember the first half.
    private var typeChangeHalfSeen: Set<Int> = []

    private var output: [FileDiff] = []

    /// Past this limit the current file keeps only its hunk headers and storage (§6.2).
    private let deferLimit: LargeFileLimit?
    /// Counts for the current file, kept so a deferred file still knows its size.
    private var additions = 0, deletions = 0, lineCount = 0

    /// - Parameter limit: when set, a file whose changed lines or patch bytes pass the limit
    ///   is returned with `deferred` set and no lines; `FileDiff.loadingDeferredLines()` parses
    ///   them later. Hunk counts are still checked, so a truncated patch is still an error.
    public init(deferringBodiesOver limit: LargeFileLimit? = nil) {
        deferLimit = limit
    }

    /// Feed the next chunk; returns files whose blocks are complete.
    public mutating func feed(_ chunk: some Sequence<UInt8>) throws -> [FileDiff] {
        buffer.append(contentsOf: chunk)
        try drain(final: false)
        defer { output.removeAll(keepingCapacity: true) }
        return output
    }

    /// Signal end of input; returns the remaining files.
    public mutating func finish() throws -> [FileDiff] {
        try drain(final: true)
        try closeCurrent()
        for i in unmatched where !typeChangeHalfSeen.contains(i) {
            output.append(FileDiff(raw: rawEntries[i]))
        }
        unmatched.removeAll()
        defer { output.removeAll() }
        return output
    }

    /// Convenience: parse a complete buffer.
    public static func parse(_ bytes: some Sequence<UInt8>) throws -> DiffResult {
        var p = DiffStreamParser()
        var files = try p.feed(bytes)
        files += try p.finish()
        return DiffResult(rawEntries: p.rawEntries, files: files)
    }

    // MARK: - Driving

    private mutating func drain(final: Bool) throws {
        var pos = 0
        defer { if pos > 0 { buffer.removeFirst(pos) } }
        while pos < buffer.count {
            switch phase {
            case .start:
                // Patch-only input (no raw summary) starts directly with "diff --git".
                phase = buffer[pos] == UInt8(ascii: ":") ? .raw : .patch
            case .raw:
                guard let nul = buffer[pos...].firstIndex(of: 0) else {
                    if final, pos < buffer.count { throw DiffParseError.badRawRecord(String(decoding: buffer[pos...], as: UTF8.self)) }
                    return
                }
                try rawToken(buffer[pos..<nul])
                pos = nul + 1
            case .patch:
                if let nl = buffer[pos...].firstIndex(of: 10) {
                    try patchLine(buffer[pos..<nl])
                    pos = nl + 1
                } else {
                    if final { try patchLine(buffer[pos...]); pos = buffer.count }
                    return
                }
            }
        }
    }

    // MARK: - Raw summary

    private mutating func rawToken(_ tok: ArraySlice<UInt8>) throws {
        switch rawExpect {
        case .meta:
            if tok.isEmpty { phase = .patch; return }    // separator between summary and patches
            pendingMeta = try Self.parseMeta(tok)
            rawExpect = .path1
        case .path1:
            let path = GitPath(bytes: Array(tok))
            pendingPath1 = path
            if pendingMeta?.status.hasTwoPaths == true { rawExpect = .path2 } else { commitRaw(old: path, new: path) }
        case .path2:
            commitRaw(old: pendingPath1 ?? GitPath(bytes: []), new: GitPath(bytes: Array(tok)))
        }
    }

    private mutating func commitRaw(old: GitPath, new: GitPath) {
        guard let m = pendingMeta else { return }
        rawEntries.append(RawEntry(oldMode: m.oldMode, newMode: m.newMode, oldOID: m.oldOID, newOID: m.newOID,
                                   status: m.status, scoreDigits: m.score,
                                   oldPath: old, newPath: new))
        unmatched.append(rawEntries.count - 1)
        pendingMeta = nil; pendingPath1 = nil; rawExpect = .meta
    }

    static func parseMeta(_ tok: ArraySlice<UInt8>) throws -> (String, String, String, String, FileStatus, String) {
        let s = String(decoding: tok, as: UTF8.self)
        let f = s.split(separator: " ", omittingEmptySubsequences: false)
        // git writes the record in ASCII: modes, object names, an upper-case status letter and
        // a decimal score. Anything else would not survive re-serialisation (found by M2-20).
        guard tok.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }), f.count == 5, f[0].hasPrefix(":"),
              let letter = f[4].utf8.first, (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(letter),
              f[4].utf8.dropFirst().allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else {
            throw DiffParseError.badRawRecord(s)
        }
        let digits = String(f[4].dropFirst())
        let score = Int(digits)
        let status: FileStatus
        switch letter {
        case UInt8(ascii: "A"): status = .added
        case UInt8(ascii: "D"): status = .deleted
        case UInt8(ascii: "M"): status = digits.isEmpty ? .modified : .other(letter: letter, score: score)
        case UInt8(ascii: "T"): status = .typeChanged
        case UInt8(ascii: "U"): status = .unmerged
        case UInt8(ascii: "X"): status = .unknown
        case UInt8(ascii: "R"): status = .renamed(score: score ?? 0)
        case UInt8(ascii: "C"): status = .copied(score: score ?? 0)
        default: status = .other(letter: letter, score: score)
        }
        return (String(f[0].dropFirst()), String(f[1]), String(f[2]), String(f[3]), status, digits)
    }

    // MARK: - Patch text

    private mutating func patchLine(_ line: ArraySlice<UInt8>) throws {
        // A conflicted path has a raw record but no patch block: `diff-index` and `diff-files -0`
        // print "* Unmerged path <path>" in its place (M2-05). The raw record becomes a file of
        // its own, like any raw record without a block.
        if line.starts(with: Self.unmergedPath), !isInHunk {
            try closeCurrent()
            return
        }
        if case .header = state, line.starts(with: Self.diffGit) {
            try closeCurrent()
            additions = 0; deletions = 0; lineCount = 0
            var f = FileDiff(raw: nil)
            let r = Self.append(line, to: &f)
            f.gitHeaderRange = r
            f.raw = matchRaw(header: line)
            current = f
            return
        }
        guard current != nil else {
            if line.isEmpty { return }
            throw DiffParseError.unexpectedLine(String(decoding: line, as: UTF8.self))
        }
        let r = Self.append(line, to: &current!)

        switch state {
        case .header:
            if line.starts(with: Self.hunkMark) {
                let h = try Self.parseHunkHeader(line, base: r.lowerBound)
                current!.hunks.append(h)
                oldLine = h.oldStart; newLine = h.newStart
                if h.oldCount > 0 || h.newCount > 0 { state = .hunk(oldLeft: h.oldCount, newLeft: h.newCount) }
            } else if line.first == UInt8(ascii: "\\") {
                markNoNewline()
            } else {
                current!.headerRanges.append(r)
                if line.starts(with: Self.binaryFiles) { current!.isBinary = true }
            }
        case .hunk(var oldLeft, var newLeft):
            let textRange = (r.lowerBound + (line.isEmpty ? 0 : 1))..<r.upperBound
            switch line.first {
            case UInt8(ascii: " "), nil:   // nil: an empty context line (diff.suppressBlankEmpty)
                addLine(.context, old: oldLine, new: newLine, textRange)
                oldLine += 1; newLine += 1; oldLeft -= 1; newLeft -= 1
            case UInt8(ascii: "-"):
                addLine(.deletion, old: oldLine, new: nil, textRange)
                oldLine += 1; oldLeft -= 1
            case UInt8(ascii: "+"):
                addLine(.addition, old: nil, new: newLine, textRange)
                newLine += 1; newLeft -= 1
            case UInt8(ascii: "\\"):
                markNoNewline()
            default:
                throw DiffParseError.unexpectedLine(String(decoding: line, as: UTF8.self))
            }
            state = (oldLeft <= 0 && newLeft <= 0) ? .header : .hunk(oldLeft: oldLeft, newLeft: newLeft)
        }
    }

    private static func append(_ line: ArraySlice<UInt8>, to f: inout FileDiff) -> Range<Int> {
        let start = f.storage.count
        f.storage.append(contentsOf: line)
        f.storage.append(10)
        return start..<(start + line.count)
    }

    private var isInHunk: Bool {
        if case .hunk = state { return true }
        return false
    }

    private mutating func addLine(_ kind: DiffLine.Kind, old: Int?, new: Int?, _ range: Range<Int>) {
        switch kind {
        case .addition: additions += 1
        case .deletion: deletions += 1
        case .context: break
        }
        lineCount += 1
        guard current?.deferred == nil, let i = current?.hunks.indices.last else { return }
        current?.hunks[i].lines.append(DiffLine(kind: kind, oldNumber: old, newNumber: new, textRange: range))
        if let limit = deferLimit, let bytes = current?.storage.count,
           limit.isExceeded(changedLines: additions + deletions, patchBytes: bytes) {
            // Drop the lines parsed so far; only the counts are kept from here on.
            current?.deferred = DeferredBody(additions: 0, deletions: 0, lineCount: 0)
            for h in 0...i { current?.hunks[h].lines = [] }
        }
    }

    private mutating func markNoNewline() {
        guard current?.deferred == nil,
              let hi = current?.hunks.indices.last, let li = current?.hunks[hi].lines.indices.last else { return }
        current?.hunks[hi].lines[li].noNewlineAtEnd = true
    }

    /// Emits the current file. It is taken out of `current` first, so filling in its counts
    /// does not copy a large storage buffer.
    private mutating func closeCurrent() throws {
        guard var f = current else { return }
        current = nil
        if case .hunk = state {
            state = .header
            throw DiffParseError.truncatedHunk(file: f.gitHeaderRange.map { String(decoding: f.storage[$0], as: UTF8.self) } ?? "?")
        }
        if f.deferred != nil {
            f.deferred = DeferredBody(additions: additions, deletions: deletions, lineCount: lineCount)
        }
        output.append(f)
    }

    /// Finds the raw record this `diff --git` line belongs to. Records before it that have no
    /// patch block of their own are emitted as header-less files.
    private mutating func matchRaw(header: ArraySlice<UInt8>) -> RawEntry? {
        for (qi, ri) in unmatched.enumerated() {
            let e = rawEntries[ri]
            guard Array(header) == Self.expectedHeader(e) else { continue }
            for orphan in unmatched[..<qi] where !typeChangeHalfSeen.contains(orphan) {
                output.append(FileDiff(raw: rawEntries[orphan]))
            }
            if e.status == .typeChanged && !typeChangeHalfSeen.contains(ri) {
                typeChangeHalfSeen.insert(ri)
                unmatched.removeFirst(qi)
            } else {
                unmatched.removeFirst(qi + 1)
            }
            return e
        }
        return nil
    }

    static func expectedHeader(_ e: RawEntry) -> [UInt8] {
        Array("diff --git ".utf8) + GitQuote.cQuote(Array("a/".utf8) + e.oldPath.bytes)
            + [0x20] + GitQuote.cQuote(Array("b/".utf8) + e.newPath.bytes)
    }

    // MARK: - Hunk header

    /// Parses `@@ -a[,b] +c[,d] @@<section>`; `base` is the line's offset in the file storage.
    static func parseHunkHeader(_ line: ArraySlice<UInt8>, base: Int) throws -> Hunk {
        var i = line.startIndex
        func fail() -> DiffParseError { .badHunkHeader(String(decoding: line, as: UTF8.self)) }
        func expect(_ s: String) throws {
            for b in s.utf8 { guard i < line.endIndex, line[i] == b else { throw fail() }; i += 1 }
        }
        // git keeps line numbers in an `int`; anything larger is not git's output (and would
        // overflow the arithmetic on line numbers further on).
        func number() throws -> Int {
            var n = 0, digits = 0
            while i < line.endIndex, line[i] >= 0x30, line[i] <= 0x39 {
                let d = Int(line[i] - 0x30)
                guard n <= (Int(Int32.max) - d) / 10 else { throw fail() }
                n = n * 10 + d; i += 1; digits += 1
            }
            guard digits > 0 else { throw fail() }
            return n
        }
        func range() throws -> (Int, Int) {
            let s = try number()
            if i < line.endIndex, line[i] == UInt8(ascii: ",") { i += 1; return (s, try number()) }
            return (s, 1)
        }
        try expect("@@ -"); let (os, oc) = try range()
        try expect(" +");   let (ns, nc) = try range()
        try expect(" @@")
        let secStart = base + (i - line.startIndex)
        let secEnd = base + line.count
        return Hunk(oldStart: os, oldCount: oc, newStart: ns, newCount: nc, sectionRange: secStart..<secEnd)
    }

    static let diffGit = Array("diff --git ".utf8)
    static let hunkMark = Array("@@ ".utf8)
    static let binaryFiles = Array("Binary files ".utf8)
    static let unmergedPath = Array("* Unmerged path ".utf8)
}

/// git's C-style path quoting (quote.c, `quote_c_style`) with `core.quotePath=false`.
public enum GitQuote {
    public static func needsQuote(_ bytes: [UInt8]) -> Bool {
        bytes.contains { $0 < 0x20 || $0 == 0x22 || $0 == 0x5C || $0 == 0x7F }
    }

    public static func cQuote(_ bytes: [UInt8]) -> [UInt8] {
        guard needsQuote(bytes) else { return bytes }
        var out: [UInt8] = [0x22]
        for b in bytes {
            switch b {
            case 0x07: out += Array("\\a".utf8)
            case 0x08: out += Array("\\b".utf8)
            case 0x09: out += Array("\\t".utf8)
            case 0x0A: out += Array("\\n".utf8)
            case 0x0B: out += Array("\\v".utf8)
            case 0x0C: out += Array("\\f".utf8)
            case 0x0D: out += Array("\\r".utf8)
            case 0x22: out += Array("\\\"".utf8)
            case 0x5C: out += Array("\\\\".utf8)
            case _ where b < 0x20 || b == 0x7F:
                out.append(0x5C)
                out += Array(String(b, radix: 8).leftPadded(to: 3).utf8)
            default: out.append(b)
            }
        }
        out.append(0x22)
        return out
    }
}

extension String {
    func leftPadded(to n: Int, with c: Character = "0") -> String {
        count >= n ? self : String(repeating: c, count: n - count) + self
    }
}
