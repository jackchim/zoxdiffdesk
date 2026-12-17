import DiffCore
import Foundation
import GitKit
@testable import AppFeature
import ReviewStore
import Testing
import TestSupport

/// M2-15 (US-15): export a review, import it into an empty database, and see the same review.
@MainActor
@Suite(.serialized)
struct ExportImportTests {
    static func comment(_ r: CommitReview, file: Int, line: Int, _ text: String) async throws {
        await r.handle(.comment(file: file, side: .new, lines: line...line))
        let draft = try #require(r.drafts.keys.first)
        r.drafts[draft]?.text = text
        await r.submitDraft(draft)
    }

    @Test func testUS15_exportThenImportIntoEmptyDatabase() async throws {
        let repo = try TestRepo()
        try repo.write("a.swift", lines: 1...30); try repo.write("b.txt", "b\n"); try repo.write("c.txt", "c\n")
        try repo.commit("One")
        try repo.write("a.swift", (1...30).map { $0 == 12 ? "let twelve = 12\n" : "line \($0)\n" }.joined())
        try repo.write("b.txt", "bb\n"); try repo.write("c.txt", "cc\n")
        try repo.commit("Two")

        let first = try Launch(env: try AppEnvironment())
        let review = try await first.open(repo.url)
        let a = try UserStoryTests.index(review, path: "a.swift")
        try await Self.comment(review, file: a, line: 12, "Why 12?")
        let id = try #require(review.threads.first?.id)
        await review.reply(id, body: "Because.")
        try await Self.comment(review, file: try UserStoryTests.index(review, path: "b.txt"), line: 1, "ok")
        await review.handle(.toggleViewed(file: try UserStoryTests.index(review, path: "b.txt")))
        await review.handle(.toggleViewed(file: try UserStoryTests.index(review, path: "c.txt")))
        await review.setStatus(.changesRequested)

        let json = try await first.model.exportCurrent(.json)
        #expect(json.name.hasPrefix("review-") && json.name.hasSuffix(".json"))
        #expect(String(decoding: json.data, as: UTF8.self).contains("\"schemaVersion\" : 1"))

        let md = try await first.model.exportCurrent(.markdown)
        let text = String(decoding: md.data, as: UTF8.self)
        #expect(text.contains("### `a.swift`"))
        #expect(text.contains("```swift\nlet twelve = 12\n```"))
        #expect(text.contains("> Why 12?") && text.contains("> Because."))

        // Another Mac: an empty database, the same repository.
        let other = try Launch(env: try AppEnvironment())
        let fresh = try await other.open(repo.url)
        #expect(fresh.threads.isEmpty && fresh.status == .unreviewed)
        try await other.model.importReviews(from: json.data)
        #expect(other.model.notice != nil)
        let imported = try await other.selected()
        #expect(imported.status == .changesRequested)
        #expect(imported.progress.viewed == 2 && imported.progress.total == 3)
        #expect(imported.threads.count == 2)
        let bodies = imported.threads.compactMap { $0.id }.flatMap { imported.comments[$0]?.map(\.bodyMd) ?? [] }
        #expect(Set(bodies) == ["Why 12?", "Because.", "ok"])
        #expect(other.model.status(of: imported.commit) == .changesRequested)

        // A damaged file is refused with a message.
        await #expect(throws: (any Error).self) { try await other.model.importReviews(from: Data("{}".utf8)) }
    }
}
