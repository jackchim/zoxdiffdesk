import AppKit
import CoreText
import DiffCore
import SwiftUI

/// The diff area (design plan §7, M1-11 and M1-14): an `NSTableView` of display rows. Line
/// rows are drawn with Core Text from a per-line `CTLine` cache; headers, expanders,
/// placeholders and comment threads are small SwiftUI views hosted in their rows.
///
/// Unified and split view come from the same files: switching only rebuilds rows (contract C2)
/// and never calls git. Both columns of the split view are halves of one row, so they always
/// scroll together.
public struct DiffTableView: NSViewRepresentable {
    public var source: any DiffTableSource
    /// Changes when rows or files change.
    public var version: Int
    /// Changes when any file's decorations change.
    public var decorationsVersion: Int
    public var scrollRequest: DiffScrollRequest?
    public var metrics: DiffMetrics

    public init(source: any DiffTableSource, version: Int, decorationsVersion: Int,
                scrollRequest: DiffScrollRequest? = nil, metrics: DiffMetrics = DiffMetrics()) {
        self.source = source; self.version = version; self.decorationsVersion = decorationsVersion
        self.scrollRequest = scrollRequest; self.metrics = metrics
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let table = DiffNSTableView()
        let column = NSTableColumn(identifier: .init("diff"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.usesAutomaticRowHeights = false
        table.intercellSpacing = .zero
        table.style = .plain
        table.selectionHighlightStyle = .none
        // Visual spec "File header": a file's header stays at the top while its file is on screen.
        table.floatsGroupRows = true
        table.backgroundColor = .textBackgroundColor
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = c
        table.delegate = c
        table.menu = c.menu
        c.menu.delegate = c
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.boundsChanged(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.frameChanged(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        // M2-18: follow light/dark and "Increase contrast" even when SwiftUI does not update.
        NSWorkspace.shared.notificationCenter.addObserver(
            c, selector: #selector(Coordinator.displayOptionsChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        // M3-10: memory pressure drops laid-out text; visible lines are laid out again as drawn.
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.purgeCaches(_:)),
                                               name: DiffTableView.purgeCachesNotification, object: nil)
        table.onAppearanceChange = { [weak c] in c?.appearanceMayHaveChanged() }
        c.table = table
        c.scroll = scroll
        c.update(source: source, version: version, decorationsVersion: decorationsVersion, metrics: metrics, force: true)
        return scroll
    }

    public func updateNSView(_ view: NSScrollView, context: Context) {
        let c = context.coordinator
        c.update(source: source, version: version, decorationsVersion: decorationsVersion, metrics: metrics, force: false)
        if let r = scrollRequest, r != c.lastScroll {
            c.lastScroll = r
            c.scroll(toRow: r.row)
        }
    }

    public static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        NSWorkspace.shared.notificationCenter.removeObserver(coordinator)
    }

    /// Posted on the main thread when laid-out text should be dropped (memory pressure, M3-10).
    public static let purgeCachesNotification = Notification.Name("zddPurgeDiffLayoutCaches")

    /// Keeps the table's state between SwiftUI updates.
    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: NSTableView?
        weak var scroll: NSScrollView?
        weak var source: (any DiffTableSource)?
        var rows: [DisplayRow] = []
        var files: [FileDiff] = []
        var version = -1
        var decorationsVersion = -1
        var fileVersions: [Int: Int] = [:]
        var lastScroll: DiffScrollRequest?
        let menu = NSMenu()

        var metrics = DiffMetrics()
        var geometry = LineGeometry(metrics: DiffMetrics(), digits: 3)
        /// Laid-out text per line and side; cleared per file when its decorations change.
        var cache: [Int: [CacheKey: RenderedText]] = [:]
        var threadHeights: [ThreadID: (version: Int, width: CGFloat, height: CGFloat)] = [:]
        var appearance = PaletteAppearance.light
        var lastWidth: CGFloat = 0
        var lastTop = -1
        /// How far the diff is scrolled sideways.
        var lastLeft: CGFloat = 0
        /// The first line of a shift-click range.
        var anchor: (file: Int, side: DiffSide, line: Int)?

        /// `columns` is the wrap width in character cells, 0 when lines are not wrapped.
        struct CacheKey: Hashable { let ref: LineRef; let appearance: PaletteAppearance; let columns: Int }
        /// With word wrap on: each line's character cells, for row heights without layout.
        var lineColumns: [LineRef: LineColumns] = [:]

        var palette: DiffPalette { .palette(appearance) }
        var syntax: SyntaxPalette { .palette(appearance) }

        /// The palette appearance for the table as it is drawn now.
        func currentAppearance(_ table: NSTableView) -> PaletteAppearance {
            PaletteAppearance(table.effectiveAppearance,
                              increaseContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        }

        /// Redraws everything with the new palette when the appearance changed.
        func appearanceMayHaveChanged() {
            guard let table else { return }
            let now = currentAppearance(table)
            guard now != appearance else { return }
            appearance = now
            cache.removeAll()
            table.reloadData()
        }

        @objc func displayOptionsChanged(_ n: Notification) {
            appearanceMayHaveChanged()
        }

        @objc func purgeCaches(_ n: Notification) {
            purgeLayoutCaches()
        }

        /// Drops laid-out text, wrap measurements and thread heights (memory pressure, M3-10).
        /// Row heights do not change: each is measured again the same way when next asked for.
        func purgeLayoutCaches() {
            cache.removeAll()
            lineColumns.removeAll()
            threadHeights.removeAll()
        }

        /// Laid-out lines held now, for tests.
        var cachedLineCount: Int { cache.values.reduce(0) { $0 + $1.count } }

        func update(source: any DiffTableSource, version: Int, decorationsVersion: Int, metrics: DiffMetrics, force: Bool) {
            self.source = source
            guard let table else { return }
            let now = currentAppearance(table)
            let appearanceChanged = now != appearance
            appearance = now
            if force || version != self.version || metrics.fontSize != self.metrics.fontSize || metrics.tabWidth != self.metrics.tabWidth || metrics.fontFamily != self.metrics.fontFamily || metrics.wrapLines != self.metrics.wrapLines || appearanceChanged {
                self.version = version
                self.decorationsVersion = decorationsVersion
                self.metrics = metrics
                rows = source.diffRows
                files = source.diffFiles
                geometry = LineGeometry(metrics: metrics, digits: Self.digits(files),
                                          signs: files.reduce(1) { max($0, $1.combinedParents) })
                cache.removeAll()
                lineColumns.removeAll()
                threadHeights.removeAll()
                fileVersions = Dictionary(uniqueKeysWithValues: files.indices.map { ($0, source.decorationsVersion(file: $0)) })
                updateWidth()
                table.reloadData()
                return
            }
            if decorationsVersion != self.decorationsVersion {
                self.decorationsVersion = decorationsVersion
                var changed = Set<Int>()
                for f in files.indices {
                    let v = source.decorationsVersion(file: f)
                    if fileVersions[f] != v { fileVersions[f] = v; changed.insert(f) }
                }
                guard !changed.isEmpty else { return }
                for f in changed { cache[f] = nil }
                // Redraw only visible rows of those files: same heights, so nothing moves.
                let visible = table.rows(in: table.visibleRect)
                var redraw = IndexSet()
                for r in visible.location..<(visible.location + visible.length) where r < rows.count {
                    if let f = rows[r].file, changed.contains(f) { redraw.insert(r) }
                }
                if !redraw.isEmpty { table.reloadData(forRowIndexes: redraw, columnIndexes: [0]) }
            }
        }

        static func digits(_ files: [FileDiff]) -> Int {
            var m = 1
            for f in files { if let h = f.hunks.last { m = max(m, h.oldStart + h.oldCount, h.newStart + h.newCount) } }
            return String(m).count
        }

        /// Unified rows scroll sideways for long lines; split halves are clipped to the window.
        func updateWidth() {
            guard let table, let scroll, let column = table.tableColumns.first else { return }
            let visible = scroll.contentView.bounds.width
            var width = visible
            if !metrics.wrapLines, !rows.contains(where: { if case .split = $0 { true } else { false } }) {
                var longest = 0
                for f in files { for h in f.hunks { for l in h.lines { longest = max(longest, l.textRange.count) } } }
                let estimate = 2 * geometry.numberWidth + geometry.signWidth + CGFloat(min(longest, 2000) + 4) * geometry.charWidth
                width = max(visible, estimate)
            }
            // The minimum first: AppKit keeps `width` at or above it, so a narrower width set
            // before it would stay at the old one and the right edge would be cut off.
            column.minWidth = width
            column.width = width
            lastWidth = visible
        }

        // MARK: Scrolling

        /// Height of a file header row, which floats at the top while its file is on screen.
        static let fileHeaderHeight: CGFloat = 36

        func scroll(toRow row: Int) {
            guard let table, let scroll, row >= 0, row < rows.count else { return }
            let r = table.rect(ofRow: row)
            // Any other row goes just below its file's floating header, not under it.
            var y = r.minY
            if case .fileHeader = rows[row] {} else { y = max(0, y - Self.fileHeaderHeight) }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        /// Keeps the SwiftUI rows in the visible part of a table wider than the window. They are
        /// placed in the next layout pass, not here: AppKit moves the floating file header after
        /// it reports the scroll, so its position is still the old one now.
        func placeViewportRows() {
            table?.enumerateAvailableRowViews { row, _ in
                for case let v as ViewportRowView in row.subviews { v.needsLayout = true }
            }
        }

        @objc func boundsChanged(_ n: Notification) {
            guard let table else { return }
            let left = table.visibleRect.minX
            if left != lastLeft {
                lastLeft = left
                placeViewportRows()
            }
            // The first row below the floating file header is the one being read.
            let top = table.row(at: NSPoint(x: 0, y: table.visibleRect.minY + Self.fileHeaderHeight + 1))
            if top != lastTop, top >= 0 {
                lastTop = top
                source?.didScroll(topRow: top)
            }
        }

        @objc func frameChanged(_ n: Notification) {
            guard let table, let scroll else { return }
            let w = scroll.contentView.bounds.width
            guard abs(w - lastWidth) > 0.5 else { return }
            updateWidth()
            placeViewportRows()
            if metrics.wrapLines {
                // Wrapped lines break at the new width: every line row may change height.
                cache.removeAll()
                threadHeights.removeAll()
                table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
                let visible = table.rows(in: table.visibleRect)
                if visible.length > 0 {
                    table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<(visible.location + visible.length)),
                                     columnIndexes: [0])
                }
                return
            }
            // Thread rows wrap to the width, so their heights change with it.
            var threads = IndexSet()
            for (i, r) in rows.enumerated() { if case .thread = r { threads.insert(i) } }
            threadHeights.removeAll()
            if !threads.isEmpty { table.noteHeightOfRows(withIndexesChanged: threads) }
        }

        // MARK: Data source and delegate

        public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        /// File headers are group rows, so they float at the top while their file is on screen.
        public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
            guard row < rows.count, case .fileHeader = rows[row] else { return false }
            return true
        }

        public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            let line = metrics.rowHeight
            switch rows[row] {
            case .fileHeader: return Self.fileHeaderHeight
            case .expander: return 28
            case .placeholder(_, let reason): return PlaceholderBar.height(reason)
            case .hunkHeader: return line + 6
            case .unified(let r):
                guard metrics.wrapLines else { return line }
                return line * CGFloat(lineCount(r, side: nil))
            case .split(_, let left, let right):
                guard metrics.wrapLines else { return line }
                let n = max(left.map { lineCount($0, side: .old) } ?? 1, right.map { lineCount($0, side: .new) } ?? 1)
                return line * CGFloat(n)
            case .thread(let id): return threadHeight(id, width: tableView.visibleRect.width)
            }
        }

        /// With word wrap on: character cells per visual line for one side, from the cell's width
        /// as `LineRowView` draws it. Nil when lines are not wrapped.
        func wrapColumns(side: DiffSide?) -> Int? {
            guard metrics.wrapLines, let table, let column = table.tableColumns.first else { return nil }
            let width = column.width
            let half = (width / 2).rounded(.down)
            let cellWidth: CGFloat
            switch side {
            case nil: cellWidth = width
            case .old?: cellWidth = half
            case .new?: cellWidth = width - half - 1
            }
            let gutters = CGFloat(side == nil ? 2 : 1) * geometry.numberWidth
            let text = cellWidth - gutters - geometry.signWidth - geometry.charWidth
            return max(8, Int((text / geometry.charWidth).rounded(.down)))
        }

        /// Visual lines of one side of a line row with word wrap on.
        func lineCount(_ r: LineRef, side: DiffSide?) -> Int {
            guard let columns = wrapColumns(side: side) else { return 1 }
            if let c = lineColumns[r] { return c.lineCount(columns: columns) }
            let file = files[r.file]
            let enc = source?.encoding(file: r.file) ?? DetectedEncoding(encoding: .utf8, source: .utf8)
            let c = LineText.columns(file.text(of: file.hunks[r.hunk].lines[r.line]), encoding: enc, tabWidth: metrics.tabWidth)
            lineColumns[r] = c
            return c.lineCount(columns: columns)
        }

        func threadHeight(_ id: ThreadID, width: CGFloat) -> CGFloat {
            guard let source else { return 40 }
            let v = source.threadVersion(id)
            if let h = threadHeights[id], h.version == v, abs(h.width - width) < 0.5 { return h.height }
            let host = NSHostingView(rootView: source.threadView(id).frame(width: max(width, 200)))
            let h = max(ceil(host.fittingSize.height), 24)
            threadHeights[id] = (v, width, h)
            return h
        }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let source else { return nil }
            let p = palette
            let perform: (DiffAction) -> Void = { [weak self] a in self?.source?.perform(a) }
            switch rows[row] {
            case .fileHeader(let f):
                return host(tableView, "header", AnyView(FileHeaderBar(info: source.header(file: f), palette: p, perform: perform, file: f)))
            case .expander(let f, let gap):
                return host(tableView, "expander", AnyView(ExpanderBar(file: f, gap: gap, palette: p, perform: perform)))
            case .placeholder(let f, let reason):
                return host(tableView, "placeholder", AnyView(PlaceholderBar(file: f, reason: reason, palette: p, perform: perform)))
            case .thread(let id):
                return host(tableView, "thread", AnyView(source.threadView(id).frame(maxWidth: .infinity, alignment: .leading)))
            case .hunkHeader(let f, let h):
                let v = lineView(tableView)
                let hunk = files[f].hunks[h]
                let section = String(decoding: files[f].storage[hunk.sectionRange], as: UTF8.self)
                // A combined diff gives only the result's range; its parent ranges are not exact (1.1-03).
                let text = files[f].combinedParents > 0
                    ? "@@ +\(hunk.newStart),\(hunk.newCount) @@" + section
                    : "@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@" + section
                v.content = .text(LineText.plain(text, font: geometry.font, color: p.hunkHeaderText.nsColor),
                                  fill: p.hunkHeaderBackground.over(p.background).nsColor,
                                  indent: 2 * geometry.numberWidth + geometry.signWidth)
                v.accessibilityText = DiffAccessibility.hunk(hunk, section: section)
                return v
            case .unified(let r):
                let v = lineView(tableView)
                v.content = .unified(cell(r, side: nil))
                v.accessibilityText = DiffAccessibility.unified(line(r), text: plainText(r), comments: threadsBelow(row))
                return v
            case .split(_, let left, let right):
                let v = lineView(tableView)
                v.content = .split(left.map { cell($0, side: .old) }, right.map { cell($0, side: .new) })
                v.accessibilityText = DiffAccessibility.split(old: left.map { (line($0), plainText($0)) },
                                                              new: right.map { (line($0), plainText($0)) },
                                                              comments: threadsBelow(row))
                return v
            }
        }

        private func line(_ r: LineRef) -> DiffLine { files[r.file].hunks[r.hunk].lines[r.line] }

        /// The line's text as VoiceOver reads it, in the file's encoding.
        private func plainText(_ r: LineRef) -> String {
            let enc = source?.encoding(file: r.file) ?? DetectedEncoding(encoding: .utf8, source: .utf8)
            return LineText.decode(files[r.file].text(of: line(r)), encoding: enc, tabWidth: metrics.tabWidth).string
        }

        /// Comment threads shown right under `row`, which belong to its line.
        private func threadsBelow(_ row: Int) -> Int {
            var n = 0, i = row + 1
            while i < rows.count, case .thread = rows[i] { n += 1; i += 1 }
            return n
        }

        private func lineView(_ table: NSTableView) -> LineRowView {
            let v = (table.makeView(withIdentifier: .init("line"), owner: nil) as? LineRowView) ?? {
                let n = LineRowView(); n.identifier = .init("line"); return n
            }()
            v.geometry = geometry
            let p = palette
            v.emptyFill = p.gutterBackground.over(p.background).nsColor
            v.separator = p.separator.nsColor
            let find = FindPalette.palette(appearance)
            v.findMatch = find.match.over(p.background).nsColor
            v.findCurrent = find.current.over(p.background).nsColor
            v.findOutline = find.outline.nsColor
            v.onGutterClick = { [weak self, weak v] side, line, shift in
                guard let v else { return }
                self?.gutterClicked(view: v, side: side, line: line, shift: shift)
            }
            v.needsDisplay = true
            v.window?.invalidateCursorRects(for: v)
            return v
        }

        private func host(_ table: NSTableView, _ id: String, _ view: AnyView) -> NSView {
            if let h = table.makeView(withIdentifier: .init(id), owner: nil) as? ViewportRowView {
                h.rootView = view
                h.needsLayout = true
                return h
            }
            let h = ViewportRowView(rootView: view, clip: scroll?.contentView)
            h.identifier = .init(id)
            return h
        }

        /// One side of a line. `side` nil means a unified row (both numbers).
        func cell(_ r: LineRef, side: DiffSide?) -> LineCell {
            let p = palette
            let file = files[r.file]
            let line = file.hunks[r.hunk].lines[r.line]
            let columns = wrapColumns(side: side)
            let key = CacheKey(ref: r, appearance: appearance, columns: columns ?? 0)
            let text: RenderedText
            if let t = cache[r.file]?[key] {
                text = t
            } else {
                let deco = source?.decorations(for: r) ?? .none
                let enc = source?.encoding(file: r.file) ?? DetectedEncoding(encoding: .utf8, source: .utf8)
                text = LineText.render(file.text(of: line), encoding: enc, decorations: deco, font: geometry.font,
                                       color: p.text.nsColor, syntax: syntax, tabWidth: metrics.tabWidth,
                                       wrapColumns: columns)
                cache[r.file, default: [:]][key] = text
            }
            func solid(_ c: RGBA) -> NSColor { c.over(p.background).nsColor }
            var fill = p.background.nsColor, gutter = solid(p.gutterBackground), word = NSColor.clear
            var sign = " ", signColor = p.secondaryText.nsColor
            switch line.kind {
            case .addition:
                fill = solid(p.additionBackground); gutter = solid(p.additionGutter); word = solid(p.additionWord)
                sign = "+"; signColor = NSColor.systemGreen
            case .deletion:
                fill = solid(p.deletionBackground); gutter = solid(p.deletionGutter); word = solid(p.deletionWord)
                sign = "-"; signColor = NSColor.systemRed
            case .context:
                break
            }
            // A combined diff shows one mark per parent and takes no comments (1.1-03).
            let combined = file.combinedParents > 0
            if combined { sign = String(decoding: file.parentMarks(of: line), as: UTF8.self) }
            let old = line.oldNumber.map(String.init) ?? ""
            let new = line.newNumber.map(String.init) ?? ""
            let numbers: [String]
            let target: (side: DiffSide, line: Int)?
            switch side {
            case nil:
                numbers = [old, new]
                target = line.kind == .deletion ? line.oldNumber.map { (side: DiffSide.old, line: $0) } : line.newNumber.map { (side: DiffSide.new, line: $0) }
            case .old?:
                numbers = [old]
                target = line.oldNumber.map { (side: DiffSide.old, line: $0) }
            case .new?:
                numbers = [new]
                target = line.newNumber.map { (side: DiffSide.new, line: $0) }
            }
            return LineCell(numbers: numbers, sign: sign, text: text, fill: fill, gutterFill: gutter, wordFill: word,
                            numberColor: p.secondaryText.nsColor, signColor: signColor, anchor: combined ? nil : target)
        }

        // MARK: Comments

        func gutterClicked(view: LineRowView, side: DiffSide, line: Int, shift: Bool) {
            guard let table else { return }
            let row = table.row(for: view)
            guard row >= 0, let f = rows[row].file else { return }
            if shift, let a = anchor, a.file == f, a.side == side {
                source?.perform(.comment(file: f, side: side, lines: min(a.line, line)...max(a.line, line)))
            } else {
                source?.perform(.comment(file: f, side: side, lines: line...line))
            }
            anchor = (f, side, line)
        }

        public func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, table.clickedRow >= 0, table.clickedRow < rows.count else { return }
            let row = rows[table.clickedRow]
            if let f = row.file {
                if let a = commentTarget(row) {
                    let item = NSMenuItem(title: L("Add Comment"), action: #selector(addComment(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = [f, a.side == .old ? 0 : 1, a.line]
                    menu.addItem(item)
                }
                let copy = NSMenuItem(title: L("Copy Line"), action: #selector(copyLine(_:)), keyEquivalent: "")
                copy.target = self
                copy.tag = table.clickedRow
                if commentTarget(row) != nil { menu.addItem(copy) }
                let view = NSMenuItem(title: L("Toggle Viewed"), action: #selector(toggleViewed(_:)), keyEquivalent: "")
                view.target = self
                view.tag = f
                menu.addItem(view)
            }
        }

        func commentTarget(_ row: DisplayRow) -> (side: DiffSide, line: Int)? {
            switch row {
            case .unified(let r):
                let l = files[r.file].hunks[r.hunk].lines[r.line]
                return l.kind == .deletion ? l.oldNumber.map { (side: DiffSide.old, line: $0) } : l.newNumber.map { (side: DiffSide.new, line: $0) }
            case .split(_, let left, let right):
                if let r = right, let n = files[r.file].hunks[r.hunk].lines[r.line].newNumber { return (side: .new, line: n) }
                if let l = left, let n = files[l.file].hunks[l.hunk].lines[l.line].oldNumber { return (side: .old, line: n) }
                return nil
            default: return nil
            }
        }

        @objc func addComment(_ item: NSMenuItem) {
            guard let v = item.representedObject as? [Int], v.count == 3 else { return }
            source?.perform(.comment(file: v[0], side: v[1] == 0 ? .old : .new, lines: v[2]...v[2]))
        }

        @objc func toggleViewed(_ item: NSMenuItem) { source?.perform(.toggleViewed(file: item.tag)) }

        @objc func copyLine(_ item: NSMenuItem) {
            let refs: [LineRef]
            switch rows[item.tag] {
            case .unified(let r): refs = [r]
            case .split(_, let l, let r): refs = [r ?? l].compactMap { $0 }
            default: refs = []
            }
            guard let r = refs.first else { return }
            let line = files[r.file].hunks[r.hunk].lines[r.line]
            let enc = source?.encoding(file: r.file) ?? DetectedEncoding(encoding: .utf8, source: .utf8)
            NSPasteboard.general.clearContents()
            let plain = DetectedEncoding(encoding: enc.encoding, source: enc.source)
            NSPasteboard.general.setString(TextDecoding.decode(files[r.file].text(of: line), as: plain), forType: .string)
        }
    }
}

/// A table that keeps keyboard focus off single-letter shortcuts' way and draws no selection.
final class DiffNSTableView: NSTableView {
    override var acceptsFirstResponder: Bool { true }
    /// Called when light/dark or high contrast may have changed.
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}
