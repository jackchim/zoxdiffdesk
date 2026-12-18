import AppKit
import SwiftUI

extension View {
    /// Gives the keyboard to the field bound to `focus` when the view appears (M3-14).
    ///
    /// On macOS 26 a focus request made as the view appears is dropped while an AppKit view,
    /// such as the diff table, is the window's first responder; the command palette then opened
    /// with nothing typed into it. So the AppKit view is asked to give up the keyboard first, and
    /// the request is repeated for a moment until it takes.
    func focusOnAppear(_ focus: FocusState<Bool>.Binding) -> some View {
        modifier(FocusOnAppear(focus: focus))
    }
}

private struct FocusOnAppear: ViewModifier {
    let focus: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .onAppear { request() }
            .task {
                for _ in 0..<10 {
                    try? await Task.sleep(for: .milliseconds(50))
                    if Task.isCancelled || focus.wrappedValue { return }
                    request()
                }
            }
    }

    @MainActor private func request() { moveKeyboard(to: focus) }
}

/// Gives the keyboard to a SwiftUI field that is already on screen, taking it from an AppKit
/// view (the diff table) first, which macOS 26 does not do by itself (M3-14).
@MainActor
func moveKeyboard(to focus: FocusState<Bool>.Binding) {
    if let window = NSApp.keyWindow, !(window.firstResponder is NSText) {
        window.makeFirstResponder(nil)
    }
    focus.wrappedValue = true
}
