@testable import AppFeature
import DiffCore
import Foundation
import Testing
import TestSupport

/// 1.1-03: a merge can be compared with all of its parents; the view is read-only.
@MainActor
struct CombinedReviewTests {
    @Test func mergeShowsTheResolvedConflict() async throws {
        let repo = try TestRepo()
        try repo.write("f.txt", "a\nb\nc\n")
        try repo.write("g.txt", "1\n")
        try repo.commit("Base")
        let main = try repo.output(["rev-parse", "--abbrev-ref", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
        try repo.run(["checkout", "-q", "-b", "side"])
        try repo.write("f.txt", "a\nside\nc\n")
        try repo.write("g.txt", "2\n")
        try repo.commit("Side")
        try repo.run(["checkout", "-q", main])
        try repo.write("f.txt", "a\nmain\nc\n")
        try repo.commit("Main")
        _ = try TestRepo.exec(repo.git, ["merge", "-q", "side"], cwd: repo.url)
        try repo.write("f.txt", "a\nboth\nc\n")
        try repo.commit("Merge side")

        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(repo.url)
        #expect(review.commit.subject == "Merge side")
        #expect(review.canShowCombined)
        // The first-parent diff is what opens: g.txt came from the side branch.
        #expect(review.files.compactMap { $0.newPath?.description }.sorted() == ["f.txt", "g.txt"])

        review.showCombined = true
        let combined = try #require(review.combined)
        await combined.loaded()
        #expect(combined.problem == nil)
        // Only the hand-resolved file: g.txt matches the side parent exactly.
        #expect(combined.files.compactMap { $0.newPath?.description } == ["f.txt"])
        let lines = combined.files[0].hunks.flatMap(\.lines)
        #expect(lines.map { String(decoding: combined.files[0].parentMarks(of: $0), as: UTF8.self) }
                == ["  ", "- ", " -", "++", "  "])
        #expect(!combined.rows.contains { if case .expander = $0 { true } else { false } })
        #expect(combined.header(file: 0).path == "f.txt")

        // Comments and viewed marks do nothing here; folding does.
        let rows = combined.rows
        combined.handle(.comment(file: 0, side: .new, lines: 2...2))
        combined.handle(.toggleViewed(file: 0))
        #expect(combined.rows == rows)
        combined.handle(.toggleCollapsed(file: 0))
        #expect(combined.rows.contains(.placeholder(file: 0, reason: .collapsed)))
        #expect(review.threads.isEmpty && review.progress.viewed == 0)

        // Switching back keeps the loaded combined diff for next time.
        review.showCombined = false
        #expect(review.combined === combined)

        let base = try await launch.select("Main")
        #expect(!base.canShowCombined)
    }
}
