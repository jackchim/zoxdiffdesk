@testable import AppFeature
import DiffCore
import Foundation
import Testing
import TestSupport

/// 1.1-04 (US-18): a comment's suggestion becomes a patch that `git apply` takes.
@MainActor
struct SuggestionReviewTests {
    @Test func suggestionCopiesAsAPatch() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...20); try repo.commit("One")
        try repo.write("a.txt", (1...20).map { $0 == 10 ? "ten\n" : "line \($0)\n" }.joined()); try repo.commit("Two")
        let env = try AppEnvironment()
        let review = try await Launch(env: env).open(repo.url)

        await review.handle(.comment(file: 0, side: .new, lines: 10...11))
        let draft = try #require(review.drafts.keys.first)
        let first = try #require(review.drafts[draft])
        #expect(review.canSuggest(first))
        review.drafts[draft]?.text = "Spell it out:"
        await review.insertSuggestion(draft)
        #expect(review.drafts[draft]?.text == "Spell it out:\n```suggestion\nten\nline 11\n```\n")
        review.drafts[draft]?.text = "Spell it out:\n```suggestion\nTEN\nline 11\n```\n"
        await review.submitDraft(draft)

        let thread = try #require(review.threads.first?.id)
        let comment = try #require(review.comments[thread]?.first)
        let patch = try await review.suggestionPatch(thread: thread, comment: comment).get()
        // The commented lines are replaced as a block, the way GitHub applies a suggestion.
        #expect(patch.contains("@@ -7,8 +7,8 @@\n line 7\n line 8\n line 9\n-ten\n-line 11\n+TEN\n+line 11\n line 12\n"))

        let file = repo.url.deletingLastPathComponent().appendingPathComponent("s.patch")
        try Data(patch.utf8).write(to: file)
        try repo.run(["apply", "--check", file.path])
        try repo.run(["apply", file.path])
        let after = String(decoding: try Data(contentsOf: repo.file("a.txt")), as: UTF8.self)
        #expect(after == (1...20).map { $0 == 10 ? "TEN\n" : "line \($0)\n" }.joined())
    }

    @Test func problemsAreReported() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "x\ny\n"); try repo.commit("One")
        try repo.write("a.txt", "x\nz\n"); try repo.commit("Two")
        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(repo.url)

        // A comment on the old side, and one whose suggestion is the line as it is.
        await review.handle(.comment(file: 0, side: .old, lines: 2...2))
        await review.handle(.comment(file: 0, side: .new, lines: 2...2))
        let drafts = review.drafts
        let old = try #require(drafts.first { $0.value.side == .old }?.key)
        let new = try #require(drafts.first { $0.value.side == .new }?.key)
        let oldDraft = try #require(drafts[old])
        #expect(review.canSuggest(oldDraft) == false)
        review.drafts[old]?.text = "```suggestion\nq\n```"
        review.drafts[new]?.text = "```suggestion\nz\n```"
        await review.submitDraft(old)
        await review.submitDraft(new)

        for t in review.threads {
            let id = try #require(t.id)
            let c = try #require(review.comments[id]?.first)
            let result = await review.suggestionPatch(thread: id, comment: c)
            #expect(result == .failure(t.side == .old ? .oldSide : .unchanged))
        }
        // A comment without a block has nothing to copy.
        let any = try #require(review.threads.first)
        let anyID = try #require(any.id)
        var plain = try #require(review.comments[anyID]?.first)
        plain.bodyMd = "Looks fine"
        #expect(await review.suggestionPatch(thread: anyID, comment: plain) == .failure(.noSuggestion))
    }
}
