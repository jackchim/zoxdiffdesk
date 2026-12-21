import AppKit
import SwiftUI

/// A diff row made in SwiftUI (file header, expander, placeholder, comment thread), kept to the
/// part of the row that is on screen.
///
/// In unified view the table is as wide as its longest line. A header laid out over that whole
/// width put its counts, encoding menu and "Viewed" box beyond the window's edge as soon as one
/// line was long. Here the SwiftUI view is as wide as the visible area and follows it sideways.
final class ViewportRowView: NSView {
    private let host: NSHostingView<AnyView>
    /// The clip view of the table's scroll view.
    weak var clip: NSClipView?

    var rootView: AnyView {
        get { host.rootView }
        set { host.rootView = newValue }
    }

    init(rootView: AnyView, clip: NSClipView?) {
        host = NSHostingView(rootView: rootView)
        self.clip = clip
        super.init(frame: .zero)
        addSubview(host)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override var isFlipped: Bool { true }

    /// Moves the SwiftUI view to the visible part of the row.
    override func layout() {
        super.layout()
        let f = Self.frame(in: bounds, seen: visiblePart())
        if host.frame != f { host.frame = f }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    /// The clip view's area in this row's coordinates; nil before the row is on screen.
    private func visiblePart() -> NSRect? {
        guard let clip, let window, clip.window === window else { return nil }
        return convert(clip.bounds, from: clip)
    }

    /// `bounds`, narrowed to what is `seen` of it. Stays inside `bounds` while the scroll view
    /// bounces past either end.
    static func frame(in bounds: NSRect, seen: NSRect?) -> NSRect {
        guard let seen, seen.width > 0, seen.width < bounds.width else { return bounds }
        var f = bounds
        f.size.width = seen.width
        f.origin.x = min(max(seen.minX, bounds.minX), bounds.maxX - seen.width)
        return f
    }
}
