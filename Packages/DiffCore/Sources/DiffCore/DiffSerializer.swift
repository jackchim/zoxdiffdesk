import Foundation

/// Rebuilds `git diff-tree -p --raw -z` output from the parsed model.
///
/// Used by the git comparison check (design plan §10.2): if the bytes we rebuild equal the bytes
/// git printed, every hunk count, line kind, line number base and "No newline" marker was parsed
/// correctly. Hunk headers are regenerated from the parsed numbers, not copied.
public enum DiffSerializer {
    public static func serialize(_ result: DiffResult) -> [UInt8] {
        var out: [UInt8] = []
        for e in result.rawEntries { appendRaw(e, to: &out) }
        if !result.rawEntries.isEmpty { out.append(0) }
        for f in result.files { appendPatch(f, to: &out) }
        return out
    }

    public static func appendRaw(_ e: RawEntry, to out: inout [UInt8]) {
        var meta = ":\(e.oldMode) \(e.newMode) \(e.oldOID) \(e.newOID) "
        meta.append(e.status.letter)
        meta += e.scoreDigits
        out += Array(meta.utf8); out.append(0)
        out += e.oldPath.bytes; out.append(0)
        if e.status.hasTwoPaths { out += e.newPath.bytes; out.append(0) }
    }

    public static func appendPatch(_ f: FileDiff, to out: inout [UInt8]) {
        guard let g = f.gitHeaderRange else { return }
        out += f.storage[g]; out.append(10)
        for r in f.headerRanges { out += f.storage[r]; out.append(10) }
        if f.deferred != nil, let first = f.hunks.first {
            // No lines were parsed: the hunks are copied from the stored patch text, which
            // starts at the line holding the first "@@".
            let start = (f.storage[..<first.sectionRange.lowerBound].lastIndex(of: 10) ?? -1) + 1
            out += f.storage[start...]
            return
        }
        for h in f.hunks {
            out += Array("@@ -\(range(h.oldStart, h.oldCount)) +\(range(h.newStart, h.newCount)) @@".utf8)
            out += f.storage[h.sectionRange]; out.append(10)
            for l in h.lines {
                out.append(l.kind.rawValue)
                out += f.storage[l.textRange]; out.append(10)
                if l.noNewlineAtEnd { out += noNewline }
            }
        }
    }

    /// xdiff prints the count only when it is not 1.
    static func range(_ start: Int, _ count: Int) -> String {
        count == 1 ? "\(start)" : "\(start),\(count)"
    }

    static let noNewline = Array("\\ No newline at end of file\n".utf8)
}

/// Side-by-side pairing inside a hunk, GitHub style (design plan §6.3): a run of deletions followed
/// by a run of additions is paired line by line; the shorter side is padded with empty cells.
public enum SplitAligner {
    public struct Row: Hashable, Sendable {
        public var left: DiffLine?
        public var right: DiffLine?
    }

    public static func rows(_ hunk: Hunk) -> [Row] {
        var rows: [Row] = []
        var dels: [DiffLine] = [], adds: [DiffLine] = []
        func flush() {
            for i in 0..<max(dels.count, adds.count) {
                rows.append(Row(left: i < dels.count ? dels[i] : nil, right: i < adds.count ? adds[i] : nil))
            }
            dels.removeAll(keepingCapacity: true); adds.removeAll(keepingCapacity: true)
        }
        for line in hunk.lines {
            switch line.kind {
            case .deletion: if !adds.isEmpty { flush() }; dels.append(line)
            case .addition: adds.append(line)
            case .context: flush(); rows.append(Row(left: line, right: line))
            }
        }
        flush()
        return rows
    }
}
