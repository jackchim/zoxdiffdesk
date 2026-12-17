import AppKit
import CoreText
import ScrollProtoCore

/// Colours for the prototype (same values as the M0-08 draft palette).
struct ProtoColors {
    let background, gutter, text, number, hunk, hunkText, addition, deletion, selection: CGColor
    static func current(_ appearance: NSAppearance) -> ProtoColors {
        func c(_ v: UInt32) -> CGColor {
            CGColor(srgbRed: CGFloat((v >> 24) & 0xFF) / 255, green: CGFloat((v >> 16) & 0xFF) / 255,
                    blue: CGFloat((v >> 8) & 0xFF) / 255, alpha: CGFloat(v & 0xFF) / 255)
        }
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return ProtoColors(background: c(0x111418FF), gutter: c(0x161A1FFF), text: c(0xE3E8EEFF), number: c(0x8C96A1FF),
                               hunk: c(0x388BFD26), hunkText: c(0x8C96A1FF), addition: c(0x2EA04326),
                               deletion: c(0xF8514926), selection: c(0x388BFD4D))
        }
        return ProtoColors(background: c(0xFFFFFFFF), gutter: c(0xF6F8FAFF), text: c(0x1F2328FF), number: c(0x656D76FF),
                           hunk: c(0xDDF4FFFF), hunkText: c(0x656D76FF), addition: c(0xE6FFECFF),
                           deletion: c(0xFFEBE9FF), selection: c(0x0969DA33))
    }
}

/// Builds and keeps CTLines for rows near the viewport. Bounded, so memory stays flat
/// however far the user scrolls.
@MainActor
final class LineCache {
    struct Entry { let left: CTLine?; let right: CTLine?; let oldNo: CTLine?; let newNo: CTLine? }
    let rows: [ProtoRow]
    let font: NSFont
    private var store: [Int: Entry] = [:]
    private var fifo: [Int] = []
    private let capacity = 3000
    private(set) var misses = 0
    var textColor: CGColor = .black { didSet { store.removeAll(); fifo.removeAll() } }
    var numberColor: CGColor = .black

    init(rows: [ProtoRow], font: NSFont) { self.rows = rows; self.font = font }

    private lazy var paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        let w = ("0" as NSString).size(withAttributes: [.font: font]).width
        p.tabStops = []
        p.defaultTabInterval = w * 4
        return p
    }()

    private func make(_ s: String?, color: CGColor) -> CTLine? {
        guard let s else { return nil }
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        return CTLineCreateWithAttributedString(a)
    }

    func entry(_ row: Int) -> Entry {
        if let e = store[row] { return e }
        misses += 1
        let r = rows[row]
        let color = r.kind == .hunk ? numberColor : textColor
        let e = Entry(left: make(r.left, color: color), right: make(r.right, color: color),
                      oldNo: make(r.oldNumber.map(String.init), color: numberColor),
                      newNo: make(r.newNumber.map(String.init), color: numberColor))
        store[row] = e
        fifo.append(row)
        if fifo.count > capacity { store[fifo.removeFirst()] = nil }
        return e
    }
}

/// Shared state between the table and its cells.
@MainActor
final class DiffController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let rows: [ProtoRow]
    let cache: LineCache
    let rowHeight: CGFloat
    let gutterWidth: CGFloat = 56
    var selection: SelectionModel?
    var drawnRows = 0

    init(rows: [ProtoRow], fontSize: CGFloat = 12) {
        self.rows = rows
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        cache = LineCache(rows: rows, font: font)
        rowHeight = (fontSize * 1.45).rounded()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: DiffCell.id, owner: nil) as? DiffCell) ?? DiffCell(controller: self)
        cell.row = row
        cell.needsDisplay = true
        return cell
    }

    /// Text-column x origin for a side, in table coordinates.
    func textX(side: SelectionSide, width: CGFloat) -> CGFloat {
        side == .left ? gutterWidth + 6 : width / 2 + gutterWidth + 6
    }

    /// Hit-tests a point to (side, row, character column).
    func point(at p: NSPoint, in table: NSTableView, side fixed: SelectionSide? = nil) -> (SelectionSide, TextPoint) {
        let width = table.bounds.width
        let side = fixed ?? (p.x < width / 2 ? .left : .right)
        var row = table.row(at: NSPoint(x: 1, y: p.y))
        if row < 0 { row = p.y < 0 ? 0 : rows.count - 1 }
        let e = cache.entry(row)
        let text = side == .left ? rows[row].left : rows[row].right
        guard let line = side == .left ? e.left : e.right, let text else { return (side, TextPoint(row: row, column: 0)) }
        let x = p.x - textX(side: side, width: width)
        let utf16 = CTLineGetStringIndexForPosition(line, CGPoint(x: max(0, x), y: 0))
        let idx = String.Index(utf16Offset: max(0, min(utf16, text.utf16.count)), in: text)
        return (side, TextPoint(row: row, column: text.distance(from: text.startIndex, to: idx)))
    }
}

/// One table row. Draws both sides with Core Text; never creates text views.
@MainActor
final class DiffCell: NSView {
    static let id = NSUserInterfaceItemIdentifier("diff")
    unowned let controller: DiffController
    var row = 0

    init(controller: DiffController) {
        self.controller = controller
        super.init(frame: .zero)
        identifier = Self.id
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let c = controller
        c.drawnRows += 1
        let colors = ProtoColors.current(effectiveAppearance)
        if c.cache.textColor != colors.text { c.cache.numberColor = colors.number; c.cache.textColor = colors.text }
        let r = c.rows[row]
        let e = c.cache.entry(row)
        let half = bounds.width / 2
        let font = c.cache.font
        let baseline = (bounds.height + font.capHeight) / 2

        func fill(_ color: CGColor, _ rect: CGRect) { ctx.setFillColor(color); ctx.fill(rect) }
        func draw(_ line: CTLine?, x: CGFloat, alignRight: CGFloat? = nil) {
            guard let line else { return }
            var x = x
            if let right = alignRight { x = right - CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: x, y: baseline)
            CTLineDraw(line, ctx)
        }

        // Some tints are translucent (dark mode), so lay the opaque background first.
        fill(colors.background, bounds)
        if r.kind == .hunk {
            fill(colors.hunk, bounds)
            draw(e.left, x: 8)
            return
        }
        let leftBG: CGColor = r.left == nil ? colors.gutter : (r.kind == .deletion || r.kind == .change ? colors.deletion : colors.background)
        let rightBG: CGColor = r.right == nil ? colors.gutter : (r.kind == .addition || r.kind == .change ? colors.addition : colors.background)
        fill(leftBG, CGRect(x: 0, y: 0, width: half, height: bounds.height))
        fill(rightBG, CGRect(x: half, y: 0, width: half, height: bounds.height))
        fill(colors.gutter, CGRect(x: 0, y: 0, width: c.gutterWidth, height: bounds.height))
        fill(colors.gutter, CGRect(x: half, y: 0, width: c.gutterWidth, height: bounds.height))

        if let sel = c.selection, let span = sel.span(inRow: row, rows: c.rows),
           let text = sel.side == .left ? r.left : r.right, let line = sel.side == .left ? e.left : e.right {
            let x0 = c.textX(side: sel.side, width: bounds.width)
            let a = text.index(text.startIndex, offsetBy: span.lowerBound).utf16Offset(in: text)
            let b = text.index(text.startIndex, offsetBy: span.upperBound).utf16Offset(in: text)
            let xa = CTLineGetOffsetForStringIndex(line, a, nil)
            var xb = CTLineGetOffsetForStringIndex(line, b, nil)
            if span.upperBound == text.count, sel.range.upperBound.row > row { xb += 6 }   // newline marker
            fill(colors.selection, CGRect(x: x0 + xa, y: 0, width: max(1, xb - xa), height: bounds.height))
        }

        draw(e.oldNo, x: 0, alignRight: c.gutterWidth - 8)
        draw(e.newNo, x: 0, alignRight: half + c.gutterWidth - 8)
        draw(e.left, x: c.textX(side: .left, width: bounds.width))
        // Clip the left side so long lines don't run into the right column.
        ctx.saveGState()
        ctx.clip(to: CGRect(x: half, y: 0, width: half, height: bounds.height))
        draw(e.right, x: c.textX(side: .right, width: bounds.width))
        ctx.restoreGState()
    }
}

/// Table that owns text selection instead of row selection (M0-06).
@MainActor
final class DiffTable: NSTableView {
    var controller: DiffController? { dataSource as? DiffController }
    private var dragSide: SelectionSide?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let c = controller else { return }
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let (side, tp) = c.point(at: p, in: self)
        dragSide = side
        if event.modifierFlags.contains(.shift), var sel = c.selection, sel.side == side {
            sel.extend(to: tp); c.selection = sel
        } else {
            c.selection = SelectionModel(side: side, at: tp)
        }
        redrawVisible()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let c = controller, let side = dragSide, var sel = c.selection else { return }
        autoscroll(with: event)
        let (_, tp) = c.point(at: convert(event.locationInWindow, from: nil), in: self, side: side)
        sel.extend(to: tp)
        c.selection = sel
        redrawVisible()
    }

    override func mouseUp(with event: NSEvent) { dragSide = nil }

    @objc func copy(_ sender: Any?) {
        guard let c = controller, let sel = c.selection else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(sel.copiedText(rows: c.rows), forType: .string)
    }

    private func redrawVisible() {
        let range = rows(in: visibleRect)
        guard range.length > 0 else { return }
        for r in range.location..<(range.location + range.length) {
            view(atColumn: 0, row: r, makeIfNecessary: false)?.needsDisplay = true
        }
    }
}

/// Builds the scroll view hierarchy used by every mode.
@MainActor
func makeDiffScrollView(controller: DiffController, frame: NSRect) -> (NSScrollView, DiffTable) {
    let table = DiffTable(frame: frame)
    let col = NSTableColumn(identifier: DiffCell.id)
    col.resizingMask = .autoresizingMask
    table.addTableColumn(col)
    table.headerView = nil
    table.style = .plain
    table.intercellSpacing = .zero
    table.rowHeight = controller.rowHeight
    table.selectionHighlightStyle = .none
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.dataSource = controller
    table.delegate = controller
    let scroll = NSScrollView(frame: frame)
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autoresizingMask = [.width, .height]
    table.sizeLastColumnToFit()
    return (scroll, table)
}
