@testable import AppFeature
import DiffCore
import Foundation
import RepoWatch
import Testing
import TestSupport

/// M2-09: history follows the repository on disk (US-10).
@MainActor
struct AutoRefreshTests {
    static func makeRepo() throws -> TestRepo {
        let repo = try TestRepo()
        for (i, name) in ["First", "Second", "Third"].enumerated() {
            try repo.write("a.txt", lines: 1...(10 + i))
            try repo.commit(name)
        }
        return repo
    }

    static func index(_ r: CommitReview, path: String) throws -> Int {
        guard let i = r.files.indices.first(where: { r.path($0) == path }) else { throw TestFailure("no file \(path)") }
        return i
    }

    @Test func testNewCommitKeepsTheSelectionAndTheDraft() async throws {
        let repo = try Self.makeRepo()
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let review = try await launch.select("Second")
        let selected = launch.model.selection
        let file = try Self.index(review, path: "a.txt")
        await review.handle(.comment(file: file, side: .new, lines: 11...11))
        let draft = try #require(review.drafts.keys.first)
        review.drafts[draft]?.text = "Half written"

        try repo.write("a.txt", lines: 1...20)
        try repo.commit("Fourth")
        await launch.model.repositoryChanged([.refsChanged])

        #expect(launch.model.commits.map(\.subject) == ["Fourth", "Third", "Second", "First"])
        #expect(launch.model.selection == selected)
        #expect(launch.model.review === review)
        #expect(review.drafts[draft]?.text == "Half written")
    }

    @Test func testAWorkingTreeChangeLeavesHistoryAlone() async throws {
        let repo = try Self.makeRepo()
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let review = launch.model.review
        try repo.commit("Fourth")
        await launch.model.repositoryChanged([.worktreeChanged])
        #expect(launch.model.commits.count == 3)
        #expect(launch.model.review === review)
    }

    @Test func testAResetAwayFromTheSelectionSelectsTheNewest() async throws {
        let repo = try Self.makeRepo()
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        _ = try await launch.select("Third")
        try repo.run(["reset", "-q", "--hard", "HEAD~1"])
        await launch.model.repositoryChanged([.headMoved, .refsChanged])
        #expect(launch.model.commits.map(\.subject) == ["Second", "First"])
        #expect(launch.model.review?.commit.subject == "Second")
    }

    @Test func testAnOpenRangeReviewOffersItsNewCommits() async throws {
        let repo = try Self.makeRepo()
        try repo.run(["checkout", "-q", "-b", "feature"])
        try repo.write("b.txt", lines: 1...5)
        try repo.commit("Feature")
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        await launch.model.openSession(base: "main", head: "feature")
        let first = try #require(launch.model.review)
        await first.loaded()
        #expect(!launch.model.sessionHasNewCommits)

        try repo.write("b.txt", lines: 1...9)
        try repo.commit("Feature 2")
        await launch.model.repositoryChanged([.refsChanged])
        #expect(launch.model.sessionHasNewCommits)
        #expect(launch.model.review === first)

        await launch.model.reloadSession()
        #expect(!launch.model.sessionHasNewCommits)
        #expect(launch.model.review?.commit.subject == "Feature 2")
    }

    /// US-10 with the real file watcher: a commit made outside the app is listed in 500 ms.
    /// CI fails only past twice the target, as agreed for performance gates. Beside the other
    /// suites it measured the runner's load (1.4 s once, 0.6 s another time), so CI runs it alone,
    /// as it does `FirstScreenTests`.
    @Test(.disabled(if: ProcessInfo.processInfo.environment["ZDD_TIMINGS"] == "alone", "run by itself in a later CI step"))
    func testACommitInTheTerminalIsListedQuickly() async throws {
        let repo = try Self.makeRepo()
        let launch = try Launch(env: try AppEnvironment(), watch: true)
        _ = try await launch.open(repo.url)
        let review = try await launch.select("Second")
        try await Task.sleep(for: .milliseconds(500))           // let the stream start

        // The 500 ms run from when the commit exists; how long git itself takes is not the app's.
        let clock = ContinuousClock()
        let before = clock.now
        try repo.write("a.txt", lines: 1...30)
        try repo.commit("From the terminal")
        let start = clock.now
        print("US-10: git took \(start - before) to make the commit")
        while launch.model.commits.first?.subject != "From the terminal", clock.now - start < .seconds(5) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let elapsed = clock.now - start
        print("US-10: new commit listed after \(elapsed)")
        #expect(launch.model.commits.first?.subject == "From the terminal")
        #expect(elapsed < .milliseconds(1000))
        #expect(launch.model.review === review)
    }
}
