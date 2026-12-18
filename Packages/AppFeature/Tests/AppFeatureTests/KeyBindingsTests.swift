import AppKit
@testable import AppFeature
import Foundation
import Testing
import TestSupport

/// 1.1-05 (US-14): the single-key shortcuts can be changed; a key can't belong to two commands.
@MainActor
struct KeyBindingsTests {
    private func key(_ s: String, option: Bool = false) throws -> KeyBinding {
        try #require(KeyBinding(key: s, option: option))
    }

    @Test func defaultsFollowTheDesignPlan() {
        let k = KeyBindings()
        #expect(k.command(for: "j", option: false) == .nextCommit)
        #expect(k.command(for: "a", option: true) == .approve)
        #expect(k.command(for: "a", option: false) == nil)
        #expect(k.command(for: " ", option: false) == .toggleFold)
        // Shift is allowed for punctuation (some layouts need it) but not for letters.
        #expect(k.command(for: "]", option: false, shift: true) == .nextFile)
        #expect(k.command(for: "j", option: false, shift: true) == nil)
        let used = ReviewCommand.allCases.compactMap { k.binding($0) }
        #expect(used.count == ReviewCommand.allCases.count && Set(used).count == used.count)
    }

    @Test func onlySingleOrdinaryKeys() throws {
        #expect(KeyBinding(key: "A")?.key == "a")
        for bad in ["", "ab", "\t", "\r", "\u{1B}", "é", "⌘", "\u{F700}"] {
            #expect(KeyBinding(key: bad) == nil, "\(bad.debugDescription)")
        }
        #expect(try key("j").display == "J")
        #expect(try key("a", option: true).display == "⌥A")
        #expect(try key("]").display == "]")
        #expect(try key(" ").display == L("Space"))
    }

    @Test func conflictsAreRefused() throws {
        var k = KeyBindings()
        #expect(k.set(try key("n"), for: .nextCommit) == .nextHunk)
        #expect(k.binding(.nextCommit) == (try key("j")))
        // Free a key first, then take it.
        #expect(k.set(try key("m"), for: .nextHunk) == nil)
        #expect(k.set(try key("n"), for: .nextCommit) == nil)
        #expect(k.command(for: "n", option: false) == .nextCommit)
        #expect(k.command(for: "j", option: false) == nil)
        // nextHunk can't go back to N while nextCommit has it.
        #expect(k.reset(.nextHunk) == .nextCommit)
        #expect(k.reset(.nextCommit) == nil)
        #expect(k.reset(.nextHunk) == nil)
        #expect(k == KeyBindings())
        // ⌥N and N are different keys.
        #expect(k.set(try key("n", option: true), for: .approve) == nil)
        #expect(k.command(for: "n", option: true) == .approve)
    }

    @Test func storedBindingsSurviveAndBadOnesAreIgnored() throws {
        let suite = "zdd-keys-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }

        var k = KeyBindings()
        k.set(try key("x"), for: .toggleViewed)
        k.save(d)
        #expect(KeyBindings.load(d).command(for: "x", option: false) == .toggleViewed)
        k.resetAll(); k.save(d)
        #expect(d.data(forKey: KeyBindings.defaultsKey) == nil)

        for bad in [#"{"toggleViewed":{"key":"ab"}}"#,                         // not one key
                    #"{"toggleViewed":{"key":"j"}}"#,                          // J is Next Commit's
                    #"not json"#] {
            d.set(Data(bad.utf8), forKey: KeyBindings.defaultsKey)
            #expect(KeyBindings.load(d) == KeyBindings(), "\(bad)")
        }
        // An unknown command name is skipped; the rest is kept.
        d.set(Data(#"{"later":{"key":"z"},"approve":{"key":"y","option":true}}"#.utf8), forKey: KeyBindings.defaultsKey)
        #expect(KeyBindings.load(d).command(for: "y", option: true) == .approve)
    }

    /// A changed key works at once, the old one stops, and the change outlives a relaunch.
    @Test func reboundKeyDrivesTheReview() async throws {
        _ = NSApplication.shared
        let repo = try KeyboardTests.makeRepo()
        let env = try AppEnvironment()
        let launch = try Launch(env: env)
        let review = try await launch.open(repo.url)

        #expect(launch.model.setKeyBinding(try key("h"), for: .nextHunk) == nil)
        #expect(!ReviewKeys.handle(try KeyboardTests.key("n"), model: launch.model))
        #expect(ReviewKeys.handle(try KeyboardTests.key("h"), model: launch.model))
        let row = try #require(review.scrollRequest?.row)
        guard case .hunkHeader = review.rows[row] else { throw TestFailure("H did not reach a hunk") }

        // While Settings waits for a key, the shortcuts do nothing.
        ReviewKeys.paused = true
        #expect(!ReviewKeys.handle(try KeyboardTests.key("h"), model: launch.model))
        ReviewKeys.paused = false

        // Menus and the palette show the new key.
        #expect(CommandPalette.commands(launch.model).first { $0.id == "next-hunk" }?.shortcut == "H")
        #expect(ReviewKeys.title(.nextHunk, launch.model).contains("(H)"))

        let again = try Launch(env: env)
        #expect(again.model.keyBindings.command(for: "h", option: false) == .nextHunk)
    }
}
