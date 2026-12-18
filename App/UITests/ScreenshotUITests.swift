import XCTest

/// M3-07: screenshots of the main window in each theme and layout, for the visual check
/// against `Design/hifi` (M3-16). `ci/ui-test.sh` sets ZDD_SCREENSHOTS to a folder that the
/// UI workflow uploads; each picture is also attached to the test result.
@MainActor
final class ScreenshotUITests: XCTestCase {
    func testMainWindowScreenshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let fixture = env["ZDD_FIXTURE"], let data = env["ZDD_DATA"] else {
            throw XCTSkip("Run through ci/ui-test.sh, which makes the fixture repository.")
        }
        let folder = env["ZDD_SCREENSHOTS"].map { URL(fileURLWithPath: $0) }
        if let folder { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        continueAfterFailure = false

        for theme in ["light", "dark"] {
            for layout in ["unified", "split"] {
                // Review data of its own: the keyboard flow marks this commit's files viewed,
                // and viewed files are collapsed, which would hide the diff.
                let own = URL(fileURLWithPath: data).appendingPathComponent("screenshots-\(theme)-\(layout)")
                try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
                let app = XCUIApplication()
                app.launchArguments = [
                    "-ZDDOpenRepository", fixture,
                    "-ZDDDataDirectory", own.path,
                    "-restoreLastSession", "NO",
                    "-AppleLanguages", "(en)",
                    "-AppleLocale", "en_US",
                    "-ApplePersistenceIgnoreState", "YES",
                    "-appearanceTheme", theme,
                    "-diffLayout", layout,
                ]
                app.launch()
                app.activate()
                let list = app.descendants(matching: .any).matching(identifier: "commitList").firstMatch
                XCTAssertTrue(list.waitForExistence(timeout: 30), "the commit list never appeared")
                let commit = list.staticTexts["Change two files"].firstMatch
                XCTAssertTrue(commit.waitForExistence(timeout: 30), "the fixture's commits were not listed")
                commit.click()
                let row = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label CONTAINS[c] %@", "added: alpha line 3 zebra")).firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 20), "the diff did not load")
                RunLoop.current.run(until: Date().addingTimeInterval(1))

                let shot = app.windows.firstMatch.screenshot()
                let name = "main-\(layout)-\(theme)"
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
                // The runner may not be allowed to write there; the attachment is kept either way
                // and ci/ui-test.sh also exports attachments from the result bundle.
                if let folder {
                    do { try shot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png")) } catch {
                        print("could not save \(name).png: \(error)")
                    }
                }
                app.terminate()
            }
        }
    }
}
