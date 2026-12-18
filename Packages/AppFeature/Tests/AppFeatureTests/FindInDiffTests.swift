@testable import AppFeature
import DiffCore
import Foundation
import Testing
import TestSupport

/// M2-13: find in diff reaches folded, viewed and held-back files (US-13).
@MainActor
struct FindInDiffTests {
    static func text(_ count: Int, needleAt: Int) -> String {
        (1...count).map { $0 == needleAt ? "a Needle here\n" : "line \($0)\n" }.joined()
    }

    static func index(_ r: CommitReview, path: String) throws -> Int {
        guard let i = r.files.indices.first(where: { r.path($0) == path }) else { throw TestFailure("no file \(path)") }
        return i
    }

    @Test func testFindVisitsEveryHitAndUnfoldsItsFile() async throws {
        let repo = try TestRepo()
        try repo.write("seed.txt", "seed\n"); try repo.commit("Seed")
        try repo.write("a.txt", Self.text(40, needleAt: 10))
        try repo.write("b.txt", Self.text(40, needleAt: 30))
        try repo.write("big.txt", Self.text(4_900, needleAt: 4_000))      // a 5000-line diff in all
        try repo.write("huge.txt", Self.text(6_000, needleAt: 5_500))     // held back until loaded
        try repo.commit("Add files")
        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(repo.url)
        let a = try Self.index(review, path: "a.txt"), b = try Self.index(review, path: "b.txt")
        let big = try Self.index(review, path: "big.txt"), huge = try Self.index(review, path: "huge.txt")
        await review.handle(.toggleViewed(file: b))                         // folded as viewed
        await review.handle(.toggleCollapsed(file: big))                    // folded by hand
        for f in [b, big, huge] {                                           // none of their lines is shown
            #expect(!review.rows.contains { if case .unified(let r) = $0 { r.file == f } else { false } })
        }

        review.showFindBar()
        #expect(review.findBarShown)
        await review.find("needle")
        #expect(review.findMatches.map(\.line.file) == [a, b, big, huge])
        #expect(review.findMatches.allSatisfy { $0.range == 2..<8 })

        // Find starts at the file in view (folding big.txt made it current) and wraps around.
        let order = [a, b, big, huge]
        let start = order.firstIndex { $0 >= (review.currentFile ?? 0) } ?? 0
        let expected = (0..<5).map { order[(start + $0) % 4] }
        var visited: [Int] = []
        for step in 0..<5 {
            if step > 0 { await review.findNext() }
            let i = try #require(review.findIndex)
            let m = review.findMatches[i]
            visited.append(m.line.file)
            let row = try #require(review.rows.firstIndex(of: .unified(m.line)), "hit \(i) not shown")
            #expect(review.scrollRequest?.row == row)
            #expect(review.decorations(for: m.line).currentFound == m.range)
            let line = review.files[m.line.file].hunks[m.line.hunk].lines[m.line.line]
            #expect(String(decoding: review.files[m.line.file].text(of: line), as: UTF8.self) == "a Needle here")
        }
        #expect(visited == expected)                                       // ⌘G wraps around

        await review.findNext(by: -1)
        #expect(review.findMatches[try #require(review.findIndex)].line.file == order[(start + 3) % 4])

        await review.find("not in this diff")
        #expect(review.findMatches.isEmpty && review.findIndex == nil)
        review.hideFindBar()
        #expect(!review.findBarShown && review.findQuery.isEmpty)
        #expect(review.decorations(for: LineRef(file: a, hunk: 0, line: 9)).found.isEmpty)
    }
}
