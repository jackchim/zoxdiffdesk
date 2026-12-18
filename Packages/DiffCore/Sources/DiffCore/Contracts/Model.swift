import Foundation

/// A git object name (SHA-1 or SHA-256), stored as lower-case hex.
public struct ObjectID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let hex: String

    /// Accepts exactly 40 (SHA-1) or 64 (SHA-256) hex digits. Anything else is rejected so that an
    /// object name can never be mistaken for a command-line option or a revision expression.
    public init?(hex: some StringProtocol) {
        let s = hex.lowercased()
        guard s.count == 40 || s.count == 64,
              s.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })
        else { return nil }
        self.hex = s
    }

    public var isZero: Bool { hex.utf8.allSatisfy { $0 == 0x30 } }
    public var description: String { hex }
}

/// A path as git reported it: raw bytes, because file names are not required to be UTF-8.
public struct GitPath: Hashable, Sendable, CustomStringConvertible {
    public let bytes: [UInt8]
    public init(bytes: [UInt8]) { self.bytes = bytes }
    public init(_ string: String) { self.bytes = Array(string.utf8) }

    /// The UTF-8 decoding of the path, or `nil` when the bytes are not valid UTF-8.
    public var utf8String: String? { String(bytes: bytes, encoding: .utf8) }
    /// Display form; invalid bytes are replaced with U+FFFD.
    public var description: String { String(decoding: bytes, as: UTF8.self) }
}

/// Status letter from `git diff-tree --raw`.
public enum FileStatus: Hashable, Sendable {
    case added, deleted, modified, typeChanged, unmerged, unknown
    case renamed(score: Int)
    case copied(score: Int)
    /// Any other letter git may emit (kept so the raw record can be reproduced byte for byte).
    case other(letter: UInt8, score: Int?)

    public var letter: Character {
        switch self {
        case .added: "A"
        case .deleted: "D"
        case .modified: "M"
        case .typeChanged: "T"
        case .unmerged: "U"
        case .unknown: "X"
        case .renamed: "R"
        case .copied: "C"
        case .other(let l, _): Character(UnicodeScalar(l))
        }
    }

    /// The score that follows the letter (`R057` → 57), if any.
    public var score: Int? {
        switch self {
        case .renamed(let s), .copied(let s): s
        case .other(_, let s): s
        default: nil
        }
    }

    /// Whether the raw record carries two paths (source and destination).
    public var hasTwoPaths: Bool {
        switch self {
        case .renamed, .copied: true
        default: false
        }
    }
}

/// One record of the `--raw -z` summary that precedes the patch text.
public struct RawEntry: Hashable, Sendable {
    public var oldMode: String
    public var newMode: String
    public var oldOID: String
    public var newOID: String
    public var status: FileStatus
    /// Score digits exactly as git printed them (e.g. "057"), so the record round-trips.
    public var scoreDigits: String
    public var oldPath: GitPath
    public var newPath: GitPath

    public init(oldMode: String, newMode: String, oldOID: String, newOID: String,
                status: FileStatus, scoreDigits: String, oldPath: GitPath, newPath: GitPath) {
        self.oldMode = oldMode; self.newMode = newMode
        self.oldOID = oldOID; self.newOID = newOID
        self.status = status; self.scoreDigits = scoreDigits
        self.oldPath = oldPath; self.newPath = newPath
    }
}

public struct DiffLine: Hashable, Sendable {
    public enum Kind: UInt8, Sendable, Hashable {
        case context = 0x20   // " "
        case addition = 0x2B  // "+"
        case deletion = 0x2D  // "-"
    }
    public var kind: Kind
    public var oldNumber: Int?
    public var newNumber: Int?
    /// Byte range of the line text (without the prefix and without "\n") inside `FileDiff.storage`.
    public var textRange: Range<Int>
    /// Followed by "\ No newline at end of file".
    public var noNewlineAtEnd: Bool = false

    public init(kind: Kind, oldNumber: Int?, newNumber: Int?, textRange: Range<Int>) {
        self.kind = kind; self.oldNumber = oldNumber; self.newNumber = newNumber
        self.textRange = textRange
    }
}

public struct Hunk: Hashable, Sendable {
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    /// Bytes after the closing "@@" (usually " " + function context, or empty).
    public var sectionRange: Range<Int>
    public var lines: [DiffLine] = []
}

/// One `diff --git` block, together with the raw record it belongs to.
public struct FileDiff: Hashable, Sendable {
    /// Bytes of this file's patch block. Line and header ranges index into it.
    public var storage: [UInt8]
    public var raw: RawEntry?
    /// The `diff --git …` line (without "\n"); `nil` for a raw record that had no patch block.
    public var gitHeaderRange: Range<Int>?
    /// Extended header lines (mode, similarity, rename, index, ---/+++, Binary …), raw.
    public var headerRanges: [Range<Int>] = []
    public var hunks: [Hunk] = []
    public var isBinary = false
    /// Set when the parser kept only the hunk headers of a large file (design plan §6.2); the
    /// lines come later from `loadingDeferredLines()`. `nil` for every other file.
    public var deferred: DeferredBody?
    /// Parents of a merge's combined diff (`git diff-tree --cc`, 1.1-03); 0 for an ordinary
    /// two-sided diff. In a combined file each line's text is preceded in `storage` by one mark
    /// per parent (see `parentMarks(of:)`), line numbers on the old side are the first parent's,
    /// and a line is an addition or deletion when it differs from at least one parent.
    public var combinedParents = 0

    public init(storage: [UInt8] = [], raw: RawEntry?) {
        self.storage = storage
        self.raw = raw
    }

    public func bytes(_ r: Range<Int>) -> ArraySlice<UInt8> { storage[r] }
    public func text(of line: DiffLine) -> ArraySlice<UInt8> { storage[line.textRange] }
    public var headerLines: [ArraySlice<UInt8>] { headerRanges.map { storage[$0] } }

    public var additions: Int { deferred?.additions ?? count(.addition) }
    public var deletions: Int { deferred?.deletions ?? count(.deletion) }
    /// Context, added and deleted lines together, whether parsed or deferred.
    public var lineCount: Int { deferred?.lineCount ?? hunks.reduce(0) { $0 + $1.lines.count } }
    private func count(_ kind: DiffLine.Kind) -> Int {
        hunks.reduce(0) { n, h in h.lines.reduce(n) { $1.kind == kind ? $0 + 1 : $0 } }
    }
    public var oldPath: GitPath? { raw?.oldPath }
    public var newPath: GitPath? { raw?.newPath }
    public var status: FileStatus? { raw?.status }
}

/// Line counts of a file whose hunk bodies were not parsed yet (design plan §6.2: a large file
/// records only hunk offsets until the user asks to load it).
public struct DeferredBody: Hashable, Sendable {
    public var additions: Int
    public var deletions: Int
    /// Context, added and deleted lines together.
    public var lineCount: Int

    public init(additions: Int, deletions: Int, lineCount: Int) {
        self.additions = additions; self.deletions = deletions; self.lineCount = lineCount
    }
}

/// Everything one diff command produced.
public struct DiffResult: Hashable, Sendable {
    public var rawEntries: [RawEntry]
    public var files: [FileDiff]
    public init(rawEntries: [RawEntry] = [], files: [FileDiff] = []) {
        self.rawEntries = rawEntries; self.files = files
    }
}
