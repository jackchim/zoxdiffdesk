import Carbon
import XCTest

/// M2-19: the whole keyboard review of one commit, driven through the real app.
///
/// The app opens the fixture repository made by `ci/ui-fixture.sh` (newest first:
/// "Add a changelog", "Change two files", "Start the notes") with its review data in a
/// folder of its own. Run it with `ci/ui-test.sh`.
@MainActor
final class KeyboardReviewFlowUITests: XCTestCase {
    func testKeyboardReviewFlow() throws {
        let env = ProcessInfo.processInfo.environment
        guard let fixture = env["ZDD_FIXTURE"], let data = env["ZDD_DATA"] else {
            throw XCTSkip("Run through ci/ui-test.sh, which makes the fixture repository.")
        }
        continueAfterFailure = false
        useEnglishKeyboard()
        let app = XCUIApplication()
        let ui = AppDriver(app: app)
        app.launchArguments = [
            "-ZDDOpenRepository", fixture,
            "-ZDDDataDirectory", data,
            "-restoreLastSession", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        app.activate()

        // The list shows the fixture's commits; a click puts the keyboard there.
        let list = ui.element("commitList")
        XCTAssertTrue(list.waitForExistence(timeout: 30), "the commit list never appeared")
        let newest = list.staticTexts["Add a changelog"].firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 30), "the fixture's commits were not listed")
        newest.click()
        ui.expect("commitSubject", "Add a changelog")

        // J and K move through the commits.
        app.typeKey("j", modifierFlags: [])
        ui.expect("commitSubject", "Change two files")
        app.typeKey("k", modifierFlags: [])
        ui.expect("commitSubject", "Add a changelog")
        app.typeKey("j", modifierFlags: [])
        ui.expect("commitSubject", "Change two files")
        ui.expect("viewedCount", "0/2 viewed")

        // V marks the current file viewed; ] goes to the next file; N to the next hunk.
        app.typeKey("v", modifierFlags: [])
        ui.expect("viewedCount", "1/2 viewed")
        app.typeKey("]", modifierFlags: [])
        app.typeKey("n", modifierFlags: [])
        app.typeKey("v", modifierFlags: [])
        ui.expect("viewedCount", "2/2 viewed")

        // ⌥A approves the commit.
        app.typeKey("a", modifierFlags: .option)
        ui.expect("reviewStatus", "Approved")

        // ⇧⌘P opens the command palette; a command runs with Return.
        app.typeKey("p", modifierFlags: [.command, .shift])
        let palette = ui.element("paletteField")
        XCTAssertTrue(palette.waitForExistence(timeout: 10), "the command palette did not open")
        // Keys go to the app, as a user's do, not to an element: that also fails when the field
        // has no keyboard, and on a Mac with several input sources XCUITest takes the system's
        // input source bubble beside a field for a dialog in its way.
        app.typeText("Split View")
        ui.expect("paletteField", "Split View")
        app.typeKey(.return, modifierFlags: [])
        ui.expect("layoutPicker", "Split")
        XCTAssertTrue(ui.waitGone(palette), "the command palette did not close after running a command")

        // ⌘F finds in the diff; Esc closes the bar and keys go back to the review.
        app.typeKey("f", modifierFlags: .command)
        let find = ui.element("findField")
        XCTAssertTrue(find.waitForExistence(timeout: 10), "the find bar did not open")
        app.typeText("zebra")
        ui.expect("findSummary", "1 of 2")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(ui.waitGone(find), "Esc did not close the find bar")
        app.typeKey("k", modifierFlags: [])
        ui.expect("commitSubject", "Add a changelog")
    }

    /// M3-06: VoiceOver reads each diff row with its line number, change type and text, and
    /// each hunk header with where it starts. The rows are drawn with Core Text, so this is the
    /// only way a screen reader learns what they say.
    func testDiffRowsAreReadable() throws {
        let env = ProcessInfo.processInfo.environment
        guard let fixture = env["ZDD_FIXTURE"], let data = env["ZDD_DATA"] else {
            throw XCTSkip("Run through ci/ui-test.sh, which makes the fixture repository.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let ui = AppDriver(app: app)
        app.launchArguments = [
            "-ZDDOpenRepository", fixture,
            "-ZDDDataDirectory", data,
            "-restoreLastSession", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES",
        ]
        app.launch()
        app.activate()

        let list = ui.element("commitList")
        XCTAssertTrue(list.waitForExistence(timeout: 30), "the commit list never appeared")
        let commit = list.staticTexts["Change two files"].firstMatch
        XCTAssertTrue(commit.waitForExistence(timeout: 30), "the fixture's commits were not listed")
        commit.click()
        ui.expect("commitSubject", "Change two files")

        // Unified rows read "Line 3, added: …"; split rows read "Old line 3, deleted: …; New
        // line 3, added: …". Either layout may be the saved one, so look for the shared part.
        let added = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "line 3, added: alpha line 3 zebra")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 20), "no diff row was read as \"line 3, added: alpha line 3 zebra\"")
        let hunk = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Changes at old line 1, new line 1")).firstMatch
        XCTAssertTrue(hunk.waitForExistence(timeout: 10), "the first hunk header was not read with its start lines")
    }

}

extension XCTestCase {
    /// Types with an English layout until the test ends, then goes back to the user's input
    /// source: with a Chinese one selected, "jn" typed into a field comes out as "机呢".
    @MainActor
    func useEnglishKeyboard() {
        let users = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        TISSelectInputSource(TISCopyCurrentASCIICapableKeyboardInputSource().takeRetainedValue())
        addTeardownBlock { @MainActor in _ = TISSelectInputSource(users) }
    }
}

/// Finds elements by accessibility identifier and waits for what they show.
@MainActor
struct AppDriver {
    let app: XCUIApplication

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// The text an element shows: its value, or its label when it has no value.
    static func text(of e: XCUIElement) -> String {
        if let v = e.value as? String, !v.isEmpty { return v }
        return e.label
    }

    /// Waits for the element named `id` to show `text`, and fails with what it showed instead.
    func expect(_ id: String, _ text: String, timeout: TimeInterval = 10,
                file: StaticString = #filePath, line: UInt = #line) {
        let e = element(id)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if e.exists, Self.text(of: e) == text { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let shown = e.exists ? "\"\(Self.text(of: e))\"" : "nothing (no element)"
        XCTFail("\(id) should show \"\(text)\" but shows \(shown)", file: file, line: line)
    }

    func waitGone(_ e: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !e.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return false
    }
}
