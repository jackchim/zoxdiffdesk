import AppKit
@testable import AppFeature
import DiffCore
import Foundation
import Testing
import TestSupport

/// M2-14: the fixed keys (US-14), the command palette and ⌘L.
@MainActor
struct KeyboardTests {
    static func key(_ chars: String, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                      windowNumber: 0, context: nil, characters: chars,
                                      charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0))
    }

    /// Three files, two hunks in the first, and an older commit to move to.
    static func makeRepo() throws -> TestRepo {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...60); try repo.write("b.txt", lines: 1...5); try repo.write("c.txt", lines: 1...5)
        try repo.commit("Older")
        try repo.write("a.txt", (1...60).map { $0 == 5 || $0 == 50 ? "changed \($0)\n" : "line \($0)\n" }.joined())
        try repo.write("b.txt", lines: 1...6); try repo.write("c.txt", lines: 1...7)
        try repo.commit("Three files")
        return repo
    }

    /// US-14: N, V, J with no mouse: next hunk, current file viewed, next commit.
    @Test func testNVJ() async throws {
        _ = NSApplication.shared
        let repo = try Self.makeRepo()
        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(repo.url)
        #expect(review.commit.subject == "Three files" && review.files.count == 3)

        #expect(ReviewKeys.handle(try Self.key("n"), model: launch.model))
        let row = try #require(review.scrollRequest?.row)
        guard case .hunkHeader(let f, let h) = review.rows[row] else { throw TestFailure("N did not reach a hunk") }
        #expect(f == 0 && h == 0)                                    // the first hunk, below the file header
        review.didScroll(topRow: row)

        #expect(ReviewKeys.handle(try Self.key("v"), model: launch.model))
        for _ in 0..<200 where !review.isViewed(0) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(review.isViewed(0))

        #expect(ReviewKeys.handle(try Self.key("j"), model: launch.model))
        #expect(launch.model.review?.commit.subject == "Older")

        // Keys with ⌘ belong to menus, not to these shortcuts.
        #expect(!ReviewKeys.handle(try Self.key("j", modifiers: .command), model: launch.model))
    }

    @Test func testPaletteFindsCommandsByLooseSpelling() async throws {
        let repo = try Self.makeRepo()
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let all = CommandPalette.commands(launch.model)
        #expect(Set(all.map(\.id)).count == all.count)
        func ids(_ q: String) -> [String] { CommandPalette.filter(all, query: q, model: launch.model).map(\.id) }
        #expect(ids("").count == all.count)
        #expect(ids("nh").first == "next-hunk")
        #expect(ids("split").first == "split")
        #expect(ids("exp md").first == "export-md")
        #expect(ids("qqqq").isEmpty)
        #expect(CommandPalette.score("fid", "Find in Diff…") != nil)
    }

    /// M2-17: matched letters in bold and shortcuts as key caps.
    @Test func testPaletteRowParts() {
        #expect(CommandPalette.matched("nh", "Next Hunk") == [0, 5])
        #expect(CommandPalette.matched("qq", "Next Hunk").isEmpty)
        #expect(CommandPalette.matched(":5", "Go to line 5").isEmpty)
        let runs = CommandPalette.emphasised("nh", "Next Hunk").runs
            .filter { $0.inlinePresentationIntent == .stronglyEmphasized }.count
        #expect(runs == 2)
        #expect(CommandPalette.keys("⇧⌘R") == ["⇧", "⌘", "R"])
        #expect(CommandPalette.keys("⌥⌘F") == ["⌥", "⌘", "F"])
        #expect(CommandPalette.keys("Space") == ["Space"])
        #expect(CommandPalette.keys("") == [])
    }

    /// M2-17: search words are bold in commit subjects, however they are cased.
    @Test func testSearchMatchesAreBold() {
        let a = CommitRow.emphasised("Fix the ChannelPipeline race in pipeline tests", words: ["pipeline"])
        #expect(String(a.characters) == "Fix the ChannelPipeline race in pipeline tests")
        let bold = a.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(a[$0.range].characters) }
        #expect(bold == ["Pipeline", "pipeline"])
        let overlap = CommitRow.emphasised("abcd", words: ["abc", "bcd"])
        #expect(String(overlap.characters) == "abcd")
        #expect(String(CommitRow.emphasised("no match", words: ["zz"]).characters) == "no match")
    }

    /// Esc and a click outside close the palette; keys typed while it shows are its own.
    @Test func testKeysPassToTheOpenPalette() async throws {
        let launch = try Launch(env: try AppEnvironment())
        launch.model.showPalette(query: "")
        #expect(launch.model.paletteShown)
        #expect(!ReviewKeys.handle(try Self.key("j"), model: launch.model))
        launch.model.paletteShown = false
    }

    @Test func testGoToLine() async throws {
        let repo = try Self.makeRepo()
        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(repo.url)
        await review.handle(.toggleCollapsed(file: 0))                     // folded: ⌘L unfolds it
        let go = CommandPalette.filter([], query: ":50", model: launch.model)
        #expect(go.map(\.id) == ["line-50"])
        #expect(await review.goTo(line: 50))
        let row = try #require(review.scrollRequest?.row)
        guard case .unified(let ref) = review.rows[row] else { throw TestFailure("not a line") }
        #expect(review.files[0].hunks[ref.hunk].lines[ref.line].newNumber == 50)
        #expect(await review.goTo(line: 20))                               // not shown: the next shown line
        #expect(!(await review.goTo(line: 999)))
        #expect(CommandPalette.filter([], query: ":x", model: launch.model).first?.enabled == false)
    }
}
