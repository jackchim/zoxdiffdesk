@testable import AppFeature
import DiffCore
import Foundation
import GitKit
import ReviewStore
import Testing
import TestSupport

/// 1.1-06 (US-15b): a review written to git notes comes back as the same threads on another
/// database, and a note can only add the review of the commit it is on.
@MainActor
struct NotesReviewTests {
    @Test func noteRestoresTheSameThreads() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...20); try repo.commit("One")
        try repo.write("a.txt", (1...20).map { $0 == 7 ? "seven\n" : "line \($0)\n" }.joined()); try repo.commit("Two")

        let first = try Launch(env: try AppEnvironment())
        let review = try await first.open(repo.url)
        #expect(first.model.canUseNotes)
        await review.handle(.comment(file: 0, side: .new, lines: 7...7))
        let draft = try #require(review.drafts.keys.first)
        review.drafts[draft]?.text = "Why **seven**?"
        await review.submitDraft(draft)
        await review.setStatus(.changesRequested)
        #expect(try await first.model.exportToNotes() == 1)
        #expect(try repo.output(["notes", "--ref=zoxdiffdesk", "list", "HEAD"]).isEmpty == false)

        // Another Mac: an empty database, the same repository with its notes.
        let second = try Launch(env: try AppEnvironment())
        let other = try await second.open(repo.url)
        #expect(other.threads.isEmpty)
        let summary = try await second.model.importFromNotes()
        #expect(summary.threads == 1 && summary.comments == 1)
        let restored = try await second.selected()
        let t = try #require(restored.threads.first)
        #expect(t.path == "a.txt" && t.side == .new && t.lineStart == 7 && t.lineEnd == 7)
        let tID = try #require(t.id)
        #expect(restored.comments[tID]?.map(\.bodyMd) == ["Why **seven**?"])
        #expect(restored.status == .changesRequested)

        // Importing again adds nothing.
        #expect(try await second.model.importFromNotes().threads == 0)
    }

    @Test func onlyThisCommitsReviewIsTaken() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n"); let one = try repo.commit("One")
        try repo.write("a.txt", "2\n"); try repo.commit("Two")
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)

        await #expect(throws: RepositoryModel.NotesFailure.self) { try await launch.model.importFromNotes() }

        // A note that names another repository, and a review of another commit beside this one's.
        let head = try #require(ObjectID(hex: try repo.head()))
        let note = """
        {"schemaVersion": 1, "appVersion": "x", "exportedAt": "2026-01-01T00:00:00.000Z",
         "repository": {"identity": "someone-else", "displayName": "other"},
         "reviews": [
          {"kind": "commit", "commit": "\(one)", "status": "approved", "viewed": [], "threads": []},
          {"kind": "range", "baseRef": "main", "headRef": "x", "status": "approved", "viewed": [], "threads": []}]}
        """
        let backend = try #require(launch.model.repository?.backend as? any NotesGitBackend)
        try await backend.setNote(ref: CLIGitBackend.notesRef, on: head, data: Data(note.utf8))
        await #expect(throws: RepositoryModel.NotesFailure.self) { try await launch.model.importFromNotes() }

        // The same review on the right commit goes to the open repository, not "someone-else".
        try await backend.setNote(ref: CLIGitBackend.notesRef, on: head,
                                  data: Data(note.replacingOccurrences(of: one, with: head.hex).utf8))
        let summary = try await launch.model.importFromNotes()
        #expect(summary.reviews == 1)
        #expect(try await launch.selected().status == .approved)
    }
}
