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
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        func mix(_ b: UInt8) { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01B3 }
        for n in (line - radius)...(line + radius) {
            if let text = byNumber[n] {
                for b in text where b != 0x20 && b != 0x09 && b != 0x0D && b != 0x0B && b != 0x0C { mix(b) }
            }
            mix(0x0A)
        }
        let hex = String(h, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}
