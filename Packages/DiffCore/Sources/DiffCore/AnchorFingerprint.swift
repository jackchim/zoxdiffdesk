/// The context fingerprint stored with a comment (design plan §5.6, `anchor_hash`): the target
/// line and up to three lines either side on the same side of the diff, with whitespace
/// removed, hashed with 64-bit FNV-1a. Single-commit reviews never need it to find a comment
/// again (their line numbers cannot change); range reviews (M2) use it to re-anchor.
///
/// Computed from raw bytes, so changing a file's display encoding never affects it.
public enum AnchorFingerprint {
    public static let radius = 3

    /// The fingerprint for `line` on `side` of `file`, using the lines the diff shows.
    /// Lines outside the shown hunks count as absent.
    public static func hash(file: FileDiff, side: DiffSide, line: Int) -> String {
        var byNumber: [Int: ArraySlice<UInt8>] = [:]
        for h in file.hunks {
            for l in h.lines {
                let n = side == .old ? (l.kind == .addition ? nil : l.oldNumber) : (l.kind == .deletion ? nil : l.newNumber)
                if let n, abs(n - line) <= radius { byNumber[n] = file.text(of: l) }
            }
        }
        return fingerprint(around: line) { byNumber[$0] }
    }

    /// The fingerprint for `line` (1-based) of a whole file, given as its lines. Range and
    /// working-tree reviews store this one, because they relocate against whole files.
    public static func hash(lines: [ArraySlice<UInt8>], line: Int) -> String {
        fingerprint(around: line) { n in n >= 1 && n <= lines.count ? lines[n - 1] : nil }
    }

    /// Where a comment stored at `line` with `hash` belongs in a new version of the file.
    public enum Relocation: Hashable, Sendable {
        /// The fingerprint still matches at the stored line.
        case unchanged(Int)
        /// The same fingerprint was found at another line, the nearest one to the stored line.
        case moved(Int)
        /// No line has the fingerprint: the comment is outdated (design plan §5.6).
        case outdated
    }

    /// Design plan §5.6: check the stored line first; otherwise search the file for the same
    /// fingerprint and take the match nearest the stored line (the earlier one on a tie).
    public static func relocate(hash: String, line: Int, in lines: [ArraySlice<UInt8>]) -> Relocation {
        if line >= 1, line <= lines.count, Self.hash(lines: lines, line: line) == hash { return .unchanged(line) }
        var best: Int?
        for n in lines.indices.map({ $0 + 1 }) where Self.hash(lines: lines, line: n) == hash {
            if let b = best, abs(b - line) <= abs(n - line) { continue }
            best = n
        }
        return best.map(Relocation.moved) ?? .outdated
    }

    /// FNV-1a over the lines `line - radius ... line + radius`, whitespace removed, each line
    /// ended by a newline byte; an absent line contributes only its newline.
    static func fingerprint(around line: Int, text: (Int) -> ArraySlice<UInt8>?) -> String {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        func mix(_ b: UInt8) { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01B3 }
        for n in (line - radius)...(line + radius) {
            if let t = text(n) {
                for b in t where b != 0x20 && b != 0x09 && b != 0x0D && b != 0x0B && b != 0x0C { mix(b) }
            }
            mix(0x0A)
        }
        let hex = String(h, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}
