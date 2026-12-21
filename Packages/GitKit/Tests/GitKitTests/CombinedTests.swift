import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// 1.1-03 (design plan §6.1): the combined diff of real merges.
@Suite(.timeLimit(.minutes(2)))
struct CombinedTests {
    /// A merge whose conflict in `f.txt` was resolved by hand, and a clean merge after it.
    @Test func mergesAgainstAllParents() async throws {
        let repo = try TestRepo()
        try repo.write("f.txt", "a\nb\nc\nd\ne\n")
        try repo.write("other.txt", "1\n")
        try repo.commit("base")
        let main = try repo.output(["rev-parse", "--abbrev-ref", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
        try repo.run(["checkout", "-q", "-b", "side"])
        try repo.write("f.txt", "a\nB2\nc\nd\ne\n")
        try repo.commit("side")
        try repo.run(["checkout", "-q", main])
        try repo.write("f.txt", "a\nB1\nc\nd\nE1\n")
        try repo.commit("main")
        // The merge stops at the conflict; the resolution keeps neither side's line 2.
        _ = try TestRepo.exec(repo.git, ["merge", "-q", "side"], cwd: repo.url)
        try repo.write("f.txt", "a\nB12\nc\nd\nE1\nnew\n")
        let merge = try repo.commit("merge")

        try repo.run(["checkout", "-q", "-b", "clean", main + "~1"])
        try repo.write("other.txt", "2\n")
        try repo.commit("clean side")
        try repo.run(["checkout", "-q", main])
        try repo.run(["merge", "-q", "--no-edit", "clean"])
        let clean = try repo.head()

        let b = try await backend(repo)
        let commits = try await b.log([clean], limit: 10)
        #expect(commits.filter(\.isMerge).count == 2)

        let files = try await b.combinedDiff(of: try #require(ObjectID(hex: merge)), options: DiffOptions())
        #expect(files.map { $0.newPath?.description } == ["f.txt"])
        let f = try #require(files.first)
        #expect(f.combinedParents == 2)
        let lines = f.hunks.flatMap(\.lines)
        let texts = lines.map { String(decoding: f.text(of: $0), as: UTF8.self) }
        let marks = lines.map { String(decoding: f.parentMarks(of: $0), as: UTF8.self) }
        #expect(texts == ["a", "B1", "B2", "B12", "c", "d", "e", "E1", "new"])
        #expect(marks == ["  ", "- ", " -", "++", "  ", "  ", " -", " +", "++"])
        #expect(lines.compactMap(\.newNumber) == [1, 2, 3, 4, 5, 6])

        // A clean merge changes nothing beyond its parents.
        #expect(try await b.combinedDiff(of: try #require(ObjectID(hex: clean)), options: DiffOptions()).isEmpty)
    }

    @Test func argumentsAreHardened() throws {
        let oid = try #require(ObjectID(hex: String(repeating: "a", count: 40)))
        var o = DiffOptions()
        o.ignoreWhitespace = true
        let a = CLIGitBackend.combinedArguments(oid, options: o)
        #expect(a.prefix(2) == ["diff-tree", "--cc"])
        #expect(a.contains("--no-ext-diff") && a.contains("--no-textconv") && a.contains("-w"))
        #expect(a.suffix(2) == [oid.hex, "--"])
    }
}
