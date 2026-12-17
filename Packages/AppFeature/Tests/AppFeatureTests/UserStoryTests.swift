import DiffCore
import Foundation
import GitKit
@testable import AppFeature
import ReviewStore
import Testing
import TestSupport

/// M1-28: every M-level user story (design plan §2, US-01 to US-09) as an automated test.
/// Each test follows the story's Given/When/Then; "relaunch" is a new model on the same
/// database, recent list and preferences.
@MainActor
@Suite(.serialized)
struct UserStoryTests {
    // MARK: Helpers

    static func newNumbers(_ r: CommitReview, file: Int) -> [Int] {
        r.rows.compactMap { row in
            guard case .unified(let ref) = row, ref.file == file else { return nil }
            return r.files[file].hunks[ref.hunk].lines[ref.line].newNumber
        }
    }

    static func text(_ r: CommitReview, file: Int, newLine: Int) -> String? {
        for h in r.files[file].hunks {
            for l in h.lines where l.newNumber == newLine && l.kind != .deletion {
                return String(decoding: r.files[file].text(of: l), as: UTF8.self)
            }
        }
        return nil
    }

    static func index(_ r: CommitReview, path: String) throws -> Int {
        guard let i = r.files.indices.first(where: { r.path($0) == path }) else { throw TestFailure("no file \(path)") }
        return i
    }

    static func same(_ a: URL, _ b: URL) -> Bool {
        a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path
    }

    // MARK: US-01

    @Test func testUS01_droppedRepositoryListsCommitsAndIsFirstAfterRelaunch() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "one\n"); try repo.commit("First")
        try repo.write("a.txt", "two\n"); try repo.commit("Second")
        let env = try AppEnvironment()

        let first = try Launch(env: env)
        _ = try await first.open(repo.url)
        #expect(first.model.commits.map(\.subject) == ["Second", "First"])

        let again = try Launch(env: env)
        let top = try #require(again.model.recents.items.first)
        #expect(Self.same(URL(fileURLWithPath: top.path), repo.url))
        await again.model.restoreLast()                       // M1-10: reopened at launch
        #expect(again.model.commits.count == 2)
    }

    @Test func testUS01_plainFolderIsNotARepository() async throws {
        let env = try AppEnvironment()
        let folder = env.directory.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let launch = try Launch(env: env)
        await launch.model.open(folder)
        #expect(launch.model.errorMessage != nil)
        #expect(launch.model.repository == nil)
        #expect(launch.model.recents.items.isEmpty)
        #expect(try Launch(env: env).model.recents.items.isEmpty)
    }

    // MARK: US-02

    @Test func testUS02_rangeListsOnlyFeatureCommits() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "base\n"); try repo.commit("Base")
        try repo.run(["checkout", "-q", "-b", "feature"])
        try repo.write("f.txt", "1\n"); try repo.commit("Feature 1")
        try repo.write("f.txt", "2\n"); try repo.commit("Feature 2")
        try repo.run(["checkout", "-q", "main"])
        try repo.write("m.txt", "1\n"); try repo.commit("Main 1")
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)

        await launch.model.show(revision: "main..feature")
        let expected = try repo.output(["log", "--format=%s", "main..feature"]).split(separator: "\n").map(String.init)
        #expect(launch.model.commits.map(\.subject) == expected)
        #expect(expected == ["Feature 2", "Feature 1"])
    }

    // MARK: US-03

    @Test func testUS03_fileTreeMatchesDiffStat() async throws {
        let repo = try TestRepo()
        try repo.write("old.txt", lines: 1...20)
        try repo.write("gone.txt", "bye\n")
        try repo.write("mod.txt", "a\nb\nc\n")
        try repo.commit("Before")
        try repo.move("old.txt", to: "dir/new.txt")
        try repo.write("dir/new.txt", (1...20).map { $0 == 5 ? "five\n" : "line \($0)\n" }.joined())
        try repo.remove("gone.txt")
        try repo.write("mod.txt", "a\nB\nc\nd\n")
        try repo.write("added.txt", "x\ny\n")
        try repo.commit("Mixed")
        let review = try await Launch(env: try AppEnvironment()).open(repo.url)

        var expected: [String: String] = [:]
        let status = try repo.output(["diff", "--name-status", "-M", "HEAD~1", "HEAD"]).split(separator: "\n")
        let numstat = try repo.output(["diff", "--numstat", "-M", "HEAD~1", "HEAD"]).split(separator: "\n")
        for (s, n) in zip(status, numstat) {
            let sp = s.split(separator: "\t").map(String.init)
            let np = n.split(separator: "\t").map(String.init)
            expected[sp.last ?? ""] = "\(sp[0].prefix(1)) +\(np[0]) -\(np[1])"
        }
        var actual: [String: String] = [:]
        for leaf in review.tree.leaves {
            actual[leaf.path] = "\(leaf.status.map(String.init) ?? "?") +\(leaf.additions) -\(leaf.deletions)"
        }
        #expect(actual == expected)
        #expect(Set(actual.values.map { String($0.prefix(1)) }) == ["A", "D", "M", "R"])
    }

    // MARK: US-04 (M1-14)

    @Test func testUS04_splitViewIsRememberedAndSwitchingDoesNotCallGit() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...10); try repo.commit("One")
        try repo.write("a.txt", (1...10).map { $0 == 4 ? "four\n" : "line \($0)\n" }.joined()); try repo.commit("Two")
        let env = try AppEnvironment()
        let launch = try Launch(env: env)
        let review = try await launch.open(repo.url)
        #expect(launch.model.layout == .unified)
        #expect(review.rows.contains { if case .unified = $0 { true } else { false } })

        let calls = launch.counter.total
        launch.model.layout = .split
        #expect(review.rows.contains { if case .split = $0 { true } else { false } })
        #expect(!review.rows.contains { if case .unified = $0 { true } else { false } })
        launch.model.layout = .unified
        launch.model.layout = .split
        #expect(launch.counter.total == calls)
        #expect(review.diffCalls == 1)

        #expect(try Launch(env: env).model.layout == .split)
    }

    // MARK: US-05 (M1-17)

    @Test func testUS05_changedWordIsEmphasisedAndLineIsHighlighted() async throws {
        let repo = try TestRepo()
        try repo.write("main.swift", "let greeting = \"hi\"\nlet answer = 41\nprint(answer)\n"); try repo.commit("One")
        try repo.write("main.swift", "let greeting = \"hi\"\nlet answer = 42\nprint(answer)\n"); try repo.commit("Two")
        let review = try await Launch(env: try AppEnvironment()).open(repo.url)
        let hunk = try #require(review.files.first?.hunks.first)
        let added = try #require(hunk.lines.firstIndex { $0.kind == .addition })
        let ref = LineRef(file: 0, hunk: 0, line: added)

        var deco = review.decorations(for: ref)
        for _ in 0..<200 where deco.syntax.isEmpty || deco.emphasis.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
            deco = review.decorations(for: ref)
        }
        let text = Array(review.files[0].text(of: hunk.lines[added]))
        #expect(deco.emphasis.map { String(decoding: text[$0], as: UTF8.self) } == ["42"])
        #expect(deco.syntax.contains { $0.token == .keyword })
        let context = try #require(hunk.lines.firstIndex { $0.kind == .context })
        #expect(review.decorations(for: LineRef(file: 0, hunk: 0, line: context)).emphasis.isEmpty)
    }

    // MARK: US-06 (M1-18)

    @Test func testUS06_showTwentyThenAllKeepsLineNumbersContinuous() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...100); try repo.commit("One")
        try repo.write("a.txt", (1...100).map { $0 == 10 || $0 == 67 ? "changed \($0)\n" : "line \($0)\n" }.joined())
        try repo.commit("Two")
        let review = try await Launch(env: try AppEnvironment()).open(repo.url)
        let gap = try #require(review.rows.compactMap { row -> LineGap? in
            if case .expander(_, let g) = row, g.beforeHunk == 1 { g } else { nil }
        }.first)
        #expect(gap.count == 50)

        await review.handle(.expand(file: 0, gap: gap, direction: .down))
        var numbers = Self.newNumbers(review, file: 0)
        #expect(numbers.prefix(27) == ArraySlice(7...33))              // hunk 7–13 plus 20 lines
        let left = try #require(DisplayRowBuilder().gaps(in: review.files[0]).first { $0.beforeHunk == 1 })
        #expect(left.count == 30)

        await review.handle(.expand(file: 0, gap: left, direction: .all))
        numbers = Self.newNumbers(review, file: 0)
        #expect(numbers == Array(7...70))
        for n in 14...63 { #expect(Self.text(review, file: 0, newLine: n) == "line \(n)") }
    }

    // MARK: US-07 (M1-15)

    @Test func testUS07_commentSurvivesRelaunch() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...60); try repo.commit("One")
        try repo.write("a.txt", (1...60).map { $0 == 42 ? "forty-two\n" : "line \($0)\n" }.joined()); try repo.commit("Two")
        let env = try AppEnvironment()
        let review = try await Launch(env: env).open(repo.url)
        #expect(review.threads.isEmpty)

        await review.handle(.comment(file: 0, side: .new, lines: 42...42))
        let draft = try #require(review.drafts.keys.first)
        #expect(review.rows.contains(.thread(draft)))
        review.drafts[draft]?.text = "Is **42** right?"
        await review.submitDraft(draft)
        let thread = try #require(review.threads.first?.id)
        let comment = try #require(review.comments[thread]?.first)
        review.setEditing(comment, true)
        let commentID = try #require(comment.id)
        review.edits[commentID] = "Is 42 right? Checked."
        await review.saveEdit(comment)
        await review.setResolved(true, thread: thread)

        let after = try await Launch(env: env).open(repo.url)
        let saved = try #require(after.threads.first)
        #expect(after.threads.count == 1)
        #expect(saved.lineStart == 42 && saved.lineEnd == 42 && saved.side == .new && saved.path == "a.txt")
        #expect(saved.resolved)
        let savedID = try #require(saved.id)
        #expect(after.comments[savedID]?.map(\.bodyMd) == ["Is 42 right? Checked."])
        #expect(after.comments[savedID]?.first?.editedAt != nil)
        // Still shown under line 42.
        let row = try #require(after.rows.firstIndex(of: .thread(savedID)))
        guard case .unified(let ref) = after.rows[row - 1] else { throw TestFailure("thread not under a line") }
        #expect(after.files[0].hunks[ref.hunk].lines[ref.line].newNumber == 42)
    }

    // MARK: US-08 (M1-16)

    @Test func testUS08_viewedFilesCollapseAndProgressSurvivesRelaunch() async throws {
        let repo = try TestRepo()
        for i in 1...5 { try repo.write("f\(i).txt", "a\n") }
        try repo.commit("One")
        for i in 1...5 { try repo.write("f\(i).txt", "b\n") }
        try repo.commit("Five files")
        let env = try AppEnvironment()
        let review = try await Launch(env: env).open(repo.url)
        #expect(review.progress.viewed == 0 && review.progress.total == 5)

        let two = try Self.index(review, path: "f2.txt"), four = try Self.index(review, path: "f4.txt")
        await review.handle(.toggleViewed(file: two))
        await review.handle(.toggleViewed(file: four))
        #expect(review.progress.viewed == 2 && review.progress.total == 5)
        #expect(review.rows.contains(.placeholder(file: two, reason: .viewed)))
        #expect(review.rows.contains(.placeholder(file: four, reason: .viewed)))

        let after = try await Launch(env: env).open(repo.url)
        #expect(after.progress.viewed == 2 && after.progress.total == 5)
        #expect(after.rows.filter { if case .placeholder(_, .viewed) = $0 { true } else { false } }.count == 2)
        #expect(after.isViewed(try Self.index(after, path: "f2.txt")))
    }

    // MARK: US-09 (M1-16)

    @Test func testUS09_statusBadgeUpdatesAndFilterFindsCommit() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n"); try repo.commit("One")
        try repo.write("a.txt", "2\n"); try repo.commit("Two")
        let env = try AppEnvironment()
        let launch = try Launch(env: env)
        let review = try await launch.open(repo.url)
        let oid = review.commit.oid
        #expect(launch.model.status(of: review.commit) == .unreviewed)

        await review.setStatus(.changesRequested)
        #expect(launch.model.status(of: review.commit) == .changesRequested)
        launch.model.statusFilter = .changesRequested
        #expect(launch.model.visibleCommits.map(\.oid) == [oid])
        launch.model.statusFilter = .unreviewed
        #expect(launch.model.visibleCommits.map(\.subject) == ["One"])

        let again = try Launch(env: env)
        _ = try await again.open(repo.url)
        again.model.statusFilter = .changesRequested
        #expect(again.model.visibleCommits.map(\.oid) == [oid])
    }
}
