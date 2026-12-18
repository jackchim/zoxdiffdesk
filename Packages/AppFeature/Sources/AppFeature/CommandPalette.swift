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

    /// Positions in `title` of the characters that `score` matched, shown in bold.
    static func matched(_ query: String, _ title: String) -> Set<Int> {
        let q = Array(query.lowercased().filter { !$0.isWhitespace }), t = Array(title.lowercased())
        guard !q.isEmpty, !query.hasPrefix(":"), t.count == title.count else { return [] }
        var out = Set<Int>(), qi = 0
        for (ti, ch) in t.enumerated() where qi < q.count && ch == q[qi] {
            out.insert(ti)
            qi += 1
        }
        return qi == q.count ? out : []
    }

    /// `title` with the matched characters in bold.
    static func emphasised(_ query: String, _ title: String) -> AttributedString {
        let marks = matched(query, title)
        var out = AttributedString()
        for (i, ch) in title.enumerated() {
            var part = AttributedString(String(ch))
            if marks.contains(i) { part.inlinePresentationIntent = .stronglyEmphasized }
            out += part
        }
        return out
    }

    /// A shortcut split into key caps: "⇧⌘R" is ⇧ ⌘ R, "Space" stays whole.
    static func keys(_ shortcut: String) -> [String] {
        let modifiers: Set<Character> = ["⌘", "⌥", "⇧", "⌃"]
        var out: [String] = [], rest = Substring(shortcut)
        while let c = rest.first, modifiers.contains(c) { out.append(String(c)); rest = rest.dropFirst() }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }
}

extension Notification.Name {
    /// The palette's "New Range Review…".
    static let zddNewRangeReview = Notification.Name("zddNewRangeReview")
}

/// ⇧⌘P: a floating panel near the top of the window (M2-17 mockup) listing every command,
/// filtered as you type; ↑ ↓ choose, Return runs and Esc or a click outside closes it.
struct CommandPaletteView: View {
    @Bindable var model: RepositoryModel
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
            HStack(spacing: 8) {
                Image(systemName: "command").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(L("Type a command, or : and a line number"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .accessibilityIdentifier("paletteField")
                    .onSubmit { run(results) }
                    .onKeyPress(.downArrow) { selected = min(selected + 1, max(results.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
            }
            .padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { i, c in
                            row(c, selected: i == selected)
                                .onTapGesture { selected = i; run(results) }
                                .id(c.id)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: selected) { _, s in if results.indices.contains(s) { proxy.scrollTo(results[s].id) } }
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: results.count < 9)
            Divider()
            Text(L("↑ ↓ to choose · ↩ to run · esc to close · type : and a number to go to a line"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selected = 0 }
        .onExitCommand { close() }
    }

    private func row(_ c: PaletteCommand, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Text(CommandPalette.emphasised(query.trimmingCharacters(in: .whitespaces), c.title))
                .foregroundStyle(selected ? Color.white : (c.enabled ? Color.primary : Color.secondary))
                .lineLimit(1)
            Spacer(minLength: 8)
            ForEach(Array(CommandPalette.keys(c.shortcut).enumerated()), id: \.offset) { _, key in
                Text(verbatim: key)
                    .font(.caption.monospaced())
                    .frame(minWidth: 14)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                    .overlay(RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(selected ? Color.white.opacity(0.6) : Color(nsColor: .separatorColor)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
    }

    private func close() { model.paletteShown = false }

    private func run(_ results: [PaletteCommand]) {
        guard results.indices.contains(selected), results[selected].enabled else { return }
        let command = results[selected]
        close()
        // After the palette is gone, so that panels and focus changes land in the window.
        DispatchQueue.main.async { MainActor.assumeIsolated { command.run() } }
    }
}
