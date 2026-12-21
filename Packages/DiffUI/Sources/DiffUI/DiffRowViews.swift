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

    /// - Parameter signs: characters in the sign column; a combined diff shows one mark per
    ///   parent there (1.1-03), so it needs more than one.
    init(metrics: DiffMetrics, digits: Int, signs: Int = 1) {
        self.metrics = metrics
        font = metrics.font
        charWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        ascent = font.ascender
        descent = -font.descender
        numberWidth = CGFloat(max(digits, 3)) * charWidth + 2 * metrics.gutterPadding
        signWidth = CGFloat(max(signs, 1) + 1) * charWidth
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
    /// What VoiceOver reads for this row (M3-06).
    var accessibilityText = ""

    override var isFlipped: Bool { true }

    // MARK: Accessibility (M3-06)

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { accessibilityText }
    override func accessibilityValue() -> Any? { nil }

    /// The sides of this row that can take a comment, as (side, line).
    private var commentTargets: [(side: DiffSide, line: Int)] {
        switch content {
        case .unified(let c): return c.anchor.map { [$0] } ?? []
        case .split(let l, let r): return [l?.anchor, r?.anchor].compactMap { $0 }
        case .text: return []
        }
    }

    /// "Comment on this line" for each side that can take a comment, so VoiceOver and Full
    /// Keyboard Access users reach what a gutter click does.
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let targets = commentTargets
        guard !targets.isEmpty else { return nil }
        if targets.count == 1 {
            return [NSAccessibilityCustomAction(name: L("Comment on this line"), target: self,
                                                selector: #selector(commentOnFirstSide))]
        }
        return [
            NSAccessibilityCustomAction(name: L("Comment on old line %d", targets[0].line), target: self,
                                        selector: #selector(commentOnFirstSide)),
            NSAccessibilityCustomAction(name: L("Comment on new line %d", targets[1].line), target: self,
                                        selector: #selector(commentOnSecondSide)),
        ]
    }

    @objc private func commentOnFirstSide() -> Bool { commentOn(0) }
    @objc private func commentOnSecondSide() -> Bool { commentOn(1) }

    private func commentOn(_ i: Int) -> Bool {
        let targets = commentTargets
        guard i < targets.count else { return false }
        onGutterClick?(targets[i].side, targets[i].line, false)
        return true
    }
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
            // Visual spec "Hunk header": one row high; long function context ends in "…".
            let room = bounds.width - indent - geometry.metrics.gutterPadding
            drawLine(LineText.fitting(t.line, width: t.width, room: room), x: indent, ctx: ctx)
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
        // A wrapped line is several rows tall; numbers and sign stay on its first row.
        let lineHeight = cell.text?.segments.isEmpty == false ? geometry.metrics.rowHeight : rect.height
        let base = geometry.baseline(lineHeight)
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
            if text.segments.isEmpty {
                drawText(text, line: text.line, wordFill: cell.wordFill, x: x, shift: 0, clip: nil, y: 0, height: rect.height, ctx: ctx)
            } else {
                for (i, seg) in text.segments.enumerated() {
                    drawText(text, line: seg.line, wordFill: cell.wordFill, x: x, shift: seg.start, clip: seg.start...seg.end,
                             y: CGFloat(i) * lineHeight, height: lineHeight, ctx: ctx)
                }
            }
        }
        ctx.restoreGState()
    }

    /// Word highlights, find hits and the text of one visual line. Decorations are x ranges in
    /// the unwrapped line: those inside `clip` are drawn moved left by `shift`.
    private func drawText(_ text: RenderedText, line: CTLine, wordFill: NSColor, x: CGFloat, shift: CGFloat,
                          clip: ClosedRange<CGFloat>?, y: CGFloat, height: CGFloat, ctx: CGContext) {
        func rect(_ e: ClosedRange<CGFloat>, pad: CGFloat = 0) -> NSRect? {
            var lo = e.lowerBound, hi = e.upperBound
            if let clip {
                lo = max(lo, clip.lowerBound); hi = min(hi, clip.upperBound)
                guard hi > lo else { return nil }
            }
            return NSRect(x: x + lo - shift - pad, y: y + 1, width: hi - lo + 2 * pad, height: height - 2)
        }
        wordFill.setFill()
        for e in text.emphasis { rect(e)?.fill() }
        // Find hits (M2-13): every match tinted, the current one stronger and outlined.
        findMatch.setFill()
        for e in text.found where e != text.currentFound { rect(e, pad: 1)?.fill() }
        if let e = text.currentFound, let r = rect(e, pad: 1) {
            let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
            findCurrent.setFill()
            path.fill()
            findOutline.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        drawLine(line, x: x, y: y, height: height, ctx: ctx)
    }

    private func drawLine(_ line: CTLine, x: CGFloat, y: CGFloat = 0, height: CGFloat? = nil, ctx: CGContext) {
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: y + geometry.baseline(height ?? bounds.height))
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
