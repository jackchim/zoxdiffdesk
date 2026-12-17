import DiffCore
import Foundation
import GitKit
@testable import AppFeature
import ReviewStore
import Testing
import TestSupport

/// M2-03 and M2-11: range review sessions (US-12), viewed marks and comments after the head
/// branch moves, and the unresolved-comment summary.
@MainActor
@Suite(.serialized)
struct SessionReviewTests {
    /// Opens `base...head` and waits for its diff.
    static func session(_ launch: Launch, _ base: String, _ head: String) async throws -> CommitReview {
        await launch.model.openSession(base: base, head: head)
        if let e = launch.model.errorMessage { throw TestFailure(e) }
        guard let r = launch.model.review, r.session != nil else { throw TestFailure("no session opened") }
        await r.loaded()
        if let e = r.errorMessage { throw TestFailure(e) }
        return r
    }

    static func index(_ r: CommitReview, path: String) throws -> Int {
        guard let i = r.files.indices.first(where: { r.path($0) == path }) else { throw TestFailure("no file \(path)") }
        return i
    }

    /// `git diff --numstat` as path → (added, deleted).
    static func numstat(_ repo: TestRepo, _ range: String) throws -> [String: [Int]] {
        var out: [String: [Int]] = [:]
        for line in try repo.output(["diff", "--numstat", "--no-renames", range]).split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { continue }
            out[parts[2]] = [Int(parts[0]) ?? -1, Int(parts[1]) ?? -1]
        }
        return out
    }

    /// main with one later commit of its own; feature with three commits.
    static func branches() throws -> TestRepo {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...60)
        try repo.write("shared.txt", "base\n")
        try repo.commit("Base")
        try repo.run(["checkout", "-q", "-b", "feature"])
        try repo.write("a.txt", (1...60).map { $0 == 42 ? "forty-two\n" : "line \($0)\n" }.joined())
        try repo.commit("Feature 1")
        try repo.write("f.txt", "one\n"); try repo.commit("Feature 2")
        try repo.write("g.txt", "two\n"); try repo.commit("Feature 3")
        try repo.run(["checkout", "-q", "main"])
        try repo.write("shared.txt", "main only\n"); try repo.write("m.txt", "main\n")
        try repo.commit("Main 1")
        return repo
    }

    // MARK: US-12

    @Test func testUS12_rangeSessionMatchesThreeDotDiff() async throws {
        let repo = try Self.branches()
        let env = try AppEnvironment()
        let launch = try Launch(env: env)
        _ = try await launch.open(repo.url)
        #expect(launch.model.refNames.contains("main") && launch.model.refNames.contains("feature"))

        let review = try await Self.session(launch, "main", "feature")
        let expected = try Self.numstat(repo, "main...feature")
        #expect(Set(expected.keys) == ["a.txt", "f.txt", "g.txt"])     // nothing that only main changed
        let shown = Dictionary(uniqueKeysWithValues: review.files.indices.map { (review.path($0), [review.files[$0].additions, review.files[$0].deletions]) })
        #expect(shown == expected)
        let mergeBase = try repo.output(["merge-base", "main", "feature"]).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(review.parent?.hex == mergeBase)
        let featureTip = try repo.output(["rev-parse", "feature"]).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(review.commit.oid.hex == featureTip)
        #expect(launch.model.activeSession?.title == "main...feature")
        #expect(launch.model.selection == nil)

        await review.setStatus(.inProgress)
        #expect(launch.model.sessions.first?.status == .inProgress)

        // The session is kept and found again by its ref names.
        let again = try Launch(env: env)
        _ = try await again.open(repo.url)
        let saved = try #require(again.model.sessions.first)
        #expect(again.model.sessions.count == 1 && saved.title == "main...feature" && saved.status == .inProgress)
        await again.model.open(session: saved)
        let reopened = try #require(again.model.review)
        await reopened.loaded()
        #expect(reopened.status == .inProgress)
        #expect(again.model.sessions.count == 1)
        #expect(again.model.sessionHeadMoved == false)

        // Picking a commit leaves the session.
        again.model.selection = again.model.commits.first?.oid
        #expect(again.model.activeSession == nil)
        #expect(again.model.review?.session == nil)
    }

    @Test func testUS12_unrelatedHistoriesAreReported() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n"); try repo.commit("A")
        try repo.run(["checkout", "-q", "--orphan", "other"])
        try repo.write("b.txt", "b\n"); try repo.commit("B")
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        await launch.model.openSession(base: "main", head: "other")
        #expect(launch.model.errorMessage != nil)
        #expect(launch.model.activeSession == nil)
    }

    // MARK: Head moves (§5.6, §5.7)

    @Test func testViewedMarksFollowBlobsAfterHeadMoves() async throws {
        let repo = try Self.branches()
        let env = try AppEnvironment()
        let launch = try Launch(env: env)
        _ = try await launch.open(repo.url)
        let review = try await Self.session(launch, "main", "feature")
        await review.handle(.toggleViewed(file: try Self.index(review, path: "f.txt")))
        await review.handle(.toggleViewed(file: try Self.index(review, path: "g.txt")))
        #expect(review.progress.viewed == 2 && review.progress.total == 3)

        try repo.run(["checkout", "-q", "feature"])
        try repo.write("f.txt", "one\nmore\n"); try repo.commit("Feature 4")

        let later = try Launch(env: env)
        _ = try await later.open(repo.url)
        let moved = try await Self.session(later, "main", "feature")
        #expect(later.model.sessionHeadMoved)
        #expect(!moved.isViewed(try Self.index(moved, path: "f.txt")))   // changed since marked
        #expect(moved.isViewed(try Self.index(moved, path: "g.txt")))    // same blob
        #expect(moved.progress.viewed == 1 && moved.progress.total == 3)
    }

    @Test func testCommentsMoveWithTheirLinesOrBecomeOutdated() async throws {
        let repo = try Self.branches()
        let env = try AppEnvironment()
        let launch = try Launch(env: env)
        _ = try await launch.open(repo.url)
        let review = try await Self.session(launch, "main", "feature")
        let a = try Self.index(review, path: "a.txt")
        await review.handle(.comment(file: a, side: .new, lines: 42...42))
        let draft = try #require(review.drafts.keys.first)
        review.drafts[draft]?.text = "Why forty-two?"
        await review.submitDraft(draft)
        let id = try #require(review.threads.first?.id)
        #expect(review.threads.first?.sessionId == launch.model.activeSession?.id)
        #expect(review.unresolvedThreads.map(\.id) == [id])
        #expect(review.firstComment(id)?.bodyMd == "Why forty-two?")

        // Three lines are added above: the comment follows its line to 45.
        try repo.run(["checkout", "-q", "feature"])
        let lines = (1...60).map { $0 == 42 ? "forty-two\n" : "line \($0)\n" }
        try repo.write("a.txt", (["new 1\n", "new 2\n", "new 3\n"] + lines).joined())
        try repo.commit("Feature 4")
        let second = try Launch(env: env)
        _ = try await second.open(repo.url)
        let moved = try await Self.session(second, "main", "feature")
        let t = try #require(moved.thread(id))
        #expect(moved.anchorLine(t) == 45)
        #expect(!moved.isOutdated(id))
        let row = try #require(moved.rows.firstIndex(of: .thread(id)))
        guard case .unified(let ref) = moved.rows[row - 1] else { throw TestFailure("thread not under a line") }
        let fa = try Self.index(moved, path: "a.txt")
        #expect(moved.files[fa].hunks[ref.hunk].lines[ref.line].newNumber == 45)

        // The line itself changes: the comment is outdated, kept in the summary, not in the diff.
        var changed = ["new 1\n", "new 2\n", "new 3\n"] + lines
        changed[44] = "forty-three\n"
        try repo.write("a.txt", changed.joined())
        try repo.commit("Feature 5")
        let third = try Launch(env: env)
        _ = try await third.open(repo.url)
        let outdated = try await Self.session(third, "main", "feature")
        #expect(outdated.isOutdated(id))
        #expect(!outdated.rows.contains(.thread(id)))
        #expect(outdated.unresolvedThreads.map(\.id) == [id])

        // Resolving takes it off the summary.
        await outdated.setResolved(true, thread: id)
        #expect(outdated.unresolvedThreads.isEmpty)
    }

    // MARK: M2-11

    @Test func testSummaryClickScrollsToTheComment() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...400); try repo.write("b.txt", lines: 1...400)
        try repo.commit("Base")
        try repo.run(["checkout", "-q", "-b", "feature"])
        try repo.write("a.txt", (1...400).map { $0 == 10 ? "ten\n" : "line \($0)\n" }.joined())
        try repo.write("b.txt", (1...400).map { $0 == 300 ? "three hundred\n" : "line \($0)\n" }.joined())
        try repo.commit("Feature")
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let review = try await Self.session(launch, "main", "feature")
        let b = try Self.index(review, path: "b.txt")
        await review.handle(.comment(file: b, side: .new, lines: 300...300))
        let draft = try #require(review.drafts.keys.first)
        review.drafts[draft]?.text = "Check this"
        await review.submitDraft(draft)
        let id = try #require(review.threads.first?.id)

        await review.handle(.toggleViewed(file: b))              // folded away
        #expect(!review.rows.contains(.thread(id)))
        review.scroll(toThread: id)
        let row = try #require(review.rows.firstIndex(of: .thread(id)))
        #expect(review.scrollRequest?.row == row)
        #expect(review.currentFile == b)
    }
}
