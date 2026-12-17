import AppKit
import CoreText
import DiffCore
import SwiftUI

/// Draws one row with Core Text. Lines are cached per row, so scrolling only draws.
final class DiffRowView: NSView {
    var line: CTLine?
    var oldNumber: String = ""
    var newNumber: String = ""
    var fill: NSColor = .clear
    var gutterFill: NSColor = .clear
    var textColor: NSColor = .labelColor
    var numberColor: NSColor = .secondaryLabelColor
    var metrics = DiffMetrics()
    var gutterWidth: CGFloat = 80

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        fill.setFill(); bounds.fill()
        gutterFill.setFill(); NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: metrics.font, .foregroundColor: numberColor]
        let half = (gutterWidth - metrics.gutterPadding) / 2
        let baseline = (bounds.height + metrics.font.capHeight) / 2
        func drawRight(_ s: String, maxX: CGFloat) {
            let a = NSAttributedString(string: s, attributes: attrs)
            let w = a.size().width
            a.draw(at: NSPoint(x: maxX - w, y: baseline - metrics.font.ascender))
        }
        drawRight(oldNumber, maxX: half)
        drawRight(newNumber, maxX: half * 2)
        if let line {
            ctx.saveGState()
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: gutterWidth + metrics.gutterPadding, y: baseline)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }
}

/// A minimal unified diff table: NSTableView rows backed by `DisplayRowBuilder` (contract C2).
/// The full renderer (split view, word diff, selection model) is M1/M2 work; the M0
/// prototypes in Prototypes/ScrollProto measure the approach.
public struct DiffTableView: NSViewRepresentable {
    public var files: [FileDiff]
    public init(files: [FileDiff]) { self.files = files }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: .init("diff")))
        table.headerView = nil
        table.usesAutomaticRowHeights = false
        table.rowHeight = context.coordinator.metrics.rowHeight
        table.intercellSpacing = .zero
        table.style = .plain
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        return scroll
    }

    public func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(files)
        (view.documentView as? NSTableView)?.reloadData()
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var files: [FileDiff] = []
        var rows: [DisplayRow] = []
        var cache: [Int: CTLine] = [:]
        let metrics = DiffMetrics()

        func update(_ f: [FileDiff]) {
            files = f
            rows = DisplayRowBuilder(layout: .unified).rows(for: f)
            cache.removeAll()
        }

        public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let v = (tableView.makeView(withIdentifier: .init("row"), owner: nil) as? DiffRowView) ?? {
                let n = DiffRowView(); n.identifier = .init("row"); return n
            }()
            let p = DiffPalette.palette(for: tableView.effectiveAppearance)
            func solid(_ c: RGBA) -> NSColor { c.over(p.background).nsColor }
            v.metrics = metrics
            v.textColor = p.text.nsColor
            v.numberColor = p.secondaryText.nsColor
            v.oldNumber = ""; v.newNumber = ""
            v.gutterFill = solid(p.gutterBackground)
            v.fill = p.background.nsColor
            var text = ""
            var color = p.text.nsColor
            func paint(_ line: DiffLine) {
                switch line.kind {
                case .addition: v.fill = solid(p.additionBackground); v.gutterFill = solid(p.additionGutter)
                case .deletion: v.fill = solid(p.deletionBackground); v.gutterFill = solid(p.deletionGutter)
                case .context: break
                }
            }
            func lineText(_ r: LineRef) -> String {
                let line = files[r.file].hunks[r.hunk].lines[r.line]
                let prefix = Character(Unicode.Scalar(line.kind.rawValue))
                return String(prefix) + String(decoding: files[r.file].text(of: line), as: UTF8.self)
            }
            switch rows[row] {
            case .fileHeader(let f):
                let file = files[f]
                text = (file.newPath ?? file.oldPath)?.description ?? "?"
                v.fill = solid(p.fileHeaderBackground); v.gutterFill = v.fill
            case .placeholder(_, let reason):
                switch reason {
                case .binary: text = "Binary file"
                case .noContentChange: text = "No content changes"
                case .tooLarge(let n): text = "Large diff (\(n) lines) not shown"
                case .collapsed: text = "Collapsed"
                case .viewed: text = "Viewed"
                }
                color = p.secondaryText.nsColor
            case .expander(_, let gap):
                text = "\u{22EF} \(gap.count) unchanged lines"
                v.fill = solid(p.hunkHeaderBackground); v.gutterFill = v.fill
                color = p.hunkHeaderText.nsColor
            case .hunkHeader(let f, let h):
                let hunk = files[f].hunks[h]
                text = "@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@"
                    + String(decoding: files[f].storage[hunk.sectionRange], as: UTF8.self)
                v.fill = solid(p.hunkHeaderBackground); v.gutterFill = v.fill
                color = p.hunkHeaderText.nsColor
            case .unified(let r):
                let line = files[r.file].hunks[r.hunk].lines[r.line]
                v.oldNumber = line.oldNumber.map(String.init) ?? ""
                v.newNumber = line.newNumber.map(String.init) ?? ""
                text = lineText(r)
                paint(line)
            case .split(_, let left, let right):
                // Split view proper arrives with M1-12; until then show both halves on one row.
                text = (left.map(lineText) ?? "") + "  \u{2502}  " + (right.map(lineText) ?? "")
                if let l = left { v.oldNumber = files[l.file].hunks[l.hunk].lines[l.line].oldNumber.map(String.init) ?? "" }
                if let r = right { v.newNumber = files[r.file].hunks[r.hunk].lines[r.line].newNumber.map(String.init) ?? "" }
            case .thread(let id):
                // Comment threads render with M1-15.
                text = "Thread \(id)"
                color = p.secondaryText.nsColor
            }
            if let cached = cache[row] { v.line = cached } else {
                let a = NSAttributedString(string: text, attributes: [.font: metrics.font, .foregroundColor: color])
                let l = CTLineCreateWithAttributedString(a)
                cache[row] = l
                v.line = l
            }
            v.needsDisplay = true
            return v
        }
    }
}
