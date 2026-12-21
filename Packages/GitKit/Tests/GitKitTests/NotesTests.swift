import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// 1.1-06 (US-15b): notes are stored byte for byte under the app's ref, and nothing else moves.
@Suite(.timeLimit(.minutes(2)))
struct NotesTests {
    private func setUp() async throws -> (TestRepo, CLIGitBackend, ObjectID) {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n")
        let hex = try repo.commit("one")
        let commit = try #require(ObjectID(hex: hex))
        return (repo, CLIGitBackend(git: try await locateGit(), repo: repo.url), commit)
    }

    @Test func roundTripKeepsEveryByte() async throws {
        let (repo, b, commit) = try await setUp()
        let ref = CLIGitBackend.notesRef
        #expect(try await b.note(ref: ref, on: commit, limit: 1000) == nil)

        // Lines git's message clean-up would change: a comment line, trailing spaces, blank lines.
        let first = Data("{\"a\": 1}  \n# not a comment\n\n\n".utf8)
        try await b.setNote(ref: ref, on: commit, data: first)
        #expect(try await b.note(ref: ref, on: commit, limit: 1000) == first)
        let second = Data("{\"b\": 2}".utf8)
        try await b.setNote(ref: ref, on: commit, data: second)
        #expect(try await b.note(ref: ref, on: commit, limit: 1000) == second)

        // Only the notes ref moved: same branch, clean working tree and index.
        #expect(try repo.head() == commit.hex)
        #expect(try repo.output(["status", "--porcelain"]).isEmpty)
        let refs = try repo.output(["for-each-ref", "--format=%(refname)"]).split(separator: "\n").map(String.init)
        #expect(refs.sorted() == ["refs/heads/main", "refs/notes/zoxdiffdesk"])
        // git's default notes ref is untouched.
        #expect(try await b.note(ref: "refs/notes/commits", on: commit, limit: 1000) == nil)
    }

    @Test func largeNotesAreNotRead() async throws {
        let (repo, b, commit) = try await setUp()
        try await b.setNote(ref: CLIGitBackend.notesRef, on: commit, data: Data(repeating: 0x61, count: 2000))
        await #expect(throws: NotesError.tooLarge(bytes: 2000, limit: 1000)) {
            try await b.note(ref: CLIGitBackend.notesRef, on: commit, limit: 1000)
        }
        // The repository is deleted when `repo` goes away, so keep it until here.
        withExtendedLifetime(repo) {}
    }

    @Test func missingIdentityIsReported() async throws {
        let (repo, b, commit) = try await setUp()
        try repo.run(["config", "user.name", ""])
        try repo.run(["config", "user.email", ""])
        await #expect(throws: NotesError.noIdentity) {
            try await b.setNote(ref: CLIGitBackend.notesRef, on: commit, data: Data("x".utf8))
        }
        #expect(try repo.output(["for-each-ref", "refs/notes"]).isEmpty)
    }

    @Test func refsAreChecked() async throws {
        let (repo, b, commit) = try await setUp()
        defer { withExtendedLifetime(repo) {} }
        for bad in ["--ref", "refs/heads/main", "refs/notes/", "refs/notes//x", "refs/notes/a b", "refs/notes/*"] {
            await #expect(throws: GitError.self, "\(bad)") { try await b.note(ref: bad, on: commit, limit: 10) }
        }
    }
}
