import AppKit
import SwiftUI

/// The kind of AppKit view to look for behind a SwiftUI control.
enum KeyboardTarget {
    /// A `TextField`.
    case textField
    /// A `TextEditor`.
    case textView
    /// A `List`.
    case list

    @MainActor func matches(_ view: NSView) -> Bool {
        switch self {
        case .textField: (view as? NSTextField)?.isEditable == true
        case .textView: (view as? NSTextView)?.isEditable == true && (view as? NSTextView)?.isFieldEditor == false
        case .list: view is NSTableView
        }
    }
}

extension View {
    /// Gives the keyboard to the control this is attached to whenever `request` becomes a new
    /// value; nil asks for nothing. `taken` runs once the control has it.
    ///
    /// It asks AppKit directly instead of setting a `FocusState`: on macOS 27.2 that did nothing
    /// for the search field in the toolbar, not even after `moveKeyboard(to:)`. It also answers
    /// only for a control in a window, which a comment editor needs: its row is measured in an
    /// offscreen copy first.
    func takesKeyboard(_ target: KeyboardTarget, request: Int?, taken: @escaping @MainActor () -> Void = {}) -> some View {
        background(KeyboardAnchor(target: target, request: request, taken: taken).accessibilityHidden(true))
    }

    /// Has a `List` measure its rows again when `state` changes, and once when it appears.
    ///
    /// On macOS 27 a list that starts with one or two rows keeps them at AppKit's default 24
    /// points, whatever they hold: in a new repository or a `--depth 1` clone the line with the
    /// commit's hash, author and date was cut off until the next reload.
    func measuresRowsAgain(when state: [Int]) -> some View {
        background(RowMeasurer(state: state).accessibilityHidden(true))
    }
}

private struct RowMeasurer: NSViewRepresentable {
    let state: [Int]

    func makeNSView(context: Context) -> RowMeasurerView { RowMeasurerView() }
    func updateNSView(_ view: RowMeasurerView, context: Context) { view.state = state }
}

/// An invisible view behind a list that tells its table to ask for row heights again.
final class RowMeasurerView: ControlFinderView {
    var state: [Int] = [] {
        didSet { if state != oldValue { measureSoon() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        measureSoon()
    }

    /// Only short lists start with the wrong height; a long one would measure for nothing each
    /// time another page of commits loads.
    private static let mostRows = 10

    /// After SwiftUI has put the rows in the table.
    private func measureSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let table = self?.control(.list) as? NSTableView,
                  (1...Self.mostRows).contains(table.numberOfRows) else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<table.numberOfRows))
            }
        }
    }
}

private struct KeyboardAnchor: NSViewRepresentable {
    let target: KeyboardTarget
    let request: Int?
    let taken: @MainActor () -> Void

    func makeNSView(context: Context) -> KeyboardAnchorView { KeyboardAnchorView() }

    func updateNSView(_ view: KeyboardAnchorView, context: Context) {
        view.target = target
        view.taken = taken
        view.request = request
    }
}

/// An invisible view behind a control, the size of the control, that finds it and makes it the
/// window's first responder.
final class KeyboardAnchorView: ControlFinderView {
    var target = KeyboardTarget.textField
    var taken: @MainActor () -> Void = {}
    var request: Int? {
        didSet {
            if request == nil { served = nil }
            if request != oldValue { serveSoon() }
        }
    }
    /// The last request answered, so a redraw does not take the keyboard again.
    private var served: Int?
    private var attempts = 0

    /// How often, and how long apart, to look for a control that is not on screen yet.
    private static let maxAttempts = 20
    private static let retryDelay: TimeInterval = 0.05

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        serveSoon()
    }

    /// After the current SwiftUI update, which may still be adding the control.
    private func serveSoon() {
        attempts = 0
        DispatchQueue.main.async { [weak self] in self?.serve() }
    }

    private func serve() {
        guard let request, request != served, let window else { return }
        guard let control = control(target), window.makeFirstResponder(control) else {
            attempts += 1
            guard attempts < Self.maxAttempts else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in self?.serve() }
            return
        }
        served = request
        taken()
    }
}

/// An invisible view behind a SwiftUI control, the size of the control, that can find the AppKit
/// view SwiftUI made for it.
class ControlFinderView: NSView {
    /// Never in the way of the control's own clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The nearest matching view that covers this one's centre.
    func control(_ target: KeyboardTarget) -> NSView? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let centre = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        var up = superview
        while let v = up {
            if let found = search(v, for: target, covering: centre) { return found }
            up = v.superview
        }
        return nil
    }

    private func search(_ view: NSView, for target: KeyboardTarget, covering point: NSPoint) -> NSView? {
        if target.matches(view) {
            // A list or an editor scrolls: what is on screen is its scroll view.
            let shown = view.enclosingScrollView ?? view
            return shown.convert(shown.bounds, to: nil).contains(point) ? view : nil
        }
        for sub in view.subviews {
            if let found = search(sub, for: target, covering: point) { return found }
        }
        return nil
    }
}
