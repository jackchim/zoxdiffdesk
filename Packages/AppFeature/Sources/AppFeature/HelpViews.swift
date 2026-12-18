import SwiftUI

/// The in-app help pages (M3-17, design plan §7 "帮助 → 快捷键"), opened from the Help menu and
/// from the empty window.
public enum HelpPage: String, Identifiable, Sendable {
    case gettingStarted
    case shortcuts
    case acknowledgements

    public var id: String { rawValue }
}

/// One line of the shortcuts page.
struct ShortcutEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let keys: String
}

/// A group of shortcuts with a heading.
struct ShortcutSection: Identifiable {
    let id: String
    let title: String
    let entries: [ShortcutEntry]
}

/// Builds the shortcuts page from the command palette's list, so the page shows the same
/// titles and keys as the menus and cannot fall behind them. Shortcuts that are not palette
/// commands (the palette itself, Find Next, closing the find bar) are listed here.
@MainActor
enum ShortcutGuide {
    /// Palette command ids in page order, by section.
    static let layout: [(section: String, ids: [String])] = [
        ("move", ["next-commit", "previous-commit", "next-file", "previous-file", "next-hunk", "previous-hunk", "line"]),
        ("review", ["viewed", "fold", "approve", "changes", "export-md"]),
        ("find", ["find", "search"]),
        ("history", ["open", "reload", "range"]),
        ("view", ["unified", "split", "tree"]),
    ]

    static func sections(_ model: RepositoryModel) -> [ShortcutSection] {
        var byID: [String: PaletteCommand] = [:]
        for c in CommandPalette.commands(model) where !c.shortcut.isEmpty { byID[c.id] = c }
        func entries(_ ids: [String]) -> [ShortcutEntry] {
            ids.compactMap { id in byID[id].map { ShortcutEntry(id: id, title: $0.title, keys: $0.shortcut) } }
        }
        func title(_ section: String) -> String {
            switch section {
            case "move": L("Moving Around")
            case "review": L("Reviewing")
            case "find": L("Finding")
            case "history": L("Repository and History")
            default: L("View")
            }
        }
        return layout.map { s in
            var list = entries(s.ids)
            switch s.section {
            case "move":
                list.append(ShortcutEntry(id: "gutter", title: L("Comment on a line: click its line number"), keys: ""))
            case "find":
                list += [
                    ShortcutEntry(id: "find-next", title: L("Find Next"), keys: "⌘G"),
                    ShortcutEntry(id: "find-previous", title: L("Find Previous"), keys: "⇧⌘G"),
                    ShortcutEntry(id: "find-close", title: L("Close the find bar"), keys: "Esc"),
                ]
            case "view":
                list += [
                    ShortcutEntry(id: "palette", title: L("Command Palette…"), keys: "⇧⌘P"),
                    ShortcutEntry(id: "shortcuts", title: L("Keyboard Shortcuts"), keys: "⌘/"),
                    ShortcutEntry(id: "settings", title: L("Settings…"), keys: "⌘,"),
                ]
            default: break
            }
            return ShortcutSection(id: s.section, title: title(s.section), entries: list)
        }
    }
}

/// The page a Help menu item or the empty window opens.
struct HelpSheet: View {
    let page: HelpPage
    let model: RepositoryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch page {
            case .shortcuts: ShortcutsPage(sections: ShortcutGuide.sections(model))
            case .gettingStarted: GettingStartedPage()
            case .acknowledgements: AcknowledgementsPage(items: Acknowledgement.all)
            }
            HStack {
                Text(footer)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 560, height: 560)
        .accessibilityIdentifier(page.rawValue + "Page")
    }

    private var footer: String {
        switch page {
        case .shortcuts: L("Single-letter keys work while the diff or the commit list has the focus, not while you type.")
        case .gettingStarted: L("Press ⌘/ at any time to see every shortcut.")
        case .acknowledgements: L("ZoxDiffDesk is built with these open-source components. Thank you to their authors.")
        }
    }
}

private struct ShortcutsPage: View {
    let sections: [ShortcutSection]

    var body: some View {
        Text(L("Keyboard Shortcuts")).font(.title2.bold())
        List {
            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.entries) { e in
                        HStack {
                            Text(e.title)
                            Spacer()
                            HStack(spacing: 3) {
                                ForEach(Array(CommandPalette.keys(e.keys).enumerated()), id: \.offset) { _, key in
                                    Text(key)
                                        .font(.system(.callout, design: .rounded))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(e.keys)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

private struct GettingStartedPage: View {
    private var steps: [(icon: String, title: String, text: String)] {
        [
            ("folder", L("Open a repository"),
             L("Press ⌘O, or drop a folder from Finder onto the window. Recent repositories stay in the sidebar.")),
            ("list.bullet", L("Pick what to review"),
             L("Choose a commit in the list, a branch or tag in the sidebar, or type a range such as main..feature (⇧⌘R). Uncommitted Changes in the sidebar shows what you have not committed yet.")),
            ("doc.text.magnifyingglass", L("Read the changes"),
             L("Use J and K for commits, ] and [ for files, N and P for hunks. ⌘1 and ⌘2 switch between unified and split view; ⌘F finds text in the diff.")),
            ("text.bubble", L("Leave comments"),
             L("Click a line number to comment on that line, then Shift-click another number to cover a range. Comments are kept on this Mac.")),
            ("checkmark.circle", L("Finish the review"),
             L("Press V as you finish each file, then ⌥A to approve or ⌥R to request changes.")),
            ("square.and.arrow.up", L("Share it"),
             L("Export the review as Markdown (⇧⌘E) or JSON to paste into a pull request, an issue or a chat.")),
        ]
    }

    var body: some View {
        Text(L("Getting Started")).font(.title2.bold())
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: step.icon)
                            .font(.title2).foregroundStyle(Color.accentColor)
                            .frame(width: 28)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(i + 1). \(step.title)").font(.headline)
                            Text(step.text).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One third-party component shipped in the app, with the licence text it ships with (M3-20).
/// `ci/sbom.py` writes Resources/Acknowledgements.json and fails CI when it misses a component.
struct Acknowledgement: Decodable, Identifiable, Equatable {
    let name: String
    let url: String
    let license: String
    let text: String

    var id: String { name }

    /// Every acknowledged component, from the bundled list; empty if the list can't be read.
    static var all: [Acknowledgement] {
        guard let url = stringsBundle().url(forResource: "Acknowledgements", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Acknowledgement].self, from: data) else { return [] }
        return list
    }
}

private struct AcknowledgementsPage: View {
    let items: [Acknowledgement]

    var body: some View {
        Text(L("Acknowledgements")).font(.title2.bold())
        List(items) { item in
            DisclosureGroup {
                Text(item.text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                HStack {
                    Text(item.name).font(.headline)
                    Text(item.license).foregroundStyle(.secondary)
                    Spacer()
                    if let link = URL(string: item.url) {
                        Link(L("Website"), destination: link).font(.callout)
                    }
                }
            }
        }
    }
}
