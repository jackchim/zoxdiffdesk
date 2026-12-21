import AppKit
import DiffCore
@testable import DiffUI
import SwiftUI
import Testing

/// How the diff table fits its window (v0.0.2): the column follows the window both ways, and
/// SwiftUI rows stay in view when one long line makes the table wider than the window.
@MainActor
struct DiffTableLayoutTests {
    /// A diff of one file held in memory.
    final class Source: DiffTableSource {
        let diffFiles: [FileDiff]
        var diffRows: [DisplayRow]

        init(line: String, layout: DisplayRowBuilder.Layout = .unified) throws {
            let patch = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-old\n+\(line)\n"
            diffFiles = try DiffStreamParser.parse(Array(patch.utf8)).files
            diffRows = DisplayRowBuilder(layout: layout).rows(for: diffFiles)
        }

        func show(_ layout: DisplayRowBuilder.Layout) { diffRows = DisplayRowBuilder(layout: layout).rows(for: diffFiles) }
        func decorations(for ref: LineRef) -> LineDecorations { .none }
        func decorationsVersion(file: Int) -> Int { 0 }
        func encoding(file: Int) -> DetectedEncoding { DetectedEncoding(encoding: .utf8, source: .utf8) }
        func header(file: Int) -> FileHeaderInfo { FileHeaderInfo(path: "a.txt", status: "M", additions: 1, deletions: 1) }
        func threadView(_ id: ThreadID) -> AnyView { AnyView(EmptyView()) }
        func threadVersion(_ id: ThreadID) -> Int { 0 }
        func perform(_ action: DiffAction) {}
        func didScroll(topRow: Int) {}
    }

    /// The table in an offscreen window.
    struct Shown {
        let window: NSWindow
        let host: NSHostingView<DiffTableView>
        let table: NSTableView
        let clip: NSClipView

        @MainActor init(_ source: Source, width: CGFloat) throws {
            host = NSHostingView(rootView: DiffTableView(source: source, version: 1, decorationsVersion: 0))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            table = try #require(Self.find(NSTableView.self, in: host))
            clip = try #require(table.enclosingScrollView?.contentView)
            layOut()
        }

        @MainActor func resize(to width: CGFloat) {
            window.setContentSize(NSSize(width: width, height: 400))
            layOut()
        }

        @MainActor func layOut() {
            host.layoutSubtreeIfNeeded()
            table.layoutSubtreeIfNeeded()
            host.display()
        }

        @MainActor var columnWidth: CGFloat { table.tableColumns[0].width }

        /// The file header's SwiftUI view, in the clip view's coordinates.
        @MainActor func header() throws -> NSRect {
            let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
            layOut()
            let v = try #require(Self.find(ViewportRowView.self, in: row))
            let inner = try #require(v.subviews.first)
            return inner.convert(inner.bounds, to: clip)
        }

        @MainActor static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let v = view as? T { return v }
            for s in view.subviews { if let v = find(type, in: s) { return v } }
            return nil
        }
    }

    @Test func theColumnFollowsTheWindowBothWays() throws {
        let shown = try Shown(try Source(line: "new"), width: 900)
        #expect(abs(shown.columnWidth - shown.clip.bounds.width) < 1)
        // One big step narrower, as when a side pane opens or the window is tiled.
        for width in [500.0, 700, 420, 419] {
            shown.resize(to: width)
            #expect(abs(shown.columnWidth - shown.clip.bounds.width) < 1,
                    "window \(width): column \(shown.columnWidth), visible \(shown.clip.bounds.width)")
        }
    }

    @Test func splitViewFitsTheWindowAfterALongUnifiedLine() throws {
        let source = try Source(line: String(repeating: "x", count: 300))
        let shown = try Shown(source, width: 600)
        #expect(shown.columnWidth > 1500, "a long unified line scrolls sideways")
        source.show(.split)
        shown.host.rootView = DiffTableView(source: source, version: 2, decorationsVersion: 0)
        shown.layOut()
        #expect(abs(shown.columnWidth - shown.clip.bounds.width) < 1,
                "column \(shown.columnWidth), visible \(shown.clip.bounds.width)")
    }

    @Test func fileHeadersStayInViewBesideALongLine() throws {
        let shown = try Shown(try Source(line: String(repeating: "x", count: 300)), width: 600)
        #expect(shown.columnWidth > 1500)
        for x in [0.0, 350, 900] {
            shown.clip.scroll(to: NSPoint(x: x, y: 0))
            shown.table.enclosingScrollView?.reflectScrolledClipView(shown.clip)
            let header = try shown.header(), seen = shown.clip.bounds
            #expect(abs(header.minX - seen.minX) < 1 && abs(header.width - seen.width) < 1,
                    "scrolled \(x): header \(header), visible \(seen)")
        }
    }

    @Test func aViewportRowStaysInsideItsRow() {
        let row = NSRect(x: 0, y: 0, width: 1000, height: 36)
        func seen(_ x: CGFloat, _ width: CGFloat) -> NSRect { NSRect(x: x, y: -50, width: width, height: 400) }
        #expect(ViewportRowView.frame(in: row, seen: nil) == row)
        #expect(ViewportRowView.frame(in: row, seen: seen(0, 1200)) == row)
        #expect(ViewportRowView.frame(in: row, seen: seen(200, 400)) == NSRect(x: 200, y: 0, width: 400, height: 36))
        // The scroll view bounces past both ends.
        #expect(ViewportRowView.frame(in: row, seen: seen(-80, 400)).minX == 0)
        #expect(ViewportRowView.frame(in: row, seen: seen(900, 400)).maxX == 1000)
    }
}
