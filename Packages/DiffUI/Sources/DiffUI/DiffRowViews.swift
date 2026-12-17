import AppKit
import CoreText
import DiffCore

/// Shared geometry for line rows: font, row height, gutter and sign column widths.
struct LineGeometry {
    var metrics: DiffMetrics
    var font: NSFont
    var charWidth: CGFloat
    var ascent: CGFloat
    var descent: CGFloat
    /// Width of one line-number column.
    var numberWidth: CGFloat
    /// Width of the "+"/"-" column (design plan §7.4: not colour alone).
    var signWidth: CGFloat

    init(metrics: DiffMetrics, digits: Int) {
        self.metrics = metrics
        font = metrics.font
        charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        ascent = font.ascender
        descent = -font.descender
        numberWidth = CGFloat(max(digits, 3)) * charWidth + 2 * metrics.gutterPadding
        signWidth = 2 * charWidth
    }

    /// Baseline from the top of a row of `height`.
    func baseline(_ height: CGFloat) -> CGFloat { ((height - ascent - descent) / 2 + ascent).rounded() }
}

/// One side of a line: its number(s), sign, text and colours.
struct LineCell {
    var numbers: [String]
    var sign: String
    var text: RenderedText?
    var fill: NSColor
    var gutterFill: NSColor
    var wordFill: NSColor
    var numberColor: NSColor
    var signColor: NSColor
    /// The side and line a click on the gutter comments on.
    var anchor: (side: DiffSide, line: Int)?
}

/// Draws a unified row, a split row (two cells), or a full-width text row such as a hunk
/// header. All drawing is Core Text from cached lines, so scrolling does no layout.
final class LineRowView: NSView {
    enum Content {
        case unified(LineCell)
        case split(LineCell?, LineCell?)
        case text(RenderedText, fill: NSColor, indent: CGFloat)
    }

    var content: Content = .text(LineText.plain("", font: .systemFont(ofSize: 12), color: .labelColor), fill: .clear, indent: 0)
    var geometry = LineGeometry(metrics: DiffMetrics(), digits: 3)
    /// Colour for the empty half of a split row and the column separator.
    var emptyFill: NSColor = .clear
    var separator: NSColor = .separatorColor
    /// Find highlights, already drawn over the background (opaque).
    var findMatch: NSColor = .findHighlightColor
    var findCurrent: NSColor = .findHighlightColor
    var findOutline: NSColor = .systemOrange
    /// Called with (side, line, shift held) when the gutter is clicked.
    var onGutterClick: ((DiffSide, Int, Bool) -> Void)?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        switch content {
        case .unified(let cell):
            draw(cell, in: bounds, columns: 2, ctx: ctx)
        case .split(let left, let right):
            let half = (bounds.width / 2).rounded(.down)
            draw(left, in: NSRect(x: 0, y: 0, width: half, height: bounds.height), columns: 1, ctx: ctx)
            draw(right, in: NSRect(x: half + 1, y: 0, width: bounds.width - half - 1, height: bounds.height), columns: 1, ctx: ctx)
            separator.setFill()
            NSRect(x: half, y: 0, width: 1, height: bounds.height).fill()
        case .text(let t, let fill, let indent):
            fill.setFill(); bounds.fill()
            drawLine(t.line, x: indent, ctx: ctx)
        }
    }

    private func gutterWidth(_ columns: Int) -> CGFloat { CGFloat(columns) * geometry.numberWidth }

    private func draw(_ cell: LineCell?, in rect: NSRect, columns: Int, ctx: CGContext) {
        guard let cell else {
            emptyFill.setFill(); rect.fill()
            return
        }
        ctx.saveGState()
        ctx.clip(to: rect)
        cell.fill.setFill(); rect.fill()
        let gw = gutterWidth(columns)
        cell.gutterFill.setFill()
        NSRect(x: rect.minX, y: 0, width: gw, height: rect.height).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: geometry.font, .foregroundColor: cell.numberColor]
        let base = geometry.baseline(rect.height)
        for (i, n) in cell.numbers.prefix(columns).enumerated() where !n.isEmpty {
            let s = NSAttributedString(string: n, attributes: attrs)
            let right = rect.minX + CGFloat(i + 1) * geometry.numberWidth - geometry.metrics.gutterPadding
            s.draw(at: NSPoint(x: right - s.size().width, y: base - geometry.ascent))
        }
        let signX = rect.minX + gw + geometry.charWidth / 2
        NSAttributedString(string: cell.sign, attributes: [.font: geometry.font, .foregroundColor: cell.signColor])
            .draw(at: NSPoint(x: signX, y: base - geometry.ascent))
        if let text = cell.text {
            let x = rect.minX + gw + geometry.signWidth
            cell.wordFill.setFill()
            for e in text.emphasis {
                NSRect(x: x + e.lowerBound, y: 1, width: e.upperBound - e.lowerBound, height: rect.height - 2).fill()
            }
            // Find hits (M2-13): every match tinted, the current one stronger and outlined.
            findMatch.setFill()
            for e in text.found where e != text.currentFound {
                NSRect(x: x + e.lowerBound - 1, y: 1, width: e.upperBound - e.lowerBound + 2, height: rect.height - 2).fill()
            }
            if let e = text.currentFound {
                let r = NSRect(x: x + e.lowerBound - 1, y: 1, width: e.upperBound - e.lowerBound + 2, height: rect.height - 2)
                let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
                findCurrent.setFill()
                path.fill()
                findOutline.setStroke()
                path.lineWidth = 1
                path.stroke()
            }
            drawLine(text.line, x: x, ctx: ctx)
        }
        ctx.restoreGState()
    }

    private func drawLine(_ line: CTLine, x: CGFloat, ctx: CGContext) {
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: geometry.baseline(bounds.height))
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: Gutter clicks (US-07: comment on a line)

    private func cellAt(_ x: CGFloat) -> (LineCell, CGFloat, Int)? {
        switch content {
        case .unified(let c): return (c, 0, 2)
        case .split(let l, let r):
            let half = (bounds.width / 2).rounded(.down)
            if x < half { return l.map { ($0, 0, 1) } }
            return r.map { ($0, half + 1, 1) }
        case .text: return nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let (cell, origin, columns) = cellAt(p.x), p.x - origin < gutterWidth(columns) + geometry.signWidth,
           let a = cell.anchor, let onGutterClick {
            onGutterClick(a.side, a.line, event.modifierFlags.contains(.shift))
            return
        }
        super.mouseDown(with: event)
    }

    override func resetCursorRects() {
        switch content {
        case .unified(let c) where c.anchor != nil:
            addCursorRect(NSRect(x: 0, y: 0, width: gutterWidth(2) + geometry.signWidth, height: bounds.height), cursor: .pointingHand)
        case .split(let l, let r):
            let half = (bounds.width / 2).rounded(.down)
            let w = gutterWidth(1) + geometry.signWidth
            if l?.anchor != nil { addCursorRect(NSRect(x: 0, y: 0, width: w, height: bounds.height), cursor: .pointingHand) }
            if r?.anchor != nil { addCursorRect(NSRect(x: half + 1, y: 0, width: w, height: bounds.height), cursor: .pointingHand) }
        default: break
        }
    }
}
