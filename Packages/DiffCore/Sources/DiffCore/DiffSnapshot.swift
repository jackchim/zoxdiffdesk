import Foundation

/// A plain, JSON-friendly view of a parse result, used by the golden-file tests
/// (`Tests/Fixtures/golden/*.json`). The expected files are produced by an independent Python
/// reader (`Tools/golden/reference_parser.py`), so the Swift parser is checked against a second
/// implementation rather than against its own earlier output.
///
/// Byte strings are written as `t` (UTF-8 text) when they are valid UTF-8, otherwise as `b64`.
public struct DiffSnapshot: Codable, Equatable, Sendable {
    public struct Bytes: Codable, Equatable, Sendable {
        public var t: String?
        public var b64: String?
        public init<C: Collection>(_ bytes: C) where C.Element == UInt8 {
            if TextDecoding.isValidUTF8(bytes) { t = String(decoding: bytes, as: UTF8.self) }
            else { b64 = Data(bytes).base64EncodedString() }
        }
    }

    public struct Raw: Codable, Equatable, Sendable {
        public var oldMode: String, newMode: String, oldOID: String, newOID: String
        public var status: String
        public var paths: [Bytes]
    }

    public struct Line: Codable, Equatable, Sendable {
        public var k: String
        public var o: Int?
        public var n: Int?
        public var text: Bytes
        public var nn: Bool?
    }

    public struct HunkSnap: Codable, Equatable, Sendable {
        public var old: [Int]
        public var new: [Int]
        public var section: Bytes
        public var lines: [Line]
    }

    public struct File: Codable, Equatable, Sendable {
        public var raw: Int?
        public var header: Bytes?
        public var headers: [Bytes]
        public var binary: Bool
        public var hunks: [HunkSnap]
    }

    public var raw: [Raw]
    public var files: [File]

    public init(_ r: DiffResult) {
        raw = r.rawEntries.map { e in
            Raw(oldMode: e.oldMode, newMode: e.newMode, oldOID: e.oldOID, newOID: e.newOID,
                status: String(e.status.letter) + e.scoreDigits,
                paths: e.status.hasTwoPaths ? [Bytes(e.oldPath.bytes), Bytes(e.newPath.bytes)] : [Bytes(e.newPath.bytes)])
        }
        files = r.files.map { f in
            File(raw: f.raw.flatMap { e in r.rawEntries.firstIndex(of: e) },
                 header: f.gitHeaderRange.map { Bytes(f.storage[$0]) },
                 headers: f.headerRanges.map { Bytes(f.storage[$0]) },
                 binary: f.isBinary,
                 hunks: f.hunks.map { h in
                     HunkSnap(old: [h.oldStart, h.oldCount], new: [h.newStart, h.newCount],
                              section: Bytes(f.storage[h.sectionRange]),
                              lines: h.lines.map { l in
                                  Line(k: String(UnicodeScalar(l.kind.rawValue)), o: l.oldNumber, n: l.newNumber,
                                       text: Bytes(f.storage[l.textRange]), nn: l.noNewlineAtEnd ? true : nil)
                              })
                 })
        }
    }
}
