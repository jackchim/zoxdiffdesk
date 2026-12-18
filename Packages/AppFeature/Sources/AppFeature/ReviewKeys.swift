import AppKit
import ReviewStore
import SwiftUI

/// Single-key shortcuts (design plan §7.8): J/K commits, N/P hunks, ]/[ files, V viewed,
/// Space fold, ⌥A approve, ⌥R request changes. They never fire while text is being typed.
@MainActor
enum ReviewKeys {
    /// Returns true when the key was used.
    static func handle(_ event: NSEvent, model: RepositoryModel) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command) || mods.contains(.control) { return false }
        if event.window?.firstResponder is NSText { return false }
        if event.window?.attachedSheet != nil || NSApp?.modalWindow != nil || model.paletteShown { return false }
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let review = model.review
        if mods.contains(.option) {
            switch key {
            case "a": if let r = review { Task { await r.setStatus(.approved) } }; return review != nil
            case "r": if let r = review { Task { await r.setStatus(.changesRequested) } }; return review != nil
            default: return false
            }
        }
        if mods.contains(.shift) && key != "]" && key != "[" { return false }
        switch key {
        case "j": model.moveSelection(by: 1)
        case "k": model.moveSelection(by: -1)
        case "n": review?.moveHunk(by: 1)
        case "p": review?.moveHunk(by: -1)
        case "]": review?.moveFile(by: 1)
        case "[": review?.moveFile(by: -1)
        case "v": if let r = review { Task { await r.toggleViewedCurrent() } }
        case " ": if let r = review { Task { await r.toggleCollapsedCurrent() } }
        default: return false
        }
        return true
    }
}

/// Menu commands with ⌘ shortcuts (design plan §7.8).
public struct AppCommands: Commands {
    let model: RepositoryModel

    public init(model: RepositoryModel) { self.model = model }

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L("Open Repository…")) { RootActions.openPanel(model) }
                .keyboardShortcut("o")
        }
        CommandGroup(after: .toolbar) {
            Button(L("Unified View")) { model.layout = .unified }.keyboardShortcut("1")
            Button(L("Split View")) { model.layout = .split }.keyboardShortcut("2")
            Button(model.showFileTree ? L("Hide File Tree") : L("Show File Tree")) { model.showFileTree.toggle() }
                .keyboardShortcut("b", modifiers: [.command, .option])
            Divider()
        }
        CommandGroup(after: .textEditing) {
            Button(L("Command Palette…")) { model.showPalette() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Button(L("Go to Line…")) { model.showPalette(query: ":") }
                .keyboardShortcut("l")
                .disabled(model.review == nil)
            Divider()
            Button(L("Find in Diff…")) { model.review?.showFindBar() }
                .keyboardShortcut("f")
                .disabled(model.review == nil)
            Button(L("Find Next")) { if let r = model.review { Task { await r.findNext() } } }
                .keyboardShortcut("g")
                .disabled(model.review?.findMatches.isEmpty ?? true)
            Button(L("Find Previous")) { if let r = model.review { Task { await r.findNext(by: -1) } } }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model.review?.findMatches.isEmpty ?? true)
        }
        CommandGroup(replacing: .help) {
            Button(L("Getting Started")) { model.helpPage = .gettingStarted }
            Button(L("Keyboard Shortcuts")) { model.helpPage = .shortcuts }
                .keyboardShortcut("/")
            Button(L("Acknowledgements")) { model.helpPage = .acknowledgements }
            Divider()
            Button(L("Generate Diagnostic Report…")) { Task { await model.showDiagnosticReport() } }
        }
        CommandMenu(L("Go")) {
            Button(L("Choose Range…")) { NotificationCenter.default.post(name: .zddFocusRevision, object: nil) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Button(L("Search Commits")) { NotificationCenter.default.post(name: .zddFocusSearch, object: nil) }
                .keyboardShortcut("f", modifiers: [.command, .option])
            Button(L("Reload History")) { Task { await model.show(revision: model.revision) } }
                .keyboardShortcut("r")
                .disabled(model.repository == nil)
            Divider()
            Button(L("Next Commit (J)")) { model.moveSelection(by: 1) }
            Button(L("Previous Commit (K)")) { model.moveSelection(by: -1) }
            Button(L("Next File (])")) { model.review?.moveFile(by: 1) }
            Button(L("Previous File ([)")) { model.review?.moveFile(by: -1) }
            Button(L("Next Hunk (N)")) { model.review?.moveHunk(by: 1) }
            Button(L("Previous Hunk (P)")) { model.review?.moveHunk(by: -1) }
        }
        CommandMenu(L("Review")) {
            Button(L("Toggle Viewed (V)")) { if let r = model.review { Task { await r.toggleViewedCurrent() } } }
            Button(L("Fold File (Space)")) { if let r = model.review { Task { await r.toggleCollapsedCurrent() } } }
            Divider()
            Button(L("Approve (⌥A)")) { if let r = model.review { Task { await r.setStatus(.approved) } } }
            Button(L("Request Changes (⌥R)")) { if let r = model.review { Task { await r.setStatus(.changesRequested) } } }
            Button(L("Mark Unreviewed")) { if let r = model.review { Task { await r.setStatus(.unreviewed) } } }
            Divider()
            Button(L("Export as Markdown…")) { RootActions.export(model, .markdown) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.review == nil)
            Button(L("Export as JSON…")) { RootActions.export(model, .json) }
                .disabled(model.review == nil)
            Button(L("Export All Reviews…")) { RootActions.exportAll(model) }
                .disabled(model.repository == nil)
            Button(L("Import Reviews…")) { RootActions.importPanel(model) }
        }
    }
}
