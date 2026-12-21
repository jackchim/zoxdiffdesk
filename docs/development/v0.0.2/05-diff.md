# v0.0.2 代码差异

对比基线：`923522b`（`claude/project-thread-jg5m89`）。本目录下的版本文档自身不列入。

## 变更摘要与行为变化

| 位置 | 原来 | 现在 |
| --- | --- | --- |
| 启动、打开仓库 | 焦点在范围输入框 | 焦点在提交列表 |
| ⌥⌘F | 搜索框没有焦点，打字无效 | 搜索框获得焦点；Esc 清空并回到列表 |
| 新建、编辑评论 | 编辑框没有焦点，打字触发 J / V / N | 编辑框获得焦点，只抢一次 |
| 窗口缩窄 | 列宽停在上一次的值，右侧被裁 | 列宽等于可视宽度 |
| 含长行的统一视图 | 文件头控件在窗口外 | 文件头等 SwiftUI 行始终在可视区内 |
| 切换提交 | 文件树跳到最宽 480 | 保持用户宽度，默认 260 |
| 首个窗口 | 1000 × 652，diff 被裁 | 1440 × 900，最小宽度 1150 |
| 1–2 个提交的列表 | 行高 24，只显示标题 | 44；浅克隆边界行 60 |
| `ci/ui-test.sh` | 改动用户的布局偏好 | 先备份，结束时恢复 |

<!-- generated below -->

| 文件 | 类型 | 新增 | 删除 |
| --- | --- | --- | --- |
| `.gitignore` | Update | +1 | −0 |
| `AGENTS.md` | Update | +2 | −1 |
| `App/Sources/ZoxDiffDeskApp.swift` | Update | +2 | −1 |
| `App/UITests/KeyboardFocusUITests.swift` | Create | +125 | −0 |
| `App/UITests/KeyboardReviewFlowUITests.swift` | Update | +22 | −5 |
| `CHANGELOG.md` | Create | +23 | −0 |
| `Packages/AppFeature/Sources/AppFeature/CommitReview.swift` | Update | +16 | −1 |
| `Packages/AppFeature/Sources/AppFeature/DetailView.swift` | Update | +4 | −7 |
| `Packages/AppFeature/Sources/AppFeature/DiagnosticsSupport.swift` | Update | +1 | −0 |
| `Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift` | Create | +165 | −0 |
| `Packages/AppFeature/Sources/AppFeature/RepositoryOpening.swift` | Update | +4 | −0 |
| `Packages/AppFeature/Sources/AppFeature/Resources/en.lproj/Localizable.strings` | Update | +3 | −0 |
| `Packages/AppFeature/Sources/AppFeature/Resources/zh-Hans.lproj/Localizable.strings` | Update | +3 | −0 |
| `Packages/AppFeature/Sources/AppFeature/RootView.swift` | Update | +23 | −4 |
| `Packages/AppFeature/Sources/AppFeature/SidePane.swift` | Create | +108 | −0 |
| `Packages/AppFeature/Sources/AppFeature/Strings/Localizable.xcstrings` | Update | +51 | −0 |
| `Packages/AppFeature/Sources/AppFeature/ThreadView.swift` | Update | +11 | −3 |
| `Packages/AppFeature/Sources/AppFeature/WorkingTreeView.swift` | Update | +2 | −4 |
| `Packages/AppFeature/Tests/AppFeatureTests/KeyboardAndPaneTests.swift` | Create | +141 | −0 |
| `Packages/DiffUI/Sources/DiffUI/DiffBars.swift` | Update | +1 | −1 |
| `Packages/DiffUI/Sources/DiffUI/DiffTextView.swift` | Update | +23 | −3 |
| `Packages/DiffUI/Sources/DiffUI/Resources/en.lproj/Localizable.strings` | Update | +1 | −0 |
| `Packages/DiffUI/Sources/DiffUI/Resources/zh-Hans.lproj/Localizable.strings` | Update | +1 | −0 |
| `Packages/DiffUI/Sources/DiffUI/Strings/Localizable.xcstrings` | Update | +17 | −0 |
| `Packages/DiffUI/Sources/DiffUI/ViewportRowView.swift` | Create | +59 | −0 |
| `Packages/DiffUI/Tests/DiffUITests/DiffTableLayoutTests.swift` | Create | +125 | −0 |
| `VERSION.txt` | Create | +1 | −0 |
| `ci/ui-test.sh` | Update | +16 | −0 |
| `docs/regression-checklist.md` | Update | +1 | −0 |
| `project.yml` | Update | +2 | −2 |

## 逐行差异

每行左侧是行号：删除行用旧文件行号，其余用新文件行号；空行分隔不相邻的片段。

### .gitignore

~~~~text
Update(.gitignore)
  ⎿  Added 1 lines
       1          .build/
       2          build/
       3          *.xcodeproj/
       4 +        App/Resources/Info.plist
       5          xcuserdata/
       6          DerivedData/
       7          .swiftpm/
~~~~

### AGENTS.md

~~~~text
Update(AGENTS.md)
  ⎿  Added 2 lines, removed 1 lines
      20          - `ci/ui-test.sh` — the XCUITest keyboard review flow (M2-19) against the repository
      21            `ci/ui-fixture.sh` makes; `.github/workflows/ui.yml` runs it on each push and nightly. Keep
      22            the `accessibilityIdentifier`s it uses (commitList, commitSubject, reviewStatus, viewedCount,
      23 -          paletteField, findField, findSummary, layoutPicker) when changing those views.
      23 +          paletteField, findField, findSummary, layoutPicker, searchField, commentEditor,
      24 +          sidePaneDivider) when changing those views.
      25          - `Tools/make-test-repos.sh <dir>` — builds every integration-test repository (M1-21), including
      26            the malicious one (M1-26); `GitKitTests/MadeReposTests.swift` checks them against git (M1-22).
      27          - `ci/bench-compare.sh` — zdd-bench byte-for-byte comparison on 2000 real commits.
~~~~

### App/Sources/ZoxDiffDeskApp.swift

~~~~text
Update(App/Sources/ZoxDiffDeskApp.swift)
  ⎿  Added 2 lines, removed 1 lines
      10              var body: some Scene {
      11                  Window("ZoxDiffDesk", id: "main") {
      12                      RootView(model: model)
      13 -                        .frame(minWidth: 1000, minHeight: 600)
      13 +                        .frame(minWidth: WindowLayout.minimum.width, minHeight: WindowLayout.minimum.height)
      14                  }
      15 +                .defaultSize(WindowLayout.initial)
      16                  .commands { AppCommands(model: model) }
      17                  Settings {
      18                      SettingsView(model: model)
~~~~

### App/UITests/KeyboardFocusUITests.swift

~~~~text
Create(App/UITests/KeyboardFocusUITests.swift)
  ⎿  Added 125 lines
       1 +        import XCTest
       2 +
       3 +        /// v0.0.2: where the keyboard goes when the app starts and when something opens, and the file
       4 +        /// tree's width. Found on a Mac with macOS 27; run with `ci/ui-test.sh`, like the review flow.
       5 +        @MainActor
       6 +        final class KeyboardFocusUITests: XCTestCase {
       7 +            /// The app on the fixture repository, with review data of this test's own.
       8 +            private func launch(_ name: String = #function, fixture variable: String = "ZDD_FIXTURE") throws -> AppDriver {
       9 +                let env = ProcessInfo.processInfo.environment
      10 +                guard let fixture = env[variable], let data = env["ZDD_DATA"] else {
      11 +                    throw XCTSkip("Run through ci/ui-test.sh, which makes the fixture repository.")
      12 +                }
      13 +                continueAfterFailure = false
      14 +                useEnglishKeyboard()
      15 +                // The app makes the folder; the test runner is sandboxed and can't.
      16 +                let own = URL(fileURLWithPath: data).appendingPathComponent("focus-\(name.prefix { $0.isLetter })")
      17 +                let app = XCUIApplication()
      18 +                app.launchArguments = [
      19 +                    "-ZDDOpenRepository", fixture,
      20 +                    "-ZDDDataDirectory", own.path,
      21 +                    "-restoreLastSession", "NO",
      22 +                    "-AppleLanguages", "(en)",
      23 +                    "-AppleLocale", "en_US",
      24 +                    "-ApplePersistenceIgnoreState", "YES",
      25 +                    "-diffLayout", "unified",
      26 +                ]
      27 +                app.launch()
      28 +                app.activate()
      29 +                let ui = AppDriver(app: app)
      30 +                ui.expect("commitSubject", "Add a changelog", timeout: 30)
      31 +                return ui
      32 +            }
      33 +
      34 +            /// J and K work at once: the window used to start with the keyboard in the range field.
      35 +            func testKeysWorkWithoutAClickAfterLaunch() throws {
      36 +                let ui = try launch()
      37 +                ui.app.typeKey("j", modifierFlags: [])
      38 +                ui.expect("commitSubject", "Change two files")
      39 +                ui.app.typeKey("k", modifierFlags: [])
      40 +                ui.expect("commitSubject", "Add a changelog")
      41 +            }
      42 +
      43 +            /// ⌥⌘F puts the keyboard in the toolbar's search field; Esc clears it and goes back to the list.
      44 +            func testSearchShortcutTakesTheKeyboard() throws {
      45 +                let ui = try launch()
      46 +                ui.app.typeKey("f", modifierFlags: [.command, .option])
      47 +                // Typed to the app, not to the field: XCUITest would click a field it types into.
      48 +                ui.app.typeText("two files")
      49 +                ui.expect("searchField", "two files")
      50 +                let list = ui.element("commitList")
      51 +                XCTAssertTrue(ui.waitGone(list.staticTexts["Start the notes"].firstMatch), "the list was not searched")
      52 +                ui.app.typeKey(.escape, modifierFlags: [])
      53 +                XCTAssertTrue(list.staticTexts["Start the notes"].firstMatch.waitForExistence(timeout: 10), "Esc did not clear the search")
      54 +                ui.app.typeKey("j", modifierFlags: [])
      55 +                ui.app.typeKey("j", modifierFlags: [])
      56 +                ui.expect("commitSubject", "Start the notes")
      57 +            }
      58 +
      59 +            /// A click on a line number opens an editor that has the keyboard: the text used to go to the
      60 +            /// single-key shortcuts instead.
      61 +            func testANewCommentTakesTheKeyboard() throws {
      62 +                let ui = try launch()
      63 +                ui.app.typeKey("j", modifierFlags: [])
      64 +                ui.expect("commitSubject", "Change two files")
      65 +                let line = ui.app.descendants(matching: .any)
      66 +                    .matching(NSPredicate(format: "label BEGINSWITH %@", "Line 3, added: alpha line 3 zebra")).firstMatch
      67 +                XCTAssertTrue(line.waitForExistence(timeout: 20), "the diff did not load")
      68 +                line.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 30, dy: 0)).click()
      69 +                let editor = ui.element("commentEditor")
      70 +                XCTAssertTrue(editor.waitForExistence(timeout: 10), "no comment editor opened")
      71 +                let text = "Why j n v here?"
      72 +                ui.app.typeText(text)
      73 +                ui.expect("commentEditor", text)
      74 +                ui.expect("commitSubject", "Change two files")
      75 +                ui.expect("viewedCount", "0/2 viewed")
      76 +                ui.app.typeKey(.return, modifierFlags: .command)
      77 +                XCTAssertTrue(ui.app.staticTexts["1 comment"].firstMatch.waitForExistence(timeout: 10), "the comment was not saved")
      78 +                // The editor is gone and the keys review again.
      79 +                ui.app.typeKey("k", modifierFlags: [])
      80 +                ui.expect("commitSubject", "Add a changelog")
      81 +            }
      82 +
      83 +            /// The file tree keeps the width the user gave it: it used to jump to its widest with
      84 +            /// every commit.
      85 +            func testTheFileTreeKeepsItsWidthBetweenCommits() throws {
      86 +                let ui = try launch()
      87 +                let divider = ui.element("sidePaneDivider")
      88 +                XCTAssertTrue(divider.waitForExistence(timeout: 20), "no divider beside the file tree")
      89 +                let before = divider.frame.midX
      90 +                let handle = divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      91 +                handle.click(forDuration: 0.1, thenDragTo: handle.withOffset(CGVector(dx: 60, dy: 0)))
      92 +                let dragged = divider.frame.midX
      93 +                XCTAssertEqual(dragged, before + 60, accuracy: 8, "the divider did not follow the mouse")
      94 +                for (key, subject) in [("j", "Change two files"), ("j", "Start the notes"), ("k", "Change two files")] {
      95 +                    ui.app.typeKey(key, modifierFlags: [])
      96 +                    ui.expect("commitSubject", subject)
      97 +                    XCTAssertTrue(divider.waitForExistence(timeout: 10))
      98 +                    XCTAssertEqual(divider.frame.midX, dragged, accuracy: 1, "the file tree changed width at \(subject)")
      99 +                }
     100 +            }
     101 +
     102 +            /// The first window shows every column whole.
     103 +            func testTheFirstWindowCutsNothingOff() throws {
     104 +                let ui = try launch()
     105 +                let window = ui.app.windows.firstMatch.frame
     106 +                let viewed = ui.app.checkBoxes["Viewed"].firstMatch
     107 +                XCTAssertTrue(viewed.waitForExistence(timeout: 20), "no file header")
     108 +                XCTAssertLessThanOrEqual(viewed.frame.maxX, window.maxX, "the Viewed box is beyond the window's edge")
     109 +                XCTAssertGreaterThanOrEqual(window.width, 1150)
     110 +            }
     111 +
     112 +            /// A list of one commit shows the whole row: it used to be cut to its first line, hiding the
     113 +            /// hash, author, date and, here, the note at the edge of a shallow clone.
     114 +            func testASingleCommitIsShownWhole() throws {
     115 +                let ui = try launch(fixture: "ZDD_SHALLOW_FIXTURE")
     116 +                let list = ui.element("commitList")
     117 +                let note = list.staticTexts["Earlier history isn't in this clone"].firstMatch
     118 +                XCTAssertTrue(note.waitForExistence(timeout: 10), "the shallow clone's edge is not marked")
     119 +                let row = list.cells.firstMatch
     120 +                let deadline = Date().addingTimeInterval(5)
     121 +                while Date() < deadline, row.frame.maxY < note.frame.maxY { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
     122 +                XCTAssertGreaterThanOrEqual(row.frame.maxY, note.frame.maxY, "the row ends above its last line")
     123 +                XCTAssertLessThanOrEqual(row.frame.minY, list.staticTexts["Add a changelog"].firstMatch.frame.minY)
     124 +            }
     125 +        }
~~~~

### App/UITests/KeyboardReviewFlowUITests.swift

~~~~text
Update(App/UITests/KeyboardReviewFlowUITests.swift)
  ⎿  Added 22 lines, removed 5 lines
       1 +        import Carbon
       2          import XCTest
       3
       4          /// M2-19: the whole keyboard review of one commit, driven through the real app.

      14                      throw XCTSkip("Run through ci/ui-test.sh, which makes the fixture repository.")
      15                  }
      16                  continueAfterFailure = false
      17 +                useEnglishKeyboard()
      18                  let app = XCUIApplication()
      19                  let ui = AppDriver(app: app)
      20                  app.launchArguments = [

      61                  app.typeKey("p", modifierFlags: [.command, .shift])
      62                  let palette = ui.element("paletteField")
      63                  XCTAssertTrue(palette.waitForExistence(timeout: 10), "the command palette did not open")
      62 -                palette.typeText("Split View")
      63 -                palette.typeKey(.return, modifierFlags: [])
      64 +                // Keys go to the app, as a user's do, not to an element: that also fails when the field
      65 +                // has no keyboard, and on a Mac with several input sources XCUITest takes the system's
      66 +                // input source bubble beside a field for a dialog in its way.
      67 +                app.typeText("Split View")
      68 +                ui.expect("paletteField", "Split View")
      69 +                app.typeKey(.return, modifierFlags: [])
      70                  ui.expect("layoutPicker", "Split")
      71                  XCTAssertTrue(ui.waitGone(palette), "the command palette did not close after running a command")
      72

      74                  app.typeKey("f", modifierFlags: .command)
      75                  let find = ui.element("findField")
      76                  XCTAssertTrue(find.waitForExistence(timeout: 10), "the find bar did not open")
      71 -                find.typeText("zebra")
      77 +                app.typeText("zebra")
      78                  ui.expect("findSummary", "1 of 2")
      73 -                find.typeKey(.escape, modifierFlags: [])
      79 +                app.typeKey(.escape, modifierFlags: [])
      80                  XCTAssertTrue(ui.waitGone(find), "Esc did not close the find bar")
      81                  app.typeKey("k", modifierFlags: [])
      82                  ui.expect("commitSubject", "Add a changelog")

     123
     124          }
     125
     126 +        extension XCTestCase {
     127 +            /// Types with an English layout until the test ends, then goes back to the user's input
     128 +            /// source: with a Chinese one selected, "jn" typed into a field comes out as "机呢".
     129 +            @MainActor
     130 +            func useEnglishKeyboard() {
     131 +                let users = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
     132 +                TISSelectInputSource(TISCopyCurrentASCIICapableKeyboardInputSource().takeRetainedValue())
     133 +                addTeardownBlock { @MainActor in _ = TISSelectInputSource(users) }
     134 +            }
     135 +        }
     136 +
     137          /// Finds elements by accessibility identifier and waits for what they show.
     138          @MainActor
     122 -        private struct AppDriver {
     139 +        struct AppDriver {
     140              let app: XCUIApplication
     141
     142              func element(_ id: String) -> XCUIElement {
~~~~

### CHANGELOG.md

~~~~text
Create(CHANGELOG.md)
  ⎿  Added 23 lines
       1 +        # Changelog
       2 +
       3 +        ## [v0.0.2] - 2026-12-20
       4 +        ### Added
       5 +        - The file tree and the list of uncommitted files keep the width you give them, also after a restart.
       6 +        - UI tests for the keyboard focus, the file tree's width, the first window and one-commit lists.
       7 +
       8 +        ### Changed
       9 +        - The smallest window is 1150 points wide, so that no column is cut off; the first one opens at 1440 × 900.
      10 +        - Esc in the commit search goes back to the commit list.
      11 +
      12 +        ### Fixed
      13 +        - ⌥⌘F and Go > Search Commits give the keyboard to the search field on macOS 27.
      14 +        - J and K work right after launch, without a click in the commit list.
      15 +        - A new or edited comment's editor has the keyboard; typing no longer triggers the single-key shortcuts.
      16 +        - The diff follows the window when it gets narrower, and split view fits after a unified diff with a long line.
      17 +        - File headers, "hidden lines" bars and comments stay in view beside long lines.
      18 +        - Repositories with one or two commits show whole commit rows.
      19 +        - "1 comment", "1 file" and "1 hidden line" are singular.
      20 +        - `ci/ui-test.sh` no longer changes your own copy's preferences, and builds leave no untracked `Info.plist`.
      21 +
      22 +        ## [v0.0.1]
      23 +        - Milestones M0 to M2 and part of M3; see `docs/M0-gate.md`, `docs/M2-gate.md` and `docs/M3-decisions.md`.
~~~~

### Packages/AppFeature/Sources/AppFeature/CommitReview.swift

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/CommitReview.swift)
  ⎿  Added 16 lines, removed 1 lines
      88              public private(set) var threads: [ThreadRecord] = []
      89              public private(set) var comments: [ThreadID: [CommentRecord]] = [:]
      90              public var drafts: [ThreadID: Draft] = [:]
      91 +            /// A comment editor the user can open.
      92 +            enum CommentEditorID: Hashable { case draft(ThreadID), edit(Int64) }
      93 +            /// The editor just opened, until it has the keyboard. Cleared then, so that redrawing its
      94 +            /// row never takes the keyboard from somewhere else.
      95 +            private(set) var keyboardRequest: CommentEditorID?
      96              /// Reply text being typed under each thread (kept here so redrawn rows keep it).
      97              public var replies: [ThreadID: String] = [:]
      98              /// Comments being edited, with their new text.

     759
     760              func startDraft(file f: Int, side: DiffSide, lines: ClosedRange<Int>) {
     761                  // One draft per line: a second click on the same line keeps the first.
     757 -                if drafts.values.contains(where: { $0.file == f && $0.side == side && $0.lines == lines }) { return }
     762 +                if let open = drafts.first(where: { $0.value.file == f && $0.value.side == side && $0.value.lines == lines }) {
     763 +                    keyboardRequest = .draft(open.key)
     764 +                    return
     765 +                }
     766                  let id = nextDraft
     767                  nextDraft -= 1
     768                  drafts[id] = Draft(file: f, side: side, lines: lines)
     769 +                keyboardRequest = .draft(id)
     770                  rebuild()
     771              }
     772
     773 +            /// The editor has the keyboard now.
     774 +            func keyboardTaken(by editor: CommentEditorID) {
     775 +                if keyboardRequest == editor { keyboardRequest = nil }
     776 +            }
     777 +
     778              public func cancelDraft(_ id: ThreadID) {
     779                  drafts[id] = nil
     780                  rebuild()

     914              public func setEditing(_ comment: CommentRecord, _ on: Bool) {
     915                  guard let id = comment.id else { return }
     916                  edits[id] = on ? comment.bodyMd : nil
     917 +                if on { keyboardRequest = .edit(id) }
     918                  touch(comment.threadId)
     919              }
     920
~~~~

### Packages/AppFeature/Sources/AppFeature/DetailView.swift

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/DetailView.swift)
  ⎿  Added 4 lines, removed 7 lines
      62                                  FindBar(review: review)
      63                                  Divider()
      64                              }
      65 -                            HSplitView {
      66 -                                if model.showFileTree {
      67 -                                    FileTreeView(review: review)
      68 -                                        .frame(minWidth: 180, idealWidth: 260, maxWidth: 480)
      69 -                                }
      65 +                            SidePane(key: PreferenceKey.fileTreeWidth, limits: .fileTree, shown: model.showFileTree) {
      66 +                                FileTreeView(review: review)
      67 +                            } main: {
      68                                  DiffTableView(source: review, version: review.version, decorationsVersion: review.decorationsTick,
      69                                                scrollRequest: review.scrollRequest, metrics: metrics)
      72 -                                    .frame(minWidth: 400)
      70                              }
      71                              .sheet(item: Binding(get: { review.imageComparison }, set: { review.imageComparison = $0 })) { c in
      72                                  ImageCompareView(comparison: c) { review.imageComparison = nil }

     242                          .textFieldStyle(.roundedBorder)
     243                          .padding(8)
     244                      HStack {
     248 -                        Text(L("%d files", review.tree.fileCount))
     245 +                        Text(review.tree.fileCount == 1 ? L("1 file") : L("%d files", review.tree.fileCount))
     246                          Spacer()
     247                          Text("+\(review.tree.additions)").foregroundStyle(.green)
     248                          Text("−\(review.tree.deletions)").foregroundStyle(.red)
~~~~

### Packages/AppFeature/Sources/AppFeature/DiagnosticsSupport.swift

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/DiagnosticsSupport.swift)
  ⎿  Added 1 lines
      46                  SettingsKey.gitPath, SettingsKey.diffAlgorithm, SettingsKey.renameThreshold,
      47                  SettingsKey.showWhitespaceChanges, SettingsKey.autoStatus, SettingsKey.checkForUpdates,
      48                  SettingsKey.sendCrashReports, SettingsKey.crashReportsAsked, SettingsKey.version, PreferenceKey.layout, PreferenceKey.showFileTree,
      49 +                PreferenceKey.fileTreeWidth, PreferenceKey.workingTreeListWidth,
      50                  PreferenceKey.fontSize, PreferenceKey.fontFamily, PreferenceKey.wrapLines,
      51              ]
      52
~~~~

### Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift

~~~~text
Create(Packages/AppFeature/Sources/AppFeature/KeyboardAnchor.swift)
  ⎿  Added 165 lines
       1 +        import AppKit
       2 +        import SwiftUI
       3 +
       4 +        /// The kind of AppKit view to look for behind a SwiftUI control.
       5 +        enum KeyboardTarget {
       6 +            /// A `TextField`.
       7 +            case textField
       8 +            /// A `TextEditor`.
       9 +            case textView
      10 +            /// A `List`.
      11 +            case list
      12 +
      13 +            @MainActor func matches(_ view: NSView) -> Bool {
      14 +                switch self {
      15 +                case .textField: (view as? NSTextField)?.isEditable == true
      16 +                case .textView: (view as? NSTextView)?.isEditable == true && (view as? NSTextView)?.isFieldEditor == false
      17 +                case .list: view is NSTableView
      18 +                }
      19 +            }
      20 +        }
      21 +
      22 +        extension View {
      23 +            /// Gives the keyboard to the control this is attached to whenever `request` becomes a new
      24 +            /// value; nil asks for nothing. `taken` runs once the control has it.
      25 +            ///
      26 +            /// It asks AppKit directly instead of setting a `FocusState`: on macOS 27.2 that did nothing
      27 +            /// for the search field in the toolbar, not even after `moveKeyboard(to:)`. It also answers
      28 +            /// only for a control in a window, which a comment editor needs: its row is measured in an
      29 +            /// offscreen copy first.
      30 +            func takesKeyboard(_ target: KeyboardTarget, request: Int?, taken: @escaping @MainActor () -> Void = {}) -> some View {
      31 +                background(KeyboardAnchor(target: target, request: request, taken: taken).accessibilityHidden(true))
      32 +            }
      33 +
      34 +            /// Has a `List` measure its rows again when `state` changes, and once when it appears.
      35 +            ///
      36 +            /// On macOS 27 a list that starts with one or two rows keeps them at AppKit's default 24
      37 +            /// points, whatever they hold: in a new repository or a `--depth 1` clone the line with the
      38 +            /// commit's hash, author and date was cut off until the next reload.
      39 +            func measuresRowsAgain(when state: [Int]) -> some View {
      40 +                background(RowMeasurer(state: state).accessibilityHidden(true))
      41 +            }
      42 +        }
      43 +
      44 +        private struct RowMeasurer: NSViewRepresentable {
      45 +            let state: [Int]
      46 +
      47 +            func makeNSView(context: Context) -> RowMeasurerView { RowMeasurerView() }
      48 +            func updateNSView(_ view: RowMeasurerView, context: Context) { view.state = state }
      49 +        }
      50 +
      51 +        /// An invisible view behind a list that tells its table to ask for row heights again.
      52 +        final class RowMeasurerView: ControlFinderView {
      53 +            var state: [Int] = [] {
      54 +                didSet { if state != oldValue { measureSoon() } }
      55 +            }
      56 +
      57 +            override func viewDidMoveToWindow() {
      58 +                super.viewDidMoveToWindow()
      59 +                measureSoon()
      60 +            }
      61 +
      62 +            /// Only short lists start with the wrong height; a long one would measure for nothing each
      63 +            /// time another page of commits loads.
      64 +            private static let mostRows = 10
      65 +
      66 +            /// After SwiftUI has put the rows in the table.
      67 +            private func measureSoon() {
      68 +                DispatchQueue.main.async { [weak self] in
      69 +                    guard let table = self?.control(.list) as? NSTableView,
      70 +                          (1...Self.mostRows).contains(table.numberOfRows) else { return }
      71 +                    NSAnimationContext.runAnimationGroup { context in
      72 +                        context.duration = 0
      73 +                        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<table.numberOfRows))
      74 +                    }
      75 +                }
      76 +            }
      77 +        }
      78 +
      79 +        private struct KeyboardAnchor: NSViewRepresentable {
      80 +            let target: KeyboardTarget
      81 +            let request: Int?
      82 +            let taken: @MainActor () -> Void
      83 +
      84 +            func makeNSView(context: Context) -> KeyboardAnchorView { KeyboardAnchorView() }
      85 +
      86 +            func updateNSView(_ view: KeyboardAnchorView, context: Context) {
      87 +                view.target = target
      88 +                view.taken = taken
      89 +                view.request = request
      90 +            }
      91 +        }
      92 +
      93 +        /// An invisible view behind a control, the size of the control, that finds it and makes it the
      94 +        /// window's first responder.
      95 +        final class KeyboardAnchorView: ControlFinderView {
      96 +            var target = KeyboardTarget.textField
      97 +            var taken: @MainActor () -> Void = {}
      98 +            var request: Int? {
      99 +                didSet {
     100 +                    if request == nil { served = nil }
     101 +                    if request != oldValue { serveSoon() }
     102 +                }
     103 +            }
     104 +            /// The last request answered, so a redraw does not take the keyboard again.
     105 +            private var served: Int?
     106 +            private var attempts = 0
     107 +
     108 +            /// How often, and how long apart, to look for a control that is not on screen yet.
     109 +            private static let maxAttempts = 20
     110 +            private static let retryDelay: TimeInterval = 0.05
     111 +
     112 +            override func viewDidMoveToWindow() {
     113 +                super.viewDidMoveToWindow()
     114 +                serveSoon()
     115 +            }
     116 +
     117 +            /// After the current SwiftUI update, which may still be adding the control.
     118 +            private func serveSoon() {
     119 +                attempts = 0
     120 +                DispatchQueue.main.async { [weak self] in self?.serve() }
     121 +            }
     122 +
     123 +            private func serve() {
     124 +                guard let request, request != served, let window else { return }
     125 +                guard let control = control(target), window.makeFirstResponder(control) else {
     126 +                    attempts += 1
     127 +                    guard attempts < Self.maxAttempts else { return }
     128 +                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in self?.serve() }
     129 +                    return
     130 +                }
     131 +                served = request
     132 +                taken()
     133 +            }
     134 +        }
     135 +
     136 +        /// An invisible view behind a SwiftUI control, the size of the control, that can find the AppKit
     137 +        /// view SwiftUI made for it.
     138 +        class ControlFinderView: NSView {
     139 +            /// Never in the way of the control's own clicks.
     140 +            override func hitTest(_ point: NSPoint) -> NSView? { nil }
     141 +
     142 +            /// The nearest matching view that covers this one's centre.
     143 +            func control(_ target: KeyboardTarget) -> NSView? {
     144 +                guard bounds.width > 0, bounds.height > 0 else { return nil }
     145 +                let centre = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
     146 +                var up = superview
     147 +                while let v = up {
     148 +                    if let found = search(v, for: target, covering: centre) { return found }
     149 +                    up = v.superview
     150 +                }
     151 +                return nil
     152 +            }
     153 +
     154 +            private func search(_ view: NSView, for target: KeyboardTarget, covering point: NSPoint) -> NSView? {
     155 +                if target.matches(view) {
     156 +                    // A list or an editor scrolls: what is on screen is its scroll view.
     157 +                    let shown = view.enclosingScrollView ?? view
     158 +                    return shown.convert(shown.bounds, to: nil).contains(point) ? view : nil
     159 +                }
     160 +                for sub in view.subviews {
     161 +                    if let found = search(sub, for: target, covering: point) { return found }
     162 +                }
     163 +                return nil
     164 +            }
     165 +        }
~~~~

### Packages/AppFeature/Sources/AppFeature/RepositoryOpening.swift

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/RepositoryOpening.swift)
  ⎿  Added 4 lines
      93              /// "unified" or "split" (US-04: remembered).
      94              public static let layout = "diffLayout"
      95              public static let showFileTree = "showFileTree"
      96 +            /// Width of the file tree beside the diff, once the user dragged its divider.
      97 +            public static let fileTreeWidth = "fileTreeWidth"
      98 +            /// The same for the list of uncommitted files.
      99 +            public static let workingTreeListWidth = "workingTreeListWidth"
     100              /// Path of the repository open when the app quit, reopened at launch (M1-10).
     101              public static let lastRepository = "lastRepositoryPath"
     102              public static let fontSize = "diffFontSize"
~~~~

### Packages/AppFeature/Sources/AppFeature/Resources/en.lproj/Localizable.strings

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/Resources/en.lproj/Localizable.strings)
  ⎿  Added 3 lines
      16          "%d/%d viewed" = "%d/%d viewed";
      17          "%ld of %ld" = "%ld of %ld";
      18          "%ld repositories, %ld comments" = "%ld repositories, %ld comments";
      19 +        "1 comment" = "1 comment";
      20 +        "1 file" = "1 file";
      21          "A diagnostic report can help find the cause. It stays on this Mac until you send it yourself." = "A diagnostic report can help find the cause. It stays on this Mac until you send it yourself.";
      22          "A different repository" = "A different repository";
      23          "A merge can be compared with its first parent, or with all parents at once to see how conflicts were resolved" = "A merge can be compared with its first parent, or with all parents at once to see how conflicts were resolved";

     385          "Website" = "Website";
     386          "When off, long lines scroll sideways in unified view and are cut at the edge in split view." = "When off, long lines scroll sideways in unified view and are cut at the edge in split view.";
     387          "When the app quits unexpectedly, it offers to make a diagnostic report the next time it opens. The report stays on this Mac until you send it yourself. Nothing is sent automatically." = "When the app quits unexpectedly, it offers to make a diagnostic report the next time it opens. The report stays on this Mac until you send it yourself. Nothing is sent automatically.";
     388 +        "Width of the file list" = "Width of the file list";
     389          "Word wrap" = "Word wrap";
     390          "Working Tree" = "Working Tree";
     391          "Write" = "Write";
~~~~

### Packages/AppFeature/Sources/AppFeature/Resources/zh-Hans.lproj/Localizable.strings

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/Resources/zh-Hans.lproj/Localizable.strings)
  ⎿  Added 3 lines
      16          "%d/%d viewed" = "已查看 %d/%d";
      17          "%ld of %ld" = "第 %ld 个，共 %ld 个";
      18          "%ld repositories, %ld comments" = "%ld 个仓库 · %ld 条评论";
      19 +        "1 comment" = "1 条评论";
      20 +        "1 file" = "1 个文件";
      21          "A diagnostic report can help find the cause. It stays on this Mac until you send it yourself." = "诊断包有助于查明原因。它留在这台 Mac 上，由你自己决定是否发送。";
      22          "A different repository" = "这是另一个仓库";
      23          "A merge can be compared with its first parent, or with all parents at once to see how conflicts were resolved" = "合并提交可以只和第一个父提交比较，也可以同时和所有父提交比较，看清冲突是怎样解决的";

     385          "Website" = "网站";
     386          "When off, long lines scroll sideways in unified view and are cut at the edge in split view." = "关闭时，统一视图中的长行横向滚动，并排视图中的长行在栏边截断。";
     387          "When the app quits unexpectedly, it offers to make a diagnostic report the next time it opens. The report stays on this Mac until you send it yourself. Nothing is sent automatically." = "应用意外退出后，下次打开时会提议生成诊断包。诊断包留在这台 Mac 上，由你自己决定是否发送。不会自动发送任何内容。";
     388 +        "Width of the file list" = "文件列表宽度";
     389          "Word wrap" = "自动换行";
     390          "Working Tree" = "工作区";
     391          "Write" = "编辑";
~~~~

### Packages/AppFeature/Sources/AppFeature/RootView.swift

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/RootView.swift)
  ⎿  Added 23 lines, removed 4 lines
      27              public var body: some View {
      28                  NavigationSplitView {
      29                      SidebarView(model: model)
      30 -                        .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
      30 +                        .navigationSplitViewColumnWidth(min: 180, ideal: WindowLayout.sidebarWidth, max: 320)
      31                  } content: {
      32                      CommitListView(model: model)
      33 -                        .navigationSplitViewColumnWidth(min: 260, ideal: 340, max: 520)
      33 +                        .navigationSplitViewColumnWidth(min: 260, ideal: WindowLayout.commitListWidth, max: 520)
      34                  } detail: {
      35                      DetailView(model: model)
      36                  }

     535              @State private var revisionText = ""
     536              @State private var pathText = ""
     537              @FocusState private var revisionFocused: Bool
     538 +            /// Raised to give the keyboard to the commit list.
     539 +            @State private var listRequest: Int?
     540
     541              var body: some View {
     542                  VStack(spacing: 0) {

     558                              Button(L("Getting Started")) { model.helpPage = .gettingStarted }
     559                                  .buttonStyle(.link)
     560                          }
     561 +                        .frame(maxWidth: .infinity, maxHeight: .infinity)
     562                      } else {
     563                          commitList
     564                          if !model.searchText.isEmpty || model.statusFilter != nil {

     566                          }
     567                      }
     568                  }
     569 +                // Without this the window starts with the keyboard in the range field, where J and K are
     570 +                // typed instead of moving through the commits.
     571 +                .onChange(of: model.repository?.identity, initial: true) { _, id in
     572 +                    if id != nil { listRequest = (listRequest ?? 0) + 1 }
     573 +                }
     574 +                .onReceive(NotificationCenter.default.publisher(for: .zddFocusCommitList)) { _ in listRequest = (listRequest ?? 0) + 1 }
     575                  .onChange(of: model.revision) { _, r in revisionText = r == "HEAD" ? "" : r }
     576                  .onChange(of: model.pathFilter) { _, p in pathText = p }
     577                  .onReceive(NotificationCenter.default.publisher(for: .zddFocusRevision)) { _ in moveKeyboard(to: $revisionFocused) }

     594                      }
     595                  }
     596                  .listStyle(.inset)
     597 +                .measuresRowsAgain(when: [model.visibleCommits.count, model.shallowBoundary.count])
     598                  .accessibilityIdentifier("commitList")
     599 +                .takesKeyboard(.list, request: listRequest)
     600                  .overlay { emptyList }
     601              }
     602

     677          struct CommitSearchField: View {
     678              @Bindable var model: RepositoryModel
     679              @FocusState private var focused: Bool
     680 +            @State private var request: Int?
     681
     682              var body: some View {
     683                  HStack(spacing: 4) {

     685                      TextField(L("Search commits, authors and hashes"), text: $model.searchText)
     686                          .textFieldStyle(.plain)
     687                          .focused($focused)
     676 -                        .onExitCommand { model.searchText = ""; focused = false }
     688 +                        .takesKeyboard(.textField, request: request)
     689 +                        .accessibilityIdentifier("searchField")
     690 +                        .onExitCommand {
     691 +                            model.searchText = ""
     692 +                            NotificationCenter.default.post(name: .zddFocusCommitList, object: nil)
     693 +                        }
     694                      if model.searchText.isEmpty {
     695                          Text(verbatim: "⌥⌘F").font(.caption).foregroundStyle(.tertiary)
     696                      } else {

     709                      .strokeBorder(focused ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor), lineWidth: focused ? 2 : 1))
     710                  .disabled(model.repository == nil)
     711                  .help(L("Search commit messages, authors and hashes (⌥⌘F)"))
     695 -                .onReceive(NotificationCenter.default.publisher(for: .zddFocusSearch)) { _ in moveKeyboard(to: $focused) }
     712 +                .onReceive(NotificationCenter.default.publisher(for: .zddFocusSearch)) { _ in request = (request ?? 0) + 1 }
     713              }
     714          }
     715

     718              static let zddFocusRevision = Notification.Name("zddFocusRevision")
     719              /// ⌥⌘F: focus the commit search field.
     720              static let zddFocusSearch = Notification.Name("zddFocusSearch")
     721 +            /// Esc in the search field: back to the commit list, so J and K work again.
     722 +            static let zddFocusCommitList = Notification.Name("zddFocusCommitList")
     723          }
     724
     725          struct CommitRow: View {
~~~~

### Packages/AppFeature/Sources/AppFeature/SidePane.swift

~~~~text
Create(Packages/AppFeature/Sources/AppFeature/SidePane.swift)
  ⎿  Added 108 lines
       1 +        import SwiftUI
       2 +
       3 +        /// The widths a side pane may have beside the diff.
       4 +        struct SidePaneLimits: Equatable {
       5 +            var minimum: CGFloat
       6 +            /// The width until the user drags the divider.
       7 +            var ideal: CGFloat
       8 +            var maximum: CGFloat
       9 +            /// The diff keeps at least this much, unless the pane is already at its own minimum.
      10 +            var diffMinimum: CGFloat = 400
      11 +
      12 +            /// Beside a commit's or a range's diff.
      13 +            static let fileTree = SidePaneLimits(minimum: 180, ideal: 260, maximum: 480)
      14 +            /// Beside the diff of uncommitted changes, whose rows also hold a button.
      15 +            static let workingTree = SidePaneLimits(minimum: 200, ideal: 280, maximum: 480)
      16 +
      17 +            /// The pane's width when the user chose `chosen` (0: nothing chosen yet) and both panes
      18 +            /// share `available`. The choice itself is not changed, so it comes back with the room.
      19 +            func width(chosen: CGFloat, available: CGFloat) -> CGFloat {
      20 +                let wanted = chosen > 0 ? chosen : ideal
      21 +                let most = max(minimum, min(maximum, available - diffMinimum))
      22 +                return min(max(wanted, minimum), most)
      23 +            }
      24 +        }
      25 +
      26 +        /// The main window's sizes and the widths of its fixed columns.
      27 +        public enum WindowLayout {
      28 +            static let sidebarWidth: CGFloat = 220
      29 +            static let commitListWidth: CGFloat = 340
      30 +
      31 +            /// Wide enough for the sidebar, the commit list, the file tree and the diff together, so
      32 +            /// no column is cut off at the window's edge; 10 points go to the dividers.
      33 +            public static let minimum = CGSize(
      34 +                width: sidebarWidth + commitListWidth + SidePaneLimits.fileTree.minimum + SidePaneLimits.fileTree.diffMinimum + 10,
      35 +                height: 600)
      36 +            /// The first window's size; macOS makes it fit a smaller screen.
      37 +            public static let initial = CGSize(width: 1440, height: 900)
      38 +        }
      39 +
      40 +        /// A side pane and the diff, with a divider to drag. The chosen width is kept under `key`.
      41 +        ///
      42 +        /// `HSplitView` starts over at an even split each time it is made, which is every time another
      43 +        /// commit loads, so the file tree kept jumping to its widest.
      44 +        struct SidePane<Side: View, Main: View>: View {
      45 +            private let limits: SidePaneLimits
      46 +            private let shown: Bool
      47 +            private let side: Side
      48 +            private let main: Main
      49 +            @AppStorage private var chosen: Double
      50 +            /// The width being dragged to; stored when the drag ends.
      51 +            @State private var dragged: CGFloat?
      52 +            /// The pane's width when the drag began.
      53 +            @State private var dragStart: CGFloat?
      54 +
      55 +            init(key: String, limits: SidePaneLimits, shown: Bool = true,
      56 +                 @ViewBuilder side: () -> Side, @ViewBuilder main: () -> Main) {
      57 +                _chosen = AppStorage(wrappedValue: 0, key)
      58 +                self.limits = limits
      59 +                self.shown = shown
      60 +                self.side = side()
      61 +                self.main = main()
      62 +            }
      63 +
      64 +            var body: some View {
      65 +                GeometryReader { g in
      66 +                    // The divider itself takes a point.
      67 +                    let available = g.size.width - (shown ? 1 : 0)
      68 +                    let width = limits.width(chosen: dragged ?? chosen, available: available)
      69 +                    HStack(spacing: 0) {
      70 +                        if shown {
      71 +                            side.frame(width: width)
      72 +                            divider(width: width, available: available).zIndex(1)
      73 +                        }
      74 +                        main.frame(maxWidth: .infinity, maxHeight: .infinity)
      75 +                    }
      76 +                }
      77 +            }
      78 +
      79 +            private func divider(width: CGFloat, available: CGFloat) -> some View {
      80 +                Divider()
      81 +                    .overlay {
      82 +                        Color.clear
      83 +                            .frame(width: 9)
      84 +                            .contentShape(Rectangle())
      85 +                            .pointerStyle(.columnResize)
      86 +                            .gesture(
      87 +                                DragGesture(minimumDistance: 1, coordinateSpace: .global)
      88 +                                    .onChanged { d in
      89 +                                        let start = dragStart ?? width
      90 +                                        dragStart = start
      91 +                                        dragged = limits.width(chosen: max(start + d.translation.width, 1), available: available)
      92 +                                    }
      93 +                                    .onEnded { _ in
      94 +                                        if let dragged { chosen = dragged }
      95 +                                        dragged = nil
      96 +                                        dragStart = nil
      97 +                                    }
      98 +                            )
      99 +                    }
     100 +                    // Read and moved as a slider, as VoiceOver could with the split view's own divider.
     101 +                    .accessibilityRepresentation {
     102 +                        Slider(value: Binding(get: { width }, set: { chosen = limits.width(chosen: $0, available: available) }),
     103 +                               in: limits.minimum...limits.maximum, step: 20) { Text(L("Width of the file list")) }
     104 +                            .accessibilityValue(Text(verbatim: "\(Int(width))"))
     105 +                            .accessibilityIdentifier("sidePaneDivider")
     106 +                    }
     107 +            }
     108 +        }
~~~~

### Packages/AppFeature/Sources/AppFeature/Strings/Localizable.xcstrings

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/Strings/Localizable.xcstrings)
  ⎿  Added 51 lines
     273                  }
     274                }
     275              },
     276 +            "1 comment" : {
     277 +              "extractionState" : "manual",
     278 +              "localizations" : {
     279 +                "en" : {
     280 +                  "stringUnit" : {
     281 +                    "state" : "translated",
     282 +                    "value" : "1 comment"
     283 +                  }
     284 +                },
     285 +                "zh-Hans" : {
     286 +                  "stringUnit" : {
     287 +                    "state" : "translated",
     288 +                    "value" : "1 条评论"
     289 +                  }
     290 +                }
     291 +              }
     292 +            },
     293 +            "1 file" : {
     294 +              "extractionState" : "manual",
     295 +              "localizations" : {
     296 +                "en" : {
     297 +                  "stringUnit" : {
     298 +                    "state" : "translated",
     299 +                    "value" : "1 file"
     300 +                  }
     301 +                },
     302 +                "zh-Hans" : {
     303 +                  "stringUnit" : {
     304 +                    "state" : "translated",
     305 +                    "value" : "1 个文件"
     306 +                  }
     307 +                }
     308 +              }
     309 +            },
     310              "A diagnostic report can help find the cause. It stays on this Mac until you send it yourself." : {
     311                "extractionState" : "manual",
     312                "localizations" : {

    6546                  }
    6547                }
    6548              },
    6549 +            "Width of the file list" : {
    6550 +              "extractionState" : "manual",
    6551 +              "localizations" : {
    6552 +                "en" : {
    6553 +                  "stringUnit" : {
    6554 +                    "state" : "translated",
    6555 +                    "value" : "Width of the file list"
    6556 +                  }
    6557 +                },
    6558 +                "zh-Hans" : {
    6559 +                  "stringUnit" : {
    6560 +                    "state" : "translated",
    6561 +                    "value" : "文件列表宽度"
    6562 +                  }
    6563 +                }
    6564 +              }
    6565 +            },
    6566              "Word wrap" : {
    6567                "extractionState" : "manual",
    6568                "localizations" : {
~~~~

### Packages/AppFeature/Sources/AppFeature/ThreadView.swift

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/ThreadView.swift)
  ⎿  Added 11 lines, removed 3 lines
      37              @Binding var text: String
      38              @State private var preview = false
      39              var placeholder: String
      40 +            /// Set while this editor should take the keyboard (`CommitReview.keyboardRequest`).
      41 +            var wantsKeyboard = false
      42 +            var keyboardTaken: @MainActor () -> Void = {}
      43
      44              var body: some View {
      45                  VStack(alignment: .leading, spacing: 4) {

      58                              TextEditor(text: $text)
      59                                  .font(.body)
      60                                  .scrollContentBackground(.hidden)
      61 +                                .takesKeyboard(.textView, request: wantsKeyboard ? 1 : nil, taken: keyboardTaken)
      62 +                                .accessibilityIdentifier("commentEditor")
      63                              if text.isEmpty {
      64                                  Text(placeholder).foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
      65                              }

      82                  let text = Binding(get: { review.drafts[id]?.text ?? "" }, set: { review.drafts[id]?.text = $0 })
      83                  VStack(alignment: .leading, spacing: 6) {
      84                      Text(review.draftLabel(draft)).font(.caption).foregroundStyle(.secondary)
      80 -                    CommentEditor(text: text, placeholder: L("Leave a comment (Markdown)"))
      85 +                    CommentEditor(text: text, placeholder: L("Leave a comment (Markdown)"),
      86 +                                  wantsKeyboard: review.keyboardRequest == .draft(id)) { review.keyboardTaken(by: .draft(id)) }
      87                      HStack {
      88                          if review.canSuggest(draft) {
      89                              Button(L("Suggest Change")) { Task { await review.insertSuggestion(id) } }

     124                          }
     125                          Text(review.anchorLabel(path: thread.path, side: thread.side, lines: min(thread.lineStart, thread.lineEnd)...max(thread.lineStart, thread.lineEnd)))
     126                              .font(.caption).foregroundStyle(.secondary)
     121 -                        Text(L("%d comments", comments.count)).font(.caption).foregroundStyle(.tertiary)
     127 +                        Text(comments.count == 1 ? L("1 comment") : L("%d comments", comments.count)).font(.caption).foregroundStyle(.tertiary)
     128                          Spacer()
     129                          Button(thread.resolved ? L("Reopen") : L("Resolve")) {
     130                              Task { await review.setResolved(!thread.resolved, thread: id) }

     174                      }
     175                      if let cid = comment.id, review.edits[cid] != nil {
     176                          let text = Binding(get: { review.edits[cid] ?? "" }, set: { review.edits[cid] = $0 })
     171 -                        CommentEditor(text: text, placeholder: "")
     177 +                        CommentEditor(text: text, placeholder: "", wantsKeyboard: review.keyboardRequest == .edit(cid)) {
     178 +                            review.keyboardTaken(by: .edit(cid))
     179 +                        }
     180                          HStack {
     181                              Spacer()
     182                              Button(L("Cancel")) { review.setEditing(comment, false) }
~~~~

### Packages/AppFeature/Sources/AppFeature/WorkingTreeView.swift

~~~~text
Update(Packages/AppFeature/Sources/AppFeature/WorkingTreeView.swift)
  ⎿  Added 2 lines, removed 4 lines
      42                          ContentUnavailableView(L("No uncommitted changes"), systemImage: "checkmark.circle",
      43                                                 description: Text(L("The working tree and the index match HEAD.")))
      44                      } else {
      45 -                        HSplitView {
      45 +                        SidePane(key: PreferenceKey.workingTreeListWidth, limits: .workingTree) {
      46                              WorkingTreeList(review: review)
      47 -                                .frame(minWidth: 200, idealWidth: 280, maxWidth: 480)
      47 +                        } main: {
      48                              if review.files.isEmpty {
      49                                  ContentUnavailableView(L("No file selected"), systemImage: "doc")
      50 -                                    .frame(minWidth: 400)
      50                              } else {
      51                                  DiffTableView(source: review, version: review.version, decorationsVersion: review.decorationsTick,
      52                                                metrics: metrics)
      54 -                                    .frame(minWidth: 400)
      53                              }
      54                          }
      55                      }
~~~~

### Packages/AppFeature/Tests/AppFeatureTests/KeyboardAndPaneTests.swift

~~~~text
Create(Packages/AppFeature/Tests/AppFeatureTests/KeyboardAndPaneTests.swift)
  ⎿  Added 141 lines
       1 +        import AppKit
       2 +        @testable import AppFeature
       3 +        import DiffUI
       4 +        import Foundation
       5 +        import Testing
       6 +        import TestSupport
       7 +
       8 +        /// Where the keyboard goes when something opens, and the widths of the panes (v0.0.2).
       9 +        /// `KeyboardReviewFlowUITests` checks the same in the real app.
      10 +        @MainActor
      11 +        struct KeyboardAndPaneTests {
      12 +            // MARK: Panes
      13 +
      14 +            @Test func theFileTreeKeepsItsWidthAndGivesWayToTheDiff() {
      15 +                let tree = SidePaneLimits.fileTree
      16 +                #expect(tree.width(chosen: 0, available: 1200) == 260)       // nothing chosen yet
      17 +                #expect(tree.width(chosen: 320, available: 1200) == 320)
      18 +                #expect(tree.width(chosen: 900, available: 1200) == 480)
      19 +                #expect(tree.width(chosen: 50, available: 1200) == 180)
      20 +                // A narrow window: the diff keeps 400 points while the tree is above its minimum.
      21 +                #expect(tree.width(chosen: 320, available: 650) == 250)
      22 +                #expect(tree.width(chosen: 320, available: 300) == 180)
      23 +            }
      24 +
      25 +            @Test func everyColumnFitsTheSmallestWindow() {
      26 +                let detail = WindowLayout.minimum.width - WindowLayout.sidebarWidth - WindowLayout.commitListWidth
      27 +                let tree = SidePaneLimits.fileTree
      28 +                #expect(detail - tree.width(chosen: 0, available: detail) >= tree.diffMinimum)
      29 +                #expect(WindowLayout.initial.width >= WindowLayout.minimum.width)
      30 +                #expect(WindowLayout.initial.height >= WindowLayout.minimum.height)
      31 +            }
      32 +
      33 +            // MARK: Comment editors
      34 +
      35 +            @Test func anOpenedCommentEditorAsksForTheKeyboardOnce() async throws {
      36 +                let repo = try TestRepo()
      37 +                try repo.write("a.txt", lines: 1...5); try repo.commit("One")
      38 +                try repo.write("a.txt", "line 1\nchanged\nline 3\nline 4\nline 5\n"); try repo.commit("Two")
      39 +                let env = try AppEnvironment()
      40 +                let review = try await Launch(env: env).open(repo.url)
      41 +                #expect(review.keyboardRequest == nil)
      42 +
      43 +                await review.handle(.comment(file: 0, side: .new, lines: 2...2))
      44 +                let draft = try #require(review.drafts.keys.first)
      45 +                #expect(review.keyboardRequest == .draft(draft))
      46 +                review.keyboardTaken(by: .edit(7))                            // another editor's answer
      47 +                #expect(review.keyboardRequest == .draft(draft))
      48 +                review.keyboardTaken(by: .draft(draft))
      49 +                #expect(review.keyboardRequest == nil)
      50 +
      51 +                // A second click on the line goes back to the draft already there.
      52 +                await review.handle(.comment(file: 0, side: .new, lines: 2...2))
      53 +                #expect(review.drafts.count == 1 && review.keyboardRequest == .draft(draft))
      54 +                review.keyboardTaken(by: .draft(draft))
      55 +
      56 +                review.drafts[draft]?.text = "Why?"
      57 +                await review.submitDraft(draft)
      58 +                let thread = try #require(review.threads.first?.id)
      59 +                let comment = try #require(review.comments[thread]?.first)
      60 +                #expect(review.keyboardRequest == nil)
      61 +                review.setEditing(comment, true)
      62 +                #expect(review.keyboardRequest == .edit(try #require(comment.id)))
      63 +            }
      64 +
      65 +            // MARK: The anchor
      66 +
      67 +            /// An anchor behind the second of two text fields, a list and a text editor.
      68 +            @MainActor private struct Controls {
      69 +                let window: NSWindow
      70 +                let anchor = KeyboardAnchorView(frame: NSRect(x: 0, y: 100, width: 200, height: 24))
      71 +                let first = NSTextField(frame: NSRect(x: 0, y: 140, width: 200, height: 24))
      72 +                let second = NSTextField(frame: NSRect(x: 0, y: 100, width: 200, height: 24))
      73 +                let list = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
      74 +                let text = NSTextView(frame: NSRect(x: 250, y: 0, width: 200, height: 80))
      75 +
      76 +                init() {
      77 +                    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200), styleMask: [.titled],
      78 +                                      backing: .buffered, defer: false)
      79 +                    window.isReleasedWhenClosed = false
      80 +                    let content = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 200))
      81 +                    window.contentView = content
      82 +                    for v in [first, second, list, text, anchor] as [NSView] { content.addSubview(v) }
      83 +                }
      84 +
      85 +                func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }
      86 +            }
      87 +
      88 +            @Test func theAnchorPicksTheControlItCovers() throws {
      89 +                let c = Controls()
      90 +                #expect(c.anchor.control(c.anchor.target) === c.second)
      91 +                c.anchor.target = .list
      92 +                #expect(c.anchor.control(c.anchor.target) == nil)
      93 +                c.anchor.frame = c.list.frame
      94 +                #expect(c.anchor.control(c.anchor.target) === c.list)
      95 +                c.anchor.target = .textView
      96 +                #expect(c.anchor.control(c.anchor.target) == nil)
      97 +                c.anchor.frame = c.text.frame
      98 +                #expect(c.anchor.control(c.anchor.target) === c.text)
      99 +                #expect(c.anchor.hitTest(NSPoint(x: 300, y: 40)) == nil)
     100 +            }
     101 +
     102 +            @Test func aRequestIsAnsweredOnceAndNotRepeatedByRedraws() async throws {
     103 +                let c = Controls()
     104 +                var taken = 0
     105 +                c.anchor.taken = { taken += 1 }
     106 +                try await c.settle()
     107 +                #expect(taken == 0, "nothing asked yet")
     108 +                c.anchor.request = 1
     109 +                try await c.settle()
     110 +                #expect(c.second.currentEditor() != nil && taken == 1)
     111 +
     112 +                // The user moves on; the same request again must not pull the keyboard back.
     113 +                c.window.makeFirstResponder(c.first)
     114 +                c.anchor.request = 1
     115 +                c.anchor.viewDidMoveToWindow()
     116 +                try await c.settle()
     117 +                #expect(c.first.currentEditor() != nil && taken == 1)
     118 +
     119 +                c.anchor.request = 2
     120 +                try await c.settle()
     121 +                #expect(c.second.currentEditor() != nil && taken == 2)
     122 +
     123 +                // Asked, answered, cleared and asked again with the same value: a new request.
     124 +                c.anchor.request = nil
     125 +                c.window.makeFirstResponder(c.first)
     126 +                c.anchor.request = 2
     127 +                try await c.settle()
     128 +                #expect(c.second.currentEditor() != nil && taken == 3)
     129 +            }
     130 +
     131 +            @Test func aControlThatAppearsLaterStillGetsTheKeyboard() async throws {
     132 +                let c = Controls()
     133 +                c.second.removeFromSuperview()
     134 +                c.anchor.request = 1
     135 +                try await c.settle()
     136 +                #expect(c.second.currentEditor() == nil)
     137 +                c.window.contentView?.addSubview(c.second)
     138 +                for _ in 0..<20 where c.second.currentEditor() == nil { try await c.settle() }
     139 +                #expect(c.second.currentEditor() != nil)
     140 +            }
     141 +        }
~~~~

### Packages/DiffUI/Sources/DiffUI/DiffBars.swift

~~~~text
Update(Packages/DiffUI/Sources/DiffUI/DiffBars.swift)
  ⎿  Added 1 lines, removed 1 lines
     126              var body: some View {
     127                  HStack(spacing: 12) {
     128                      Image(systemName: "ellipsis").foregroundStyle(.secondary).accessibilityHidden(true)
     129 -                    Text(L("%d hidden lines", gap.count)).foregroundStyle(.secondary)
     129 +                    Text(gap.count == 1 ? L("1 hidden line") : L("%d hidden lines", gap.count)).foregroundStyle(.secondary)
     130                      if gap.count > ContextExpansion.step {
     131                          if gap.beforeHunk > 0 {
     132                              button(L("Show 20 below"), "arrow.down", .down)
~~~~

### Packages/DiffUI/Sources/DiffUI/DiffTextView.swift

~~~~text
Update(Packages/DiffUI/Sources/DiffUI/DiffTextView.swift)
  ⎿  Added 23 lines, removed 3 lines
     109                  var appearance = PaletteAppearance.light
     110                  var lastWidth: CGFloat = 0
     111                  var lastTop = -1
     112 +                /// How far the diff is scrolled sideways.
     113 +                var lastLeft: CGFloat = 0
     114                  /// The first line of a shift-click range.
     115                  var anchor: (file: Int, side: DiffSide, line: Int)?
     116

     215                          let estimate = 2 * geometry.numberWidth + geometry.signWidth + CGFloat(min(longest, 2000) + 4) * geometry.charWidth
     216                          width = max(visible, estimate)
     217                      }
     216 -                    column.width = width
     218 +                    // The minimum first: AppKit keeps `width` at or above it, so a narrower width set
     219 +                    // before it would stay at the old one and the right edge would be cut off.
     220                      column.minWidth = width
     221 +                    column.width = width
     222                      lastWidth = visible
     223                  }
     224

     237                      scroll.reflectScrolledClipView(scroll.contentView)
     238                  }
     239
     240 +                /// Keeps the SwiftUI rows in the visible part of a table wider than the window. They are
     241 +                /// placed in the next layout pass, not here: AppKit moves the floating file header after
     242 +                /// it reports the scroll, so its position is still the old one now.
     243 +                func placeViewportRows() {
     244 +                    table?.enumerateAvailableRowViews { row, _ in
     245 +                        for case let v as ViewportRowView in row.subviews { v.needsLayout = true }
     246 +                    }
     247 +                }
     248 +
     249                  @objc func boundsChanged(_ n: Notification) {
     250                      guard let table else { return }
     251 +                    let left = table.visibleRect.minX
     252 +                    if left != lastLeft {
     253 +                        lastLeft = left
     254 +                        placeViewportRows()
     255 +                    }
     256                      // The first row below the floating file header is the one being read.
     257                      let top = table.row(at: NSPoint(x: 0, y: table.visibleRect.minY + Self.fileHeaderHeight + 1))
     258                      if top != lastTop, top >= 0 {

     266                      let w = scroll.contentView.bounds.width
     267                      guard abs(w - lastWidth) > 0.5 else { return }
     268                      updateWidth()
     269 +                    placeViewportRows()
     270                      if metrics.wrapLines {
     271                          // Wrapped lines break at the new width: every line row may change height.
     272                          cache.removeAll()

     430                  }
     431
     432                  private func host(_ table: NSTableView, _ id: String, _ view: AnyView) -> NSView {
     414 -                    if let h = table.makeView(withIdentifier: .init(id), owner: nil) as? NSHostingView<AnyView> {
     433 +                    if let h = table.makeView(withIdentifier: .init(id), owner: nil) as? ViewportRowView {
     434                          h.rootView = view
     435 +                        h.needsLayout = true
     436                          return h
     437                      }
     418 -                    let h = NSHostingView(rootView: view)
     438 +                    let h = ViewportRowView(rootView: view, clip: scroll?.contentView)
     439                      h.identifier = .init(id)
     440                      return h
     441                  }
~~~~

### Packages/DiffUI/Sources/DiffUI/Resources/en.lproj/Localizable.strings

~~~~text
Update(Packages/DiffUI/Sources/DiffUI/Resources/en.lproj/Localizable.strings)
  ⎿  Added 1 lines
       8          "%d lines deleted" = "%d lines deleted";
       9          "%d%% similar" = "%d%% similar";
      10          "1 comment" = "1 comment";
      11 +        "1 hidden line" = "1 hidden line";
      12          "Add Comment" = "Add Comment";
      13          "Added" = "Added";
      14          "Automatic" = "Automatic";
~~~~

### Packages/DiffUI/Sources/DiffUI/Resources/zh-Hans.lproj/Localizable.strings

~~~~text
Update(Packages/DiffUI/Sources/DiffUI/Resources/zh-Hans.lproj/Localizable.strings)
  ⎿  Added 1 lines
       8          "%d lines deleted" = "删除 %d 行";
       9          "%d%% similar" = "相似度 %d%%";
      10          "1 comment" = "1 条评论";
      11 +        "1 hidden line" = "隐藏了 1 行";
      12          "Add Comment" = "添加评论";
      13          "Added" = "新增";
      14          "Automatic" = "自动";
~~~~

### Packages/DiffUI/Sources/DiffUI/Strings/Localizable.xcstrings

~~~~text
Update(Packages/DiffUI/Sources/DiffUI/Strings/Localizable.xcstrings)
  ⎿  Added 17 lines
     137                  }
     138                }
     139              },
     140 +            "1 hidden line" : {
     141 +              "extractionState" : "manual",
     142 +              "localizations" : {
     143 +                "en" : {
     144 +                  "stringUnit" : {
     145 +                    "state" : "translated",
     146 +                    "value" : "1 hidden line"
     147 +                  }
     148 +                },
     149 +                "zh-Hans" : {
     150 +                  "stringUnit" : {
     151 +                    "state" : "translated",
     152 +                    "value" : "隐藏了 1 行"
     153 +                  }
     154 +                }
     155 +              }
     156 +            },
     157              "Add Comment" : {
     158                "extractionState" : "manual",
     159                "localizations" : {
~~~~

### Packages/DiffUI/Sources/DiffUI/ViewportRowView.swift

~~~~text
Create(Packages/DiffUI/Sources/DiffUI/ViewportRowView.swift)
  ⎿  Added 59 lines
       1 +        import AppKit
       2 +        import SwiftUI
       3 +
       4 +        /// A diff row made in SwiftUI (file header, expander, placeholder, comment thread), kept to the
       5 +        /// part of the row that is on screen.
       6 +        ///
       7 +        /// In unified view the table is as wide as its longest line. A header laid out over that whole
       8 +        /// width put its counts, encoding menu and "Viewed" box beyond the window's edge as soon as one
       9 +        /// line was long. Here the SwiftUI view is as wide as the visible area and follows it sideways.
      10 +        final class ViewportRowView: NSView {
      11 +            private let host: NSHostingView<AnyView>
      12 +            /// The clip view of the table's scroll view.
      13 +            weak var clip: NSClipView?
      14 +
      15 +            var rootView: AnyView {
      16 +                get { host.rootView }
      17 +                set { host.rootView = newValue }
      18 +            }
      19 +
      20 +            init(rootView: AnyView, clip: NSClipView?) {
      21 +                host = NSHostingView(rootView: rootView)
      22 +                self.clip = clip
      23 +                super.init(frame: .zero)
      24 +                addSubview(host)
      25 +            }
      26 +
      27 +            @available(*, unavailable)
      28 +            required init?(coder: NSCoder) { fatalError("not used from a nib") }
      29 +
      30 +            override var isFlipped: Bool { true }
      31 +
      32 +            /// Moves the SwiftUI view to the visible part of the row.
      33 +            override func layout() {
      34 +                super.layout()
      35 +                let f = Self.frame(in: bounds, seen: visiblePart())
      36 +                if host.frame != f { host.frame = f }
      37 +            }
      38 +
      39 +            override func viewDidMoveToWindow() {
      40 +                super.viewDidMoveToWindow()
      41 +                needsLayout = true
      42 +            }
      43 +
      44 +            /// The clip view's area in this row's coordinates; nil before the row is on screen.
      45 +            private func visiblePart() -> NSRect? {
      46 +                guard let clip, let window, clip.window === window else { return nil }
      47 +                return convert(clip.bounds, from: clip)
      48 +            }
      49 +
      50 +            /// `bounds`, narrowed to what is `seen` of it. Stays inside `bounds` while the scroll view
      51 +            /// bounces past either end.
      52 +            static func frame(in bounds: NSRect, seen: NSRect?) -> NSRect {
      53 +                guard let seen, seen.width > 0, seen.width < bounds.width else { return bounds }
      54 +                var f = bounds
      55 +                f.size.width = seen.width
      56 +                f.origin.x = min(max(seen.minX, bounds.minX), bounds.maxX - seen.width)
      57 +                return f
      58 +            }
      59 +        }
~~~~

### Packages/DiffUI/Tests/DiffUITests/DiffTableLayoutTests.swift

~~~~text
Create(Packages/DiffUI/Tests/DiffUITests/DiffTableLayoutTests.swift)
  ⎿  Added 125 lines
       1 +        import AppKit
       2 +        import DiffCore
       3 +        @testable import DiffUI
       4 +        import SwiftUI
       5 +        import Testing
       6 +
       7 +        /// How the diff table fits its window (v0.0.2): the column follows the window both ways, and
       8 +        /// SwiftUI rows stay in view when one long line makes the table wider than the window.
       9 +        @MainActor
      10 +        struct DiffTableLayoutTests {
      11 +            /// A diff of one file held in memory.
      12 +            final class Source: DiffTableSource {
      13 +                let diffFiles: [FileDiff]
      14 +                var diffRows: [DisplayRow]
      15 +
      16 +                init(line: String, layout: DisplayRowBuilder.Layout = .unified) throws {
      17 +                    let patch = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1,1 +1,1 @@\n-old\n+\(line)\n"
      18 +                    diffFiles = try DiffStreamParser.parse(Array(patch.utf8)).files
      19 +                    diffRows = DisplayRowBuilder(layout: layout).rows(for: diffFiles)
      20 +                }
      21 +
      22 +                func show(_ layout: DisplayRowBuilder.Layout) { diffRows = DisplayRowBuilder(layout: layout).rows(for: diffFiles) }
      23 +                func decorations(for ref: LineRef) -> LineDecorations { .none }
      24 +                func decorationsVersion(file: Int) -> Int { 0 }
      25 +                func encoding(file: Int) -> DetectedEncoding { DetectedEncoding(encoding: .utf8, source: .utf8) }
      26 +                func header(file: Int) -> FileHeaderInfo { FileHeaderInfo(path: "a.txt", status: "M", additions: 1, deletions: 1) }
      27 +                func threadView(_ id: ThreadID) -> AnyView { AnyView(EmptyView()) }
      28 +                func threadVersion(_ id: ThreadID) -> Int { 0 }
      29 +                func perform(_ action: DiffAction) {}
      30 +                func didScroll(topRow: Int) {}
      31 +            }
      32 +
      33 +            /// The table in an offscreen window.
      34 +            struct Shown {
      35 +                let window: NSWindow
      36 +                let host: NSHostingView<DiffTableView>
      37 +                let table: NSTableView
      38 +                let clip: NSClipView
      39 +
      40 +                @MainActor init(_ source: Source, width: CGFloat) throws {
      41 +                    host = NSHostingView(rootView: DiffTableView(source: source, version: 1, decorationsVersion: 0))
      42 +                    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
      43 +                                      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
      44 +                    window.isReleasedWhenClosed = false
      45 +                    window.contentView = host
      46 +                    host.layoutSubtreeIfNeeded()
      47 +                    table = try #require(Self.find(NSTableView.self, in: host))
      48 +                    clip = try #require(table.enclosingScrollView?.contentView)
      49 +                    layOut()
      50 +                }
      51 +
      52 +                @MainActor func resize(to width: CGFloat) {
      53 +                    window.setContentSize(NSSize(width: width, height: 400))
      54 +                    layOut()
      55 +                }
      56 +
      57 +                @MainActor func layOut() {
      58 +                    host.layoutSubtreeIfNeeded()
      59 +                    table.layoutSubtreeIfNeeded()
      60 +                    host.display()
      61 +                }
      62 +
      63 +                @MainActor var columnWidth: CGFloat { table.tableColumns[0].width }
      64 +
      65 +                /// The file header's SwiftUI view, in the clip view's coordinates.
      66 +                @MainActor func header() throws -> NSRect {
      67 +                    let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
      68 +                    layOut()
      69 +                    let v = try #require(Self.find(ViewportRowView.self, in: row))
      70 +                    let inner = try #require(v.subviews.first)
      71 +                    return inner.convert(inner.bounds, to: clip)
      72 +                }
      73 +
      74 +                @MainActor static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
      75 +                    if let v = view as? T { return v }
      76 +                    for s in view.subviews { if let v = find(type, in: s) { return v } }
      77 +                    return nil
      78 +                }
      79 +            }
      80 +
      81 +            @Test func theColumnFollowsTheWindowBothWays() throws {
      82 +                let shown = try Shown(try Source(line: "new"), width: 900)
      83 +                #expect(abs(shown.columnWidth - shown.clip.bounds.width) < 1)
      84 +                // One big step narrower, as when a side pane opens or the window is tiled.
      85 +                for width in [500.0, 700, 420, 419] {
      86 +                    shown.resize(to: width)
      87 +                    #expect(abs(shown.columnWidth - shown.clip.bounds.width) < 1,
      88 +                            "window \(width): column \(shown.columnWidth), visible \(shown.clip.bounds.width)")
      89 +                }
      90 +            }
      91 +
      92 +            @Test func splitViewFitsTheWindowAfterALongUnifiedLine() throws {
      93 +                let source = try Source(line: String(repeating: "x", count: 300))
      94 +                let shown = try Shown(source, width: 600)
      95 +                #expect(shown.columnWidth > 1500, "a long unified line scrolls sideways")
      96 +                source.show(.split)
      97 +                shown.host.rootView = DiffTableView(source: source, version: 2, decorationsVersion: 0)
      98 +                shown.layOut()
      99 +                #expect(abs(shown.columnWidth - shown.clip.bounds.width) < 1,
     100 +                        "column \(shown.columnWidth), visible \(shown.clip.bounds.width)")
     101 +            }
     102 +
     103 +            @Test func fileHeadersStayInViewBesideALongLine() throws {
     104 +                let shown = try Shown(try Source(line: String(repeating: "x", count: 300)), width: 600)
     105 +                #expect(shown.columnWidth > 1500)
     106 +                for x in [0.0, 350, 900] {
     107 +                    shown.clip.scroll(to: NSPoint(x: x, y: 0))
     108 +                    shown.table.enclosingScrollView?.reflectScrolledClipView(shown.clip)
     109 +                    let header = try shown.header(), seen = shown.clip.bounds
     110 +                    #expect(abs(header.minX - seen.minX) < 1 && abs(header.width - seen.width) < 1,
     111 +                            "scrolled \(x): header \(header), visible \(seen)")
     112 +                }
     113 +            }
     114 +
     115 +            @Test func aViewportRowStaysInsideItsRow() {
     116 +                let row = NSRect(x: 0, y: 0, width: 1000, height: 36)
     117 +                func seen(_ x: CGFloat, _ width: CGFloat) -> NSRect { NSRect(x: x, y: -50, width: width, height: 400) }
     118 +                #expect(ViewportRowView.frame(in: row, seen: nil) == row)
     119 +                #expect(ViewportRowView.frame(in: row, seen: seen(0, 1200)) == row)
     120 +                #expect(ViewportRowView.frame(in: row, seen: seen(200, 400)) == NSRect(x: 200, y: 0, width: 400, height: 36))
     121 +                // The scroll view bounces past both ends.
     122 +                #expect(ViewportRowView.frame(in: row, seen: seen(-80, 400)).minX == 0)
     123 +                #expect(ViewportRowView.frame(in: row, seen: seen(900, 400)).maxX == 1000)
     124 +            }
     125 +        }
~~~~

### VERSION.txt

~~~~text
Create(VERSION.txt)
  ⎿  Added 1 lines
       1 +        v0.0.2
~~~~

### ci/ui-test.sh

~~~~text
Update(ci/ui-test.sh)
  ⎿  Added 16 lines
      35          # ScreenshotUITests keeps each theme and layout's review data apart (M3-07).
      36          for d in light-unified light-split dark-unified dark-split; do mkdir -p "$work/data/screenshots-$d"; done
      37          sh ci/ui-fixture.sh "$work/repo"
      38 +        # One commit whose parents are missing, for the commit list's shortest case.
      39 +        git clone -q --depth 1 "file://$work/repo" "$work/shallow"
      40 +        # The app under test keeps its preferences where the user's own copy does. Start from none, so
      41 +        # a saved layout or window size can't change a test, and put the user's back at the end.
      42 +        domain=dev.zoxdiffdesk.app
      43 +        prefs="$work/preferences.plist"
      44 +        if defaults read "$domain" >/dev/null 2>&1; then
      45 +          defaults export "$domain" "$prefs"
      46 +          defaults delete "$domain"
      47 +        fi
      48 +        restore_preferences() {
      49 +          defaults delete "$domain" >/dev/null 2>&1 || true
      50 +          if [ -f "$prefs" ]; then defaults import "$domain" "$prefs"; fi
      51 +        }
      52 +        trap restore_preferences EXIT
      53          result="build/reports/ui-$(date +%s).xcresult"
      54          export TEST_RUNNER_ZDD_FIXTURE="$work/repo" TEST_RUNNER_ZDD_DATA="$work/data" \
      55 +               TEST_RUNNER_ZDD_SHALLOW_FIXTURE="$work/shallow" \
      56                 TEST_RUNNER_ZDD_SCREENSHOTS="$PWD/build/screenshots"
      57
      58          if [ "$mode" = run ]; then
~~~~

### docs/regression-checklist.md

~~~~text
Update(docs/regression-checklist.md)
  ⎿  Added 1 lines
      31          | R10 | First launch on a clean account: Gatekeeper, the repository trust prompt, the data folder. | Mac (with M3-15; needs the signed build) |
      32          | R11 | Liquid Glass on macOS 26: toolbar, sidebar and sheets look right and text stays readable. | Mac: compare with the R-26 screenshots |
      33          | R12 | Upgrade from the previous build keeps reviews and settings (database migrations). | CI: ReviewStore migration tests; Mac: with Sparkle (M3-02) |
      34 +        | R13 | The keyboard goes where it is needed: the commit list at launch, the search field with ⌥⌘F, a new comment's editor. The file tree keeps its width between commits, no column is cut off in the first window, and a one-commit list shows whole rows. | CI: `KeyboardFocusUITests`; found on macOS 27.2, which no CI leg runs yet |
      35
      36          ## Owner's pass on a real Mac
      37
~~~~

### project.yml

~~~~text
Update(project.yml)
  ⎿  Added 2 lines, removed 2 lines
      32                  CFBundleDisplayName: ZoxDiffDesk
      33                  CFBundleDevelopmentRegion: en
      34                  CFBundleLocalizations: [en, zh-Hans]
      35 -                CFBundleShortVersionString: "0.0.1"
      36 -                CFBundleVersion: "1"
      35 +                CFBundleShortVersionString: "0.0.2"
      36 +                CFBundleVersion: "2"
      37                  LSApplicationCategoryType: public.app-category.developer-tools
      38                  NSHumanReadableCopyright: ""
      39              settings:
~~~~
