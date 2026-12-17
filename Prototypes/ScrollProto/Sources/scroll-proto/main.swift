import AppKit
import Foundation
import QuartzCore
import ScrollProtoCore

// scroll-proto — M0-05 / M0-06 prototype.
//
//   scroll-proto                         interactive window: 100k-row split diff, drag to
//                                        select within one side, ⌘C copies that side only
//   scroll-proto --autoscroll [--seconds 20] [--speed 3] [--report FILE]
//                                        scrolls on the display link and measures real frame
//                                        intervals — run this on the target Mac (M1 Air)
//   scroll-proto --bench [--rows N] [--report FILE]
//                                        headless: lays out and renders frames offscreen and
//                                        reports CPU cost per frame (CI smoke test)

var args = CommandLine.arguments.dropFirst()
var mode = "interactive", rowCount = 100_000, seconds = 20.0, speed = 3.0
var reportPath: String?
while let a = args.popFirst() {
    switch a {
    case "--bench": mode = "bench"
    case "--autoscroll": mode = "autoscroll"
    case "--rows": rowCount = args.popFirst().flatMap(Int.init) ?? rowCount
    case "--seconds": seconds = args.popFirst().flatMap(Double.init) ?? seconds
    case "--speed": speed = args.popFirst().flatMap(Double.init) ?? speed
    case "--report": reportPath = args.popFirst()
    default:
        FileHandle.standardError.write(Data("unknown argument \(a)\n".utf8)); exit(2)
    }
}

let genStart = ContinuousClock.now
let rows = SyntheticDiff.rows(count: rowCount)
let genTime = ContinuousClock.now - genStart
let controller = DiffController(rows: rows)

@MainActor
func writeReport(_ text: String) {
    print(text)
    if let reportPath { try? text.write(toFile: reportPath, atomically: true, encoding: .utf8) }
}

func machine() -> String {
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    var buf = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname("hw.model", &buf, &size, nil, 0)
    let model = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    return "\(model), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
}

let app = NSApplication.shared

switch mode {
case "bench":
    app.setActivationPolicy(.prohibited)
    let frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .aqua)
    let (scroll, table) = makeDiffScrollView(controller: controller, frame: frame)
    window.contentView = scroll
    scroll.layoutSubtreeIfNeeded()
    guard let rep = scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds) else { exit(1) }
    var report = "# scroll-proto --bench\nmachine: \(machine())\nrows: \(rows.count), generated in \(genTime)\n\n"
    report += "Offscreen layout + draw time per frame (CPU only; not a 60 fps measurement — use --autoscroll on the target Mac).\n\n"
    var allOK = true
    for (name, step, frames) in [("smooth scroll, 3 rows/frame", 3.0, 600), ("scrollbar drag, 400 rows/frame", 400.0, 240)] {
        var stats = FrameStats(targetFPS: 60)
        var y: CGFloat = 0
        controller.drawnRows = 0
        let missesBefore = controller.cache.misses
        let maxY = table.bounds.height - scroll.contentView.bounds.height
        for _ in 0..<frames {
            y += CGFloat(step) * controller.rowHeight
            if y > maxY { y = 0 }
            let t0 = ContinuousClock.now
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            scroll.layoutSubtreeIfNeeded()
            scroll.cacheDisplay(in: scroll.bounds, to: rep)
            let d = ContinuousClock.now - t0
            stats.record(milliseconds: Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000)
        }
        report += stats.report(title: name)
        report += "rows drawn: \(controller.drawnRows)  line cache misses: \(controller.cache.misses - missesBefore)\n\n"
        if controller.drawnRows == 0 { allOK = false; report += "ERROR: nothing was drawn\n" }
    }
    writeReport(report)
    exit(allOK ? 0 : 1)

case "autoscroll":
    app.setActivationPolicy(.regular)
    let frame = NSRect(x: 100, y: 100, width: 1400, height: 900)
    let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = "scroll-proto — autoscroll"
    let (scroll, table) = makeDiffScrollView(controller: controller, frame: frame)
    window.contentView = scroll
    window.makeKeyAndOrderFront(nil)
    app.activate()
    let driver = AutoscrollDriver(scroll: scroll, table: table, rowHeight: controller.rowHeight,
                                  speed: CGFloat(speed), seconds: seconds) { stats in
        var r = "# scroll-proto --autoscroll\nmachine: \(machine())\nrows: \(rows.count), speed \(speed) rows/frame\n"
        r += "Pass mark (design plan M0-05): at least 99% of frames within one display refresh.\n\n"
        r += stats.report(title: "display-link frame intervals")
        writeReport(r)
        exit(stats.onBudgetRatio >= 0.99 ? 0 : 1)
    }
    let link = scroll.displayLink(target: driver, selector: #selector(AutoscrollDriver.tick(_:)))
    link.add(to: .main, forMode: .common)
    driver.link = link
    app.run()

default:
    app.setActivationPolicy(.regular)
    let frame = NSRect(x: 100, y: 100, width: 1400, height: 900)
    let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
    window.title = "scroll-proto — \(rows.count) rows · drag to select one side · ⌘C copies"
    let (scroll, table) = makeDiffScrollView(controller: controller, frame: frame)
    window.contentView = scroll
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(table)
    // Minimal menu so ⌘C and ⌘Q work.
    let main = NSMenu()
    let appItem = NSMenuItem(); main.addItem(appItem)
    let appMenu = NSMenu(); appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    let editItem = NSMenuItem(); main.addItem(editItem)
    let edit = NSMenu(title: "Edit"); edit.addItem(withTitle: "Copy", action: #selector(DiffTable.copy(_:)), keyEquivalent: "c")
    editItem.submenu = edit
    app.mainMenu = main
    app.activate()
    app.run()
}
