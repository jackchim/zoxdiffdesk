@testable import AppFeature
import DiffCore
import Foundation
import GitKit
import Testing
import TestSupport

/// M2-10: the uncommitted-changes view and its staging (US-11).
@MainActor
struct WorkingTreeTests {
    /// `git status` as path → the two status letters.
    static func status(_ repo: TestRepo) throws -> [String: String] {
        let out = try repo.run(["status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all"])
        var map: [String: String] = [:]
        for record in out.split(separator: 0) {
            let s = String(decoding: record, as: UTF8.self)
            map[String(s.dropFirst(3))] = String(s.prefix(2))
        }
        return map
    }

    static func makeRepo() throws -> TestRepo {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...10)
        try repo.write("b.txt", lines: 1...10)
        try repo.commit("First")
        return repo
    }

    static func open(_ repo: TestRepo) async throws -> (Launch, WorkingTreeReview) {
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        await launch.model.showWorkingTree()
        let wt = try #require(launch.model.workingTree)
        if let p = wt.problem { throw TestFailure(p.message) }
        return (launch, wt)
    }

    static func paths(_ wt: WorkingTreeReview, _ group: WorkingTreeReview.Group) -> [String] {
        wt.entries(in: group).map(\.path)
    }

    /// US-11 acceptance: an unstaged modified file, staged from the view, moves to the staged
    /// group, and `git status` shows it as staged.
    @Test func testStagingAFileMovesItToStaged() async throws {
        let repo = try Self.makeRepo()
        try repo.write("a.txt", lines: 1...12)
        let (_, wt) = try await Self.open(repo)
        #expect(Self.paths(wt, .unstaged) == ["a.txt"])
        #expect(Self.paths(wt, .staged).isEmpty)
        #expect(wt.canStage)
        let id = try #require(wt.unstaged.first?.id)
        wt.selection = id
        #expect(wt.files.count == 1 && wt.rows.count > 0)

        await wt.toggleStaged(id)

        #expect(wt.actionProblem == nil)
        #expect(Self.paths(wt, .staged) == ["a.txt"])
        #expect(Self.paths(wt, .unstaged).isEmpty)
        #expect(try Self.status(repo)["a.txt"] == "M ")
        // The diff on screen follows the file to its new group.
        #expect(wt.entry(wt.selection)?.group == .staged)
        #expect(wt.files.first?.additions == 2)
    }

    @Test func testUnstagingAndUntrackedFiles() async throws {
        let repo = try Self.makeRepo()
        try repo.write("new.txt", "hello\n")
        try repo.write("b.txt", lines: 1...11)
        try repo.run(["add", "b.txt"])
        let (_, wt) = try await Self.open(repo)
        #expect(Self.paths(wt, .staged) == ["b.txt"])
        #expect(Self.paths(wt, .untracked) == ["new.txt"])

        await wt.toggleStaged(try #require(wt.untracked.first?.id))
        #expect(try Self.status(repo)["new.txt"] == "A ")
        #expect(Self.paths(wt, .staged) == ["b.txt", "new.txt"])
        #expect(Self.paths(wt, .untracked).isEmpty)

        await wt.toggleStaged(try #require(wt.staged.first { $0.path == "b.txt" }?.id))
        #expect(try Self.status(repo)["b.txt"] == " M")
        #expect(Self.paths(wt, .unstaged) == ["b.txt"])

        // A staged new file goes back to untracked.
        await wt.toggleStaged(try #require(wt.staged.first { $0.path == "new.txt" }?.id))
        #expect(try Self.status(repo)["new.txt"] == "??")
        #expect(Self.paths(wt, .untracked) == ["new.txt"])
        #expect(wt.entry(wt.selection)?.path == "new.txt")
    }

    /// A file edited after it was shown is not staged; the view says so and shows it again.
    @Test func testAFileChangedSinceShownIsNotStaged() async throws {
        let repo = try Self.makeRepo()
        try repo.write("a.txt", lines: 1...12)
        let (_, wt) = try await Self.open(repo)
        let id = try #require(wt.unstaged.first?.id)
        try repo.write("a.txt", lines: 1...15)

        await wt.toggleStaged(id)

        #expect(wt.actionProblem?.code == "stage.changedSinceShown")
        #expect(try Self.status(repo)["a.txt"] == " M")
        #expect(wt.unstaged.first?.additions == 5)
    }

    /// The view reloads when the index or the working tree changes on disk, and choosing a
    /// commit goes back to it.
    @Test func testFollowsChangesAndClosesForACommit() async throws {
        let repo = try Self.makeRepo()
        let (launch, wt) = try await Self.open(repo)
        #expect(wt.entries.isEmpty)
        #expect(launch.model.review == nil)

        try repo.write("b.txt", lines: 1...11)
        await launch.model.repositoryChanged([.worktreeChanged])
        #expect(Self.paths(wt, .unstaged) == ["b.txt"])
        try repo.run(["add", "b.txt"])
        await launch.model.repositoryChanged([.indexChanged])
        #expect(Self.paths(wt, .staged) == ["b.txt"])
        // A commit made in the terminal empties the view and is listed, without leaving it.
        try repo.commit("Second")
        await launch.model.repositoryChanged([.refsChanged, .indexChanged])
        #expect(wt.entries.isEmpty)
        #expect(launch.model.commits.map(\.subject) == ["Second", "First"])
        #expect(launch.model.workingTree === wt)

        launch.model.selection = launch.model.commits.first?.oid
        #expect(launch.model.workingTree == nil)
        #expect(launch.model.review != nil)
    }

    /// Before the first commit everything staged is shown as added, and can be unstaged.
    @Test func testARepositoryWithoutCommits() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n")
        try repo.run(["add", "a.txt"])
        let launch = try Launch(env: try AppEnvironment())
        await launch.model.open(repo.url)
        await launch.model.showWorkingTree()
        let wt = try #require(launch.model.workingTree)
        #expect(wt.problem == nil)
        #expect(Self.paths(wt, .staged) == ["a.txt"])
        await wt.toggleStaged(try #require(wt.staged.first?.id))
        #expect(try Self.status(repo)["a.txt"] == "??")
        #expect(Self.paths(wt, .untracked) == ["a.txt"])
    }

    /// A merge conflict is listed but not staged.
    @Test func testConflictsAreListedNotStaged() async throws {
        let repo = try Self.makeRepo()
        try repo.run(["checkout", "-q", "-b", "other"])
        try repo.write("a.txt", "theirs\n")
        try repo.commit("Theirs")
        try repo.run(["checkout", "-q", "main"])
        try repo.write("a.txt", "ours\n")
        try repo.commit("Ours")
        _ = try? repo.run(["merge", "-q", "other"])
        let (_, wt) = try await Self.open(repo)
        let conflict = try #require(wt.unstaged.first { $0.path == "a.txt" })
        #expect(conflict.isConflict)
        await wt.toggleStaged(conflict.id)
        #expect(wt.actionProblem?.code == "stage.unmerged")
        #expect(try Self.status(repo)["a.txt"] == "UU")
    }
}
