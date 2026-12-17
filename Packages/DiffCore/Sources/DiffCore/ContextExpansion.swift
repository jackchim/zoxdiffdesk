/// Shows lines hidden between hunks (design plan §7.5, US-06, M1-18).
///
/// Expanding never changes `DisplayRowBuilder`: the revealed lines become context lines of the
/// neighbouring hunk, and when a gap is revealed completely its two hunks become one. The row
/// builder then simply finds a smaller gap, or none. The text comes from the new side of the
/// file, since context lines are the same on both sides.
public enum ContextExpansion {
    /// Which part of a gap to reveal.
    public enum Direction: Hashable, Sendable {
        /// The lines just below the hunk above the gap.
        case down
        /// The lines just above the hunk below the gap.
        case up
        /// The whole gap.
        case all
    }

    /// GitHub's step: 20 lines per click.
    public static let step = 20

    /// Splits a file the way line numbers count it: on "\n", without the newline. A final line
    /// without a newline is still a line; an empty file has none.
    public static func lines(of bytes: [UInt8]) -> [ArraySlice<UInt8>] {
        guard !bytes.isEmpty else { return [] }
        var out = bytes.split(separator: 0x0A, omittingEmptySubsequences: false)
        if bytes.last == 0x0A { out.removeLast() }
        return out
    }

    /// The lines a click would reveal, as new-side line numbers.
    public static func revealed(_ gap: LineGap, direction: Direction, count: Int = step) -> Range<Int> {
        let n = gap.new
        // Above the first hunk there is no hunk to grow downwards from.
        let d: Direction = (gap.beforeHunk == 0 && direction == .down) ? .up : direction
        switch d {
        case .all: return n
        case .down: return n.lowerBound..<min(n.lowerBound + count, n.upperBound)
        case .up: return max(n.upperBound - count, n.lowerBound)..<n.upperBound
        }
    }

    /// Returns `file` with part of `gap` turned into context lines.
    ///
    /// `newSide` is the new version of the file split by `lines(of:)`. If it is shorter than the
    /// gap needs (the file changed on disk), the file is returned unchanged.
    public static func expand(_ file: FileDiff, gap: LineGap, direction: Direction, count: Int = step,
                              newSide: [ArraySlice<UInt8>]) -> FileDiff {
        let h = gap.beforeHunk
        guard h < file.hunks.count, !gap.new.isEmpty else { return file }
        let reveal = revealed(gap, direction: direction, count: count)
        guard !reveal.isEmpty, reveal.lowerBound >= 1, reveal.upperBound - 1 <= newSide.count else { return file }
        let shift = gap.old.lowerBound - gap.new.lowerBound   // old number = new number + shift

        var out = file
        var lines: [DiffLine] = []
        lines.reserveCapacity(reveal.count)
        for n in reveal {
            let start = out.storage.count
            out.storage.append(contentsOf: newSide[n - 1])
            lines.append(DiffLine(kind: .context, oldNumber: n + shift, newNumber: n,
                                  textRange: start..<out.storage.count))
        }
        let k = lines.count
        let touchesTop = reveal.lowerBound == gap.new.lowerBound && h > 0
        let touchesBottom = reveal.upperBound == gap.new.upperBound

        if touchesTop && touchesBottom {
            // The gap is gone: hunk h joins hunk h-1.
            var above = out.hunks[h - 1]
            let below = out.hunks[h]
            if above.oldCount == 0 { above.oldStart = reveal.lowerBound + shift }
            if above.newCount == 0 { above.newStart = reveal.lowerBound }
            above.lines += lines + below.lines
            above.oldCount += k + below.oldCount
            above.newCount += k + below.newCount
            out.hunks[h - 1] = above
            out.hunks.remove(at: h)
        } else if touchesBottom {
            var below = out.hunks[h]
            below.lines = lines + below.lines
            below.oldStart = reveal.lowerBound + shift
            below.newStart = reveal.lowerBound
            below.oldCount += k
            below.newCount += k
            out.hunks[h] = below
        } else {
            var above = out.hunks[h - 1]
            if above.oldCount == 0 { above.oldStart = reveal.lowerBound + shift }
            if above.newCount == 0 { above.newStart = reveal.lowerBound }
            above.lines += lines
            above.oldCount += k
            above.newCount += k
            out.hunks[h - 1] = above
        }
        return out
    }

    /// Reveals every gap of `file` (the "expand all" of a file).
    public static func expandAll(_ file: FileDiff, newSide: [ArraySlice<UInt8>]) -> FileDiff {
        var out = file
        while let gap = DisplayRowBuilder().gaps(in: out).first {
            let next = expand(out, gap: gap, direction: .all, newSide: newSide)
            if next == out { break }
            out = next
        }
        return out
    }
}

extension DisplayRowBuilder {
    /// The hidden ranges `rows(for:)` would show as expanders for one file, in order.
    public func gaps(in file: FileDiff) -> [LineGap] {
        rows(for: [file]).compactMap { if case .expander(_, let g) = $0 { g } else { nil } }
    }
}
