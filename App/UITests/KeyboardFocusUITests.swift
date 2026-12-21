import XCTest

/// v0.0.2: where the keyboard goes when the app starts and when something opens, and the file
/// tree's width. Found on a Mac with macOS 27; run with `ci/ui-test.sh`, like the review flow.
@MainActor
final class KeyboardFocusUITests: XCTestCase {
    /// The app on the fixture repository, with review data of this test's own.
    private func launch(_ name: String = #function, fixture variable: String = "ZDD_FIXTURE") throws -> AppDriver {
        let env = ProcessInfo.processInfo.environment
        guard let fixture = env[variable], let data = env["ZDD_DATA"] else {
            throw XCTSkip("Run through ci/ui-test.sh, which makes the fixture repository.")
        }
        continueAfterFailure = false
        useEnglishKeyboard()
        // The app makes the folder; the test runner is sandboxed and can't.
        let own = URL(fileURLWithPath: data).appendingPathComponent("focus-\(name.prefix { $0.isLetter })")
        let app = XCUIApplication()
        app.launchArguments = [
            "-ZDDOpenRepository", fixture,
            "-ZDDDataDirectory", own.path,
            "-restoreLastSession", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-ApplePersistenceIgnoreState", "YES",
            "-diffLayout", "unified",
        ]
        app.launch()
        app.activate()
        let ui = AppDriver(app: app)
        ui.expect("commitSubject", "Add a changelog", timeout: 30)
        return ui
    }

    /// J and K work at once: the window used to start with the keyboard in the range field.
    func testKeysWorkWithoutAClickAfterLaunch() throws {
        let ui = try launch()
        ui.app.typeKey("j", modifierFlags: [])
        ui.expect("commitSubject", "Change two files")
        ui.app.typeKey("k", modifierFlags: [])
        ui.expect("commitSubject", "Add a changelog")
    }

    /// ⌥⌘F puts the keyboard in the toolbar's search field; Esc clears it and goes back to the list.
    func testSearchShortcutTakesTheKeyboard() throws {
        let ui = try launch()
        ui.app.typeKey("f", modifierFlags: [.command, .option])
        // Typed to the app, not to the field: XCUITest would click a field it types into.
        ui.app.typeText("two files")
        ui.expect("searchField", "two files")
        let list = ui.element("commitList")
        XCTAssertTrue(ui.waitGone(list.staticTexts["Start the notes"].firstMatch), "the list was not searched")
        ui.app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(list.staticTexts["Start the notes"].firstMatch.waitForExistence(timeout: 10), "Esc did not clear the search")
        ui.app.typeKey("j", modifierFlags: [])
        ui.app.typeKey("j", modifierFlags: [])
        ui.expect("commitSubject", "Start the notes")
    }

    /// A click on a line number opens an editor that has the keyboard: the text used to go to the
    /// single-key shortcuts instead.
    func testANewCommentTakesTheKeyboard() throws {
        let ui = try launch()
        ui.app.typeKey("j", modifierFlags: [])
        ui.expect("commitSubject", "Change two files")
        let line = ui.app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Line 3, added: alpha line 3 zebra")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 20), "the diff did not load")
        line.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 30, dy: 0)).click()
        let editor = ui.element("commentEditor")
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "no comment editor opened")
        let text = "Why j n v here?"
        ui.app.typeText(text)
        ui.expect("commentEditor", text)
        ui.expect("commitSubject", "Change two files")
        ui.expect("viewedCount", "0/2 viewed")
        ui.app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(ui.app.staticTexts["1 comment"].firstMatch.waitForExistence(timeout: 10), "the comment was not saved")
        // The editor is gone and the keys review again.
        ui.app.typeKey("k", modifierFlags: [])
        ui.expect("commitSubject", "Add a changelog")
    }

    /// The file tree keeps the width the user gave it: it used to jump to its widest with
    /// every commit.
    func testTheFileTreeKeepsItsWidthBetweenCommits() throws {
        let ui = try launch()
        let divider = ui.element("sidePaneDivider")
        XCTAssertTrue(divider.waitForExistence(timeout: 20), "no divider beside the file tree")
        let before = divider.frame.midX
        let handle = divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        handle.click(forDuration: 0.1, thenDragTo: handle.withOffset(CGVector(dx: 60, dy: 0)))
        let dragged = divider.frame.midX
        XCTAssertEqual(dragged, before + 60, accuracy: 8, "the divider did not follow the mouse")
        for (key, subject) in [("j", "Change two files"), ("j", "Start the notes"), ("k", "Change two files")] {
            ui.app.typeKey(key, modifierFlags: [])
            ui.expect("commitSubject", subject)
            XCTAssertTrue(divider.waitForExistence(timeout: 10))
            XCTAssertEqual(divider.frame.midX, dragged, accuracy: 1, "the file tree changed width at \(subject)")
        }
    }

    /// The first window shows every column whole.
    func testTheFirstWindowCutsNothingOff() throws {
        let ui = try launch()
        let window = ui.app.windows.firstMatch.frame
        let viewed = ui.app.checkBoxes["Viewed"].firstMatch
        XCTAssertTrue(viewed.waitForExistence(timeout: 20), "no file header")
        XCTAssertLessThanOrEqual(viewed.frame.maxX, window.maxX, "the Viewed box is beyond the window's edge")
        XCTAssertGreaterThanOrEqual(window.width, 1150)
    }

    /// A list of one commit shows the whole row: it used to be cut to its first line, hiding the
    /// hash, author, date and, here, the note at the edge of a shallow clone.
    func testASingleCommitIsShownWhole() throws {
        let ui = try launch(fixture: "ZDD_SHALLOW_FIXTURE")
        let list = ui.element("commitList")
        let note = list.staticTexts["Earlier history isn't in this clone"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the shallow clone's edge is not marked")
        let row = list.cells.firstMatch
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, row.frame.maxY < note.frame.maxY { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertGreaterThanOrEqual(row.frame.maxY, note.frame.maxY, "the row ends above its last line")
        XCTAssertLessThanOrEqual(row.frame.minY, list.staticTexts["Add a changelog"].firstMatch.frame.minY)
    }
}
