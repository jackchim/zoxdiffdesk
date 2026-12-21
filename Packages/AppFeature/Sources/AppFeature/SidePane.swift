import SwiftUI

/// The widths a side pane may have beside the diff.
struct SidePaneLimits: Equatable {
    var minimum: CGFloat
    /// The width until the user drags the divider.
    var ideal: CGFloat
    var maximum: CGFloat
    /// The diff keeps at least this much, unless the pane is already at its own minimum.
    var diffMinimum: CGFloat = 400

    /// Beside a commit's or a range's diff.
    static let fileTree = SidePaneLimits(minimum: 180, ideal: 260, maximum: 480)
    /// Beside the diff of uncommitted changes, whose rows also hold a button.
    static let workingTree = SidePaneLimits(minimum: 200, ideal: 280, maximum: 480)

    /// The pane's width when the user chose `chosen` (0: nothing chosen yet) and both panes
    /// share `available`. The choice itself is not changed, so it comes back with the room.
    func width(chosen: CGFloat, available: CGFloat) -> CGFloat {
        let wanted = chosen > 0 ? chosen : ideal
        let most = max(minimum, min(maximum, available - diffMinimum))
        return min(max(wanted, minimum), most)
    }
}

/// The main window's sizes and the widths of its fixed columns.
public enum WindowLayout {
    static let sidebarWidth: CGFloat = 220
    static let commitListWidth: CGFloat = 340

    /// Wide enough for the sidebar, the commit list, the file tree and the diff together, so
    /// no column is cut off at the window's edge; 10 points go to the dividers.
    public static let minimum = CGSize(
        width: sidebarWidth + commitListWidth + SidePaneLimits.fileTree.minimum + SidePaneLimits.fileTree.diffMinimum + 10,
        height: 600)
    /// The first window's size; macOS makes it fit a smaller screen.
    public static let initial = CGSize(width: 1440, height: 900)
}

/// A side pane and the diff, with a divider to drag. The chosen width is kept under `key`.
///
/// `HSplitView` starts over at an even split each time it is made, which is every time another
/// commit loads, so the file tree kept jumping to its widest.
struct SidePane<Side: View, Main: View>: View {
    private let limits: SidePaneLimits
    private let shown: Bool
    private let side: Side
    private let main: Main
    @AppStorage private var chosen: Double
    /// The width being dragged to; stored when the drag ends.
    @State private var dragged: CGFloat?
    /// The pane's width when the drag began.
    @State private var dragStart: CGFloat?

    init(key: String, limits: SidePaneLimits, shown: Bool = true,
         @ViewBuilder side: () -> Side, @ViewBuilder main: () -> Main) {
        _chosen = AppStorage(wrappedValue: 0, key)
        self.limits = limits
        self.shown = shown
        self.side = side()
        self.main = main()
    }

    var body: some View {
        GeometryReader { g in
            // The divider itself takes a point.
            let available = g.size.width - (shown ? 1 : 0)
            let width = limits.width(chosen: dragged ?? chosen, available: available)
            HStack(spacing: 0) {
                if shown {
                    side.frame(width: width)
                    divider(width: width, available: available).zIndex(1)
                }
                main.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func divider(width: CGFloat, available: CGFloat) -> some View {
        Divider()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { d in
                                let start = dragStart ?? width
                                dragStart = start
                                dragged = limits.width(chosen: max(start + d.translation.width, 1), available: available)
                            }
                            .onEnded { _ in
                                if let dragged { chosen = dragged }
                                dragged = nil
                                dragStart = nil
                            }
                    )
            }
            // Read and moved as a slider, as VoiceOver could with the split view's own divider.
            .accessibilityRepresentation {
                Slider(value: Binding(get: { width }, set: { chosen = limits.width(chosen: $0, available: available) }),
                       in: limits.minimum...limits.maximum, step: 20) { Text(L("Width of the file list")) }
                    .accessibilityValue(Text(verbatim: "\(Int(width))"))
                    .accessibilityIdentifier("sidePaneDivider")
            }
    }
}
