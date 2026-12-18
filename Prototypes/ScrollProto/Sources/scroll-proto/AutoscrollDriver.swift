import AppKit
import QuartzCore
import ScrollProtoCore

/// Scrolls the table a fixed distance on every display-link callback and records the real
/// interval between frames. A frame that took longer than one refresh shows up as a longer
/// interval, which is exactly what a user perceives as a hitch.
@MainActor
final class AutoscrollDriver: NSObject {
    let scroll: NSScrollView
    let table: NSTableView
    let step: CGFloat
    let deadline: CFTimeInterval
    let onFinish: @MainActor (FrameStats) -> Void
    var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var stats = FrameStats(targetFPS: 60)
    private var y: CGFloat = 0

    init(scroll: NSScrollView, table: NSTableView, rowHeight: CGFloat, speed: CGFloat, seconds: Double,
         onFinish: @escaping @MainActor (FrameStats) -> Void) {
        self.scroll = scroll; self.table = table
        step = speed * rowHeight
        deadline = CACurrentMediaTime() + seconds
        self.onFinish = onFinish
    }

    @objc func tick(_ link: CADisplayLink) {
        if last == 0 {
            // Budget follows the display (60 Hz on an M1 Air, 120 Hz on ProMotion).
            let hz = link.targetTimestamp > link.timestamp ? 1 / (link.targetTimestamp - link.timestamp) : 60
            stats = FrameStats(targetFPS: hz.rounded())
        } else {
            stats.record(milliseconds: (link.timestamp - last) * 1000)
        }
        last = link.timestamp
        y += step
        if y > table.bounds.height - scroll.contentView.bounds.height { y = 0 }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        if CACurrentMediaTime() > deadline {
            link.invalidate()
            onFinish(stats)
        }
    }
}
