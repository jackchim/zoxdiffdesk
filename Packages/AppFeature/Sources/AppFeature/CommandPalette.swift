import AppKit
import ReviewStore
import SwiftUI

/// One entry of the command palette (design plan §7.8, M2-14).
struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    /// The fixed shortcut, as shown in menus; empty when it has none.
    let shortcut: String
    let enabled: Bool
    let run: @MainActor () -> Void
}

/// Builds the palette's list and filters it.
@MainActor
enum CommandPalette {
    /// Every command, in menu order. Each one does what its menu item or key does.
    static func commands(_ model: RepositoryModel) -> [PaletteCommand] {
        let review = model.review
        let open = model.repository != nil
        func cmd(_ id: String, _ title: String, _ shortcut: String = "", enabled: Bool = true,
                 _ run: @escaping @MainActor () -> Void) -> PaletteCommand {
            PaletteCommand(id: id, title: title, shortcut: shortcut, enabled: enabled, run: run)
        }
        func async(_ body: @escaping @MainActor () async -> Void) -> @MainActor () -> Void { { Task { await body() } } }
        return [
            cmd("open", L("Open Repository…"), "⌘O") { RootActions.openPanel(model) },
            cmd("reload", L("Reload History"), "⌘R", enabled: open, async { await model.show(revision: model.revision) }),
            cmd("range", L("Choose Range…"), "⇧⌘R", enabled: open) {
                NotificationCenter.default.post(name: .zddFocusRevision, object: nil)
            },
            cmd("session", L("New Range Review…"), enabled: open) {
                NotificationCenter.default.post(name: .zddNewRangeReview, object: nil)
            },
            cmd("search", L("Search Commits"), "⌥⌘F", enabled: open) {
                NotificationCenter.default.post(name: .zddFocusSearch, object: nil)
            },
            cmd("find", L("Find in Diff…"), "⌘F", enabled: review != nil) { review?.showFindBar() },
            cmd("line", L("Go to Line…"), "⌘L", enabled: review != nil) { model.showPalette(query: ":") },
            cmd("unified", L("Unified View"), "⌘1") { model.layout = .unified },
            cmd("split", L("Split View"), "⌘2") { model.layout = .split },
            cmd("tree", model.showFileTree ? L("Hide File Tree") : L("Show File Tree"), "⌥⌘B") { model.showFileTree.toggle() },
            cmd("next-commit", L("Next Commit"), "J", enabled: open) { model.moveSelection(by: 1) },
            cmd("previous-commit", L("Previous Commit"), "K", enabled: open) { model.moveSelection(by: -1) },
            cmd("next-file", L("Next File"), "]", enabled: review != nil) { review?.moveFile(by: 1) },
            cmd("previous-file", L("Previous File"), "[", enabled: review != nil) { review?.moveFile(by: -1) },
            cmd("next-hunk", L("Next Hunk"), "N", enabled: review != nil) { review?.moveHunk(by: 1) },
            cmd("previous-hunk", L("Previous Hunk"), "P", enabled: review != nil) { review?.moveHunk(by: -1) },
            cmd("viewed", L("Toggle Viewed"), "V", enabled: review != nil, async { await review?.toggleViewedCurrent() }),
            cmd("fold", L("Fold or Unfold File"), "Space", enabled: review != nil, async { await review?.toggleCollapsedCurrent() }),
            cmd("approve", L("Approve"), "⌥A", enabled: review != nil, async { await review?.setStatus(.approved) }),
            cmd("changes", L("Request Changes"), "⌥R", enabled: review != nil, async { await review?.setStatus(.changesRequested) }),
            cmd("export-md", L("Export as Markdown…"), "⇧⌘E", enabled: review != nil) { RootActions.export(model, .markdown) },
            cmd("export-json", L("Export as JSON…"), enabled: review != nil) { RootActions.export(model, .json) },
            cmd("export-all", L("Export All Reviews…"), enabled: open) { RootActions.exportAll(model) },
            cmd("import", L("Import Reviews…"), enabled: open) { RootActions.importPanel(model) },
        ]
    }

    /// The commands that match `query`, best first. A query of ":" and a number goes to that line.
    static func filter(_ commands: [PaletteCommand], query: String, model: RepositoryModel) -> [PaletteCommand] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.hasPrefix(":") {
            guard let review = model.review else { return [] }
            let file = review.currentFile ?? 0
            let name = review.files.indices.contains(file) ? review.path(file) : ""
            guard let n = Int(q.dropFirst().trimmingCharacters(in: .whitespaces)), n > 0 else {
                return [PaletteCommand(id: "line-hint", title: L("Type a line number in %@", name), shortcut: "",
                                       enabled: false, run: {})]
            }
            return [PaletteCommand(id: "line-\(n)", title: L("Go to line %ld in %@", n, name), shortcut: "⌘L",
                                   enabled: true, run: { Task { await review.goTo(line: n) } })]
        }
        guard !q.isEmpty else { return commands }
        return commands.enumerated()
            .compactMap { i, c in score(q, c.title).map { (c, $0, i) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .map(\.0)
    }

    /// How well `query` matches `title` as a subsequence, ignoring case; nil when it does not.
    /// Letters that start a word, and runs of letters in a row, count for more.
    static func score(_ query: String, _ title: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace }), t = Array(title.lowercased())
        guard !q.isEmpty else { return 0 }
        var score = 0, qi = 0, previous = -2
        for (ti, ch) in t.enumerated() where qi < q.count && ch == q[qi] {
            let wordStart = ti == 0 || !t[ti - 1].isLetter
            score += 1 + (wordStart ? 8 : 0) + (ti == previous + 1 ? 4 : 0)
            previous = ti
            qi += 1
        }
        return qi == q.count ? score - t.count / 8 : nil
    }
}

extension Notification.Name {
    /// The palette's "New Range Review…".
    static let zddNewRangeReview = Notification.Name("zddNewRangeReview")
}

/// ⇧⌘P: a list of every command, filtered as you type; ↑ ↓ choose and Return runs.
struct CommandPaletteView: View {
    @Bindable var model: RepositoryModel
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var selected = 0
    @FocusState private var focused: Bool

    init(model: RepositoryModel) {
        self.model = model
        _query = State(initialValue: model.paletteQuery)
    }

    var body: some View {
        let results = CommandPalette.filter(CommandPalette.commands(model), query: query, model: model)
        VStack(spacing: 0) {
            TextField(L("Type a command, or : and a line number"), text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .padding(12)
                .focused($focused)
                .onSubmit { run(results) }
                .onKeyPress(.downArrow) { selected = min(selected + 1, max(results.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
            Divider()
            ScrollViewReader { proxy in
                List(Array(results.enumerated()), id: \.element.id) { i, c in
                    HStack {
                        Text(c.title).foregroundStyle(c.enabled ? .primary : .secondary)
                        Spacer()
                        Text(c.shortcut).font(.callout.monospaced()).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .listRowBackground(i == selected ? Color.accentColor.opacity(0.2) : Color.clear)
                    .onTapGesture { selected = i; run(results) }
                    .id(c.id)
                }
                .listStyle(.plain)
                .onChange(of: selected) { _, s in if results.indices.contains(s) { proxy.scrollTo(results[s].id) } }
            }
            .frame(height: 320)
        }
        .frame(width: 520)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selected = 0 }
        .onExitCommand { dismiss() }
    }

    private func run(_ results: [PaletteCommand]) {
        guard results.indices.contains(selected), results[selected].enabled else { return }
        let command = results[selected]
        dismiss()
        // After the sheet is gone, so that panels and focus changes land in the window.
        DispatchQueue.main.async { MainActor.assumeIsolated { command.run() } }
    }
}
