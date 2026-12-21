import AppKit
import ReviewStore
import SwiftUI

/// Single-key shortcuts (design plan §7.8): J/K commits, N/P hunks, ]/[ files, V viewed,
/// Space fold, ⌥A approve, ⌥R request changes by default; each can be changed in Settings
/// (1.1-05). They never fire while text is being typed.
@MainActor
enum ReviewKeys {
    /// True while Settings waits for a new key; the shortcuts are off meanwhile.
    static var paused = false

    /// Returns true when the key was used.
    static func handle(_ event: NSEvent, model: RepositoryModel) -> Bool {
        if paused { return false }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command) || mods.contains(.control) { return false }
        if event.window?.firstResponder is NSText { return false }
        if event.window?.attachedSheet != nil || NSApp?.modalWindow != nil || model.paletteShown { return false }
        guard let key = event.charactersIgnoringModifiers?.lowercased(),
              let command = model.keyBindings.command(for: key, option: mods.contains(.option),
                                                      shift: mods.contains(.shift)) else { return false }
        // Moving between commits works without a review; everything else needs one open.
        if model.review == nil, command != .nextCommit, command != .previousCommit { return false }
        model.run(command)
        return true
    }

    /// A menu title with the command's current key, such as "Next Commit (J)".
    static func title(_ command: ReviewCommand, _ model: RepositoryModel) -> String {
        guard let b = model.keyBindings.binding(command) else { return command.title }
        return "\(command.title) (\(b.display))"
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
            ForEach([ReviewCommand.nextCommit, .previousCommit, .nextFile, .previousFile, .nextHunk, .previousHunk],
                    id: \.self) { c in
                Button(ReviewKeys.title(c, model)) { model.run(c) }
            }
        }
        CommandMenu(L("Review")) {
            Button(ReviewKeys.title(.toggleViewed, model)) { model.run(.toggleViewed) }
            Button(ReviewKeys.title(.toggleFold, model)) { model.run(.toggleFold) }
            Divider()
            Button(ReviewKeys.title(.approve, model)) { model.run(.approve) }
            Button(ReviewKeys.title(.requestChanges, model)) { model.run(.requestChanges) }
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
            Divider()
            Button(L("Save Review to Git Notes…")) { RootActions.exportToNotes(model) }
                .disabled(!model.canUseNotes)
            Button(L("Import Review from Git Notes")) { RootActions.importFromNotes(model) }
                .disabled(!model.canUseNotes)
        }
    }
}
