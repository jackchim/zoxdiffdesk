/// Which column a selection lives in. Split view keeps a selection inside one side, so a
/// drag down the left column copies only old-file text (design plan §6.4).
public enum SelectionSide: Sendable, Equatable { case left, right }

/// A point inside the diff text: row index and character offset (in `Character`s).
public struct TextPoint: Sendable, Comparable, Equatable {
    public var row: Int
    public var column: Int
    public init(row: Int, column: Int) { self.row = row; self.column = column }
    public static func < (a: TextPoint, b: TextPoint) -> Bool { (a.row, a.column) < (b.row, b.column) }
}

/// Cross-row selection model, independent of the views that draw it.
public struct SelectionModel: Sendable, Equatable {
    public var side: SelectionSide
    public var anchor: TextPoint
    public var focus: TextPoint

    public init(side: SelectionSide, at p: TextPoint) { self.side = side; anchor = p; focus = p }

    public var range: ClosedRange<TextPoint> { min(anchor, focus)...max(anchor, focus) }
    public var isEmpty: Bool { anchor == focus }

    /// Extends the selection while dragging; the side never changes mid-drag.
    public mutating func extend(to p: TextPoint) { focus = p }

    /// The selected part of each row, for drawing: `nil` when the row is not touched or has
    /// no text on this side.
    public func span(inRow row: Int, rows: [ProtoRow]) -> Range<Int>? {
        let r = range
        guard row >= r.lowerBound.row, row <= r.upperBound.row, let text = text(rows[row]) else { return nil }
        let n = text.count
        let lo = row == r.lowerBound.row ? min(r.lowerBound.column, n) : 0
        let hi = row == r.upperBound.row ? min(r.upperBound.column, n) : n
        return lo..<max(lo, hi)
    }

    /// Text to put on the pasteboard: only this side's lines, hunk headers and empty sides
    /// skipped, joined with "\n". A selection that ends mid-line copies a partial line; one that
    /// ends at column 0 of a later line ends with "\n", as in a text editor.
    public func copiedText(rows: [ProtoRow]) -> String {
        guard !isEmpty else { return "" }
        var parts: [String] = []
        let r = range
        for row in r.lowerBound.row...min(r.upperBound.row, rows.count - 1) {
            guard rows[row].kind != .hunk, let text = text(rows[row]), let span = span(inRow: row, rows: rows) else { continue }
            let chars = Array(text)
            parts.append(String(chars[span]))
        }
        return parts.joined(separator: "\n")
    }

    func text(_ row: ProtoRow) -> String? { side == .left ? row.left : row.right }
}
