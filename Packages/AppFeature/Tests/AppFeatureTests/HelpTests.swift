import Foundation
@testable import AppFeature
import Testing
import TestSupport

/// M3-17: the shortcuts page lists every shortcut the app has, with the menus' own titles.
@MainActor
struct HelpTests {
    @Test func shortcutsPageListsEveryPaletteShortcut() throws {
        let env = try AppEnvironment()
        let model = RepositoryModel(paths: env.paths, defaults: env.defaults)
        let entries = ShortcutGuide.sections(model).flatMap(\.entries)
        let ids = entries.map(\.id)
        #expect(Set(ids).count == ids.count, "an entry is listed twice")
        let palette = CommandPalette.commands(model).filter { !$0.shortcut.isEmpty }
        for c in palette {
            let entry = entries.first { $0.id == c.id }
            #expect(entry?.keys == c.shortcut, "\(c.id) (\(c.shortcut)) is missing from the shortcuts page")
            #expect(entry?.title == c.title)
        }
        // The single keys handled by ReviewKeys, and the ⌘ shortcuts that are not commands.
        let keys = Set(entries.map(\.keys))
        for k in ["J", "K", "]", "[", "N", "P", "V", "Space", "⌥A", "⌥R", "⇧⌘P", "⌘G", "⇧⌘G", "Esc", "⌘/"] {
            #expect(keys.contains(k), "\(k) is missing from the shortcuts page")
        }
    }

    @Test func helpPagesOpenFromTheModel() throws {
        let env = try AppEnvironment()
        let model = RepositoryModel(paths: env.paths, defaults: env.defaults)
        #expect(model.helpPage == nil)
        model.helpPage = .shortcuts
        #expect(model.helpPage?.id == "shortcuts")
    }
}

/// M3-20: the acknowledgements page has every bundled component with its licence text.
struct AcknowledgementTests {
    @Test func bundledListIsComplete() {
        let all = Acknowledgement.all
        #expect(all.count >= 10)
        #expect(all.first { $0.name == "GRDB.swift" }?.license == "MIT")
        #expect(all.contains { $0.name == "SwiftTreeSitter" && $0.license == "BSD-3-Clause" })
        #expect(all.allSatisfy { $0.text.contains("Copyright") })
    }
}
