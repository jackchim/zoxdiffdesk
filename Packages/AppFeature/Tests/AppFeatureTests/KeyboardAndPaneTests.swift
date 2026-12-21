import AppKit
@testable import AppFeature
import DiffUI
import Foundation
import Testing
import TestSupport

/// Where the keyboard goes when something opens, and the widths of the panes (v0.0.2).
/// `KeyboardReviewFlowUITests` checks the same in the real app.
@MainActor
struct KeyboardAndPaneTests {
    // MARK: Panes

    @Test func theFileTreeKeepsItsWidthAndGivesWayToTheDiff() {
        let tree = SidePaneLimits.fileTree
        #expect(tree.width(chosen: 0, available: 1200) == 260)       // nothing chosen yet
        #expect(tree.width(chosen: 320, available: 1200) == 320)
        #expect(tree.width(chosen: 900, available: 1200) == 480)
        #expect(tree.width(chosen: 50, available: 1200) == 180)
        // A narrow window: the diff keeps 400 points while the tree is above its minimum.
        #expect(tree.width(chosen: 320, available: 650) == 250)
        #expect(tree.width(chosen: 320, available: 300) == 180)
    }

    @Test func everyColumnFitsTheSmallestWindow() {
        let detail = WindowLayout.minimum.width - WindowLayout.sidebarWidth - WindowLayout.commitListWidth
        let tree = SidePaneLimits.fileTree
        #expect(detail - tree.width(chosen: 0, available: detail) >= tree.diffMinimum)
        #expect(WindowLayout.initial.width >= WindowLayout.minimum.width)
        #expect(WindowLayout.initial.height >= WindowLayout.minimum.height)
    }

    // MARK: Comment editors

    @Test func anOpenedCommentEditorAsksForTheKeyboardOnce() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...5); try repo.commit("One")
        try repo.write("a.txt", "line 1\nchanged\nline 3\nline 4\nline 5\n"); try repo.commit("Two")
        let env = try AppEnvironment()
        let review = try await Launch(env: env).open(repo.url)
        #expect(review.keyboardRequest == nil)

        await review.handle(.comment(file: 0, side: .new, lines: 2...2))
        let draft = try #require(review.drafts.keys.first)
        #expect(review.keyboardRequest == .draft(draft))
        review.keyboardTaken(by: .edit(7))                            // another editor's answer
        #expect(review.keyboardRequest == .draft(draft))
        review.keyboardTaken(by: .draft(draft))
        #expect(review.keyboardRequest == nil)

        // A second click on the line goes back to the draft already there.
        await review.handle(.comment(file: 0, side: .new, lines: 2...2))
        #expect(review.drafts.count == 1 && review.keyboardRequest == .draft(draft))
        review.keyboardTaken(by: .draft(draft))

        review.drafts[draft]?.text = "Why?"
        await review.submitDraft(draft)
        let thread = try #require(review.threads.first?.id)
        let comment = try #require(review.comments[thread]?.first)
        #expect(review.keyboardRequest == nil)
        review.setEditing(comment, true)
        #expect(review.keyboardRequest == .edit(try #require(comment.id)))
    }

    // MARK: The anchor

    /// An anchor behind the second of two text fields, a list and a text editor.
    @MainActor private struct Controls {
        let window: NSWindow
        let anchor = KeyboardAnchorView(frame: NSRect(x: 0, y: 100, width: 200, height: 24))
        let first = NSTextField(frame: NSRect(x: 0, y: 140, width: 200, height: 24))
        let second = NSTextField(frame: NSRect(x: 0, y: 100, width: 200, height: 24))
        let list = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        let text = NSTextView(frame: NSRect(x: 250, y: 0, width: 200, height: 80))

        init() {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200), styleMask: [.titled],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 200))
            window.contentView = content
            for v in [first, second, list, text, anchor] as [NSView] { content.addSubview(v) }
        }

        func settle() async throws { try await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func theAnchorPicksTheControlItCovers() throws {
        let c = Controls()
        #expect(c.anchor.control(c.anchor.target) === c.second)
        c.anchor.target = .list
        #expect(c.anchor.control(c.anchor.target) == nil)
        c.anchor.frame = c.list.frame
        #expect(c.anchor.control(c.anchor.target) === c.list)
        c.anchor.target = .textView
        #expect(c.anchor.control(c.anchor.target) == nil)
        c.anchor.frame = c.text.frame
        #expect(c.anchor.control(c.anchor.target) === c.text)
        #expect(c.anchor.hitTest(NSPoint(x: 300, y: 40)) == nil)
    }

    @Test func aRequestIsAnsweredOnceAndNotRepeatedByRedraws() async throws {
        let c = Controls()
        var taken = 0
        c.anchor.taken = { taken += 1 }
        try await c.settle()
        #expect(taken == 0, "nothing asked yet")
        c.anchor.request = 1
        try await c.settle()
        #expect(c.second.currentEditor() != nil && taken == 1)

        // The user moves on; the same request again must not pull the keyboard back.
        c.window.makeFirstResponder(c.first)
        c.anchor.request = 1
        c.anchor.viewDidMoveToWindow()
        try await c.settle()
        #expect(c.first.currentEditor() != nil && taken == 1)

        c.anchor.request = 2
        try await c.settle()
        #expect(c.second.currentEditor() != nil && taken == 2)

        // Asked, answered, cleared and asked again with the same value: a new request.
        c.anchor.request = nil
        c.window.makeFirstResponder(c.first)
        c.anchor.request = 2
        try await c.settle()
        #expect(c.second.currentEditor() != nil && taken == 3)
    }

    @Test func aControlThatAppearsLaterStillGetsTheKeyboard() async throws {
        let c = Controls()
        c.second.removeFromSuperview()
        c.anchor.request = 1
        try await c.settle()
        #expect(c.second.currentEditor() == nil)
        c.window.contentView?.addSubview(c.second)
        for _ in 0..<20 where c.second.currentEditor() == nil { try await c.settle() }
        #expect(c.second.currentEditor() != nil)
    }
}
