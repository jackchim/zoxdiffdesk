import Foundation
import Testing
import DiffCore
import ReviewStore
import GRDB

private func oid(_ c: Character) -> ObjectID { ObjectID(hex: String(repeating: c, count: 40))! }

/// A clock that advances one second per call, so timestamps are predictable.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Double = 1_000_000
    func next() -> Date { lock.lock(); defer { lock.unlock() }; t += 1; return Date(timeIntervalSince1970: t) }
}

struct ReviewStoreTests {
    @Test func migratesOnDisk() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("review.sqlite")
        do {
            let store = try ReviewStore(url: url)
            #expect(try await store.appliedMigrations() == ["v1", "v2", "v3"])
            let repo = try await store.repository(identity: "abc", displayName: "demo", path: "/tmp/demo")
            try await store.setStatus(.approved, repo: repo, commit: oid("a"))
        }
        // Reopening keeps the data and does not migrate again.
        let again = try ReviewStore(url: url)
        #expect(try await again.appliedMigrations() == ["v1", "v2", "v3"])
        let repo = try await again.repository(identity: "abc", displayName: "demo", path: "/tmp/demo")
        #expect(try await again.status(repo: repo, commit: oid("a")) == .approved)
        #expect(ReviewStoreSchema.version == 3)
    }

    @Test func repositoryIsKeyedByIdentity() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let a = try await store.repository(identity: "id-1", displayName: "old", path: "/a")
        let b = try await store.repository(identity: "id-1", displayName: "moved", path: "/b")
        let c = try await store.repository(identity: "id-2", displayName: "other", path: nil)
        #expect(a == b)
        #expect(a != c)
        let all = try await store.repositories()
        #expect(all.map(\.displayName).sorted() == ["moved", "other"])
        #expect(all.first { $0.id == a }?.lastPath == "/b")
    }

    @Test func statusDefaultsAndUpdates() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        #expect(try await store.status(repo: repo, commit: oid("b")) == .unreviewed)
        for s in ReviewStatus.allCases {
            try await store.setStatus(s, repo: repo, commit: oid("b"))
            #expect(try await store.status(repo: repo, commit: oid("b")) == s)
        }
    }

    @Test func viewedMarksFollowBlobs() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        try await store.setViewed(true, repo: repo, commit: oid("c"), path: "a.swift", blob: oid("1"))
        try await store.setViewed(true, repo: repo, commit: oid("c"), path: "b.swift", blob: nil)
        try await store.setViewed(true, repo: repo, commit: oid("c"), path: "a.swift", blob: oid("2"))
        var viewed = try await store.viewedFiles(repo: repo, commit: oid("c"))
        #expect(viewed.count == 2)
        #expect(viewed["a.swift"] == .some(oid("2").hex))
        #expect(viewed["b.swift"] == .some(nil))
        try await store.setViewed(false, repo: repo, commit: oid("c"), path: "a.swift", blob: nil)
        viewed = try await store.viewedFiles(repo: repo, commit: oid("c"))
        #expect(Array(viewed.keys) == ["b.swift"])
        #expect(try await store.viewedFiles(repo: repo, commit: oid("d")).isEmpty)
    }

    @Test func threadsAndComments() async throws {
        let clock = Clock()
        let store = try ReviewStore(inMemory: clock.next)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        let t1 = try await store.addThread(NewThread(commit: oid("e"), path: "b.swift", side: .new, lines: 10...12,
                                                     anchorHash: "h1", body: "Why?", author: "me"), repo: repo)
        let t2 = try await store.addThread(NewThread(commit: oid("e"), path: "a.swift", side: .old, lines: 3...3,
                                                     anchorHash: "h2", body: "Typo", author: "me"), repo: repo)
        let threads = try await store.threads(repo: repo, commit: oid("e"))
        #expect(threads.map(\.id) == [t2, t1]) // ordered by path, then line
        #expect(threads[1].side == .new && threads[1].lineStart == 10 && threads[1].lineEnd == 12)
        #expect(threads[0].side == .old && !threads[0].resolved)

        let reply = try await store.addComment(thread: t1, body: "Because.", author: "you")
        try await store.editComment(reply, body: "Because of X.")
        var comments = try await store.comments(thread: t1)
        #expect(comments.map(\.bodyMd) == ["Why?", "Because of X."])
        #expect(comments[0].editedAt == nil && comments[1].editedAt != nil)

        try await store.setResolved(true, thread: t1)
        #expect(try await store.threads(repo: repo, commit: oid("e")).first { $0.id == t1 }?.resolved == true)

        // Deleting the last comment removes the thread.
        try await store.deleteComment(reply)
        comments = try await store.comments(thread: t1)
        try await store.deleteComment(try #require(comments.first?.id))
        #expect(try await store.threads(repo: repo, commit: oid("e")).map(\.id) == [t2])
    }

    @Test func deletingRepositoryCascades() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        let keep = try await store.repository(identity: "k", displayName: "k", path: nil)
        let t = try await store.addThread(NewThread(commit: oid("f"), path: "x", side: .new, lines: 1...1,
                                                    anchorHash: "h", body: "b", author: "a"), repo: repo)
        try await store.setViewed(true, repo: repo, commit: oid("f"), path: "x", blob: nil)
        try await store.setStatus(.inProgress, repo: repo, commit: oid("f"))
        try await store.setStatus(.approved, repo: keep, commit: oid("f"))
        try await store.deleteRepository(repo)
        #expect(try await store.threads(repo: repo, commit: oid("f")).isEmpty)
        #expect(try await store.comments(thread: t).isEmpty)
        #expect(try await store.viewedFiles(repo: repo, commit: oid("f")).isEmpty)
        #expect(try await store.status(repo: repo, commit: oid("f")) == .unreviewed)
        #expect(try await store.status(repo: keep, commit: oid("f")) == .approved)
    }

    @Test func observationSeesNewThreads() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        var it = store.observeThreads(repo: repo, commit: oid("9")).makeAsyncIterator()
        #expect(try await it.next()?.isEmpty == true)
        _ = try await store.addThread(NewThread(commit: oid("9"), path: "p", side: .new, lines: 2...2,
                                                anchorHash: "h", body: "b", author: "a"), repo: repo)
        let next = try await it.next()
        #expect(next?.map(\.path) == ["p"])
    }

    @Test func encodingChoicePerFile() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let repo = try await store.repository(identity: "enc", displayName: "enc", path: nil)
        try await store.setEncoding("GB18030", repo: repo, path: "docs/说明.txt")
        try await store.setEncoding("Big5", repo: repo, path: "a.txt")
        try await store.setEncoding("Shift_JIS", repo: repo, path: "a.txt")
        #expect(try await store.encodings(repo: repo) == ["docs/说明.txt": "GB18030", "a.txt": "Shift_JIS"])
        try await store.setEncoding(nil, repo: repo, path: "a.txt")
        #expect(try await store.encodings(repo: repo) == ["docs/说明.txt": "GB18030"])
        try await store.deleteRepository(repo)
        let again = try await store.repository(identity: "enc", displayName: "enc", path: nil)
        #expect(try await store.encodings(repo: again).isEmpty)
    }

    @Test func v1DatabaseUpgradesToV2() async throws {
        // A database written before v2 gains the new table and keeps its data.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-v1-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("review.sqlite")
        do {
            let q = try DatabaseQueue(path: url.path)
            try ReviewStoreSchema.migrator.migrate(q, upTo: "v1")
            try await q.write { try $0.execute(sql: "INSERT INTO repository (identity, display_name, created_at) VALUES ('old', 'old', 1)") }
        }
        let store = try ReviewStore(url: url)
        #expect(try await store.appliedMigrations() == ["v1", "v2", "v3"])
        let repo = try await store.repository(identity: "old", displayName: "old", path: nil)
        #expect(try await store.repositories().count == 1)
        try await store.setEncoding("GB18030", repo: repo, path: "x")
        #expect(try await store.encodings(repo: repo)["x"] == "GB18030")
    }
}
