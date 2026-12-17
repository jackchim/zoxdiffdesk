import Foundation
import Testing
import DiffCore
import ReviewStore
import GRDB

private func oid(_ c: Character) -> ObjectID { ObjectID(hex: String(repeating: c, count: 40))! }

/// Migration v3 (M2-03) and the snapshot taken before migrating (M2-25).
struct SessionStoreTests {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var t: Double = 2_000_000
        func next() -> Date { lock.lock(); defer { lock.unlock() }; t += 1; return Date(timeIntervalSince1970: t) }
    }

    /// A v2 database with one of everything, as an older build of the app left it.
    private static func makeV2Database(at url: URL) async throws {
        let q = try DatabaseQueue(path: url.path)
        try ReviewStoreSchema.migrator.migrate(q, upTo: "v2")
        try await q.write { db in
            try db.execute(sql: """
                INSERT INTO repository (id, identity, display_name, created_at) VALUES (1, 'old', 'old', 1);
                INSERT INTO commit_review (repo_id, commit_oid, status, updated_at) VALUES (1, 'c1', 'approved', 2);
                INSERT INTO file_view (repo_id, commit_oid, path, blob_oid, viewed_at) VALUES (1, 'c1', 'a.c', 'b1', 3);
                INSERT INTO thread (id, repo_id, commit_oid, path, side, line_start, line_end, anchor_hash, created_at)
                  VALUES (1, 1, 'c1', 'a.c', 'new', 4, 4, 'h', 4);
                INSERT INTO comment (thread_id, body_md, author, created_at) VALUES (1, 'hi', 'me', 5);
                INSERT INTO file_encoding (repo_id, path, encoding, updated_at) VALUES (1, 'a.c', 'GB18030', 6);
                """)
        }
        try q.close()
    }

    /// Every table of v1 and v2, row by row, as text.
    private static func dump(_ url: URL) throws -> [String] {
        let q = try DatabaseQueue(path: url.path)
        defer { try? q.close() }
        return try q.read { db in
            var out: [String] = []
            for table in ["repository", "commit_review", "file_view", "thread", "comment", "file_encoding"] {
                let cols = ["repository": "id, identity, display_name, last_path, created_at",
                            "commit_review": "id, repo_id, commit_oid, status, updated_at",
                            "file_view": "id, repo_id, commit_oid, path, blob_oid, viewed_at",
                            "thread": "id, repo_id, commit_oid, base_oid, head_oid, path, side, line_start, line_end, anchor_hash, resolved, created_at",
                            "comment": "id, thread_id, body_md, author, created_at, edited_at",
                            "file_encoding": "id, repo_id, path, encoding, updated_at"][table] ?? "*"
                for row in try Row.fetchAll(db, sql: "SELECT \(cols) FROM \(table) ORDER BY id") {
                    out.append("\(table): \(row)")
                }
            }
            return out
        }
    }

    @Test func upgradingSnapshotsFirstAndKeepsEveryRow() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-v3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("review.sqlite")
        try await Self.makeV2Database(at: url)
        let before = try Self.dump(url)
        #expect(before.count == 6)

        let store = try ReviewStore(url: url, now: Clock().next)
        #expect(try await store.appliedMigrations() == ["v1", "v2", "v3"])
        let snapshot = try #require(store.lastSnapshot)
        #expect(snapshot.deletingLastPathComponent().lastPathComponent == "Backups")
        #expect(snapshot.lastPathComponent == "pre-migration-v2-v3.sqlite")

        // The snapshot is the v2 database as it was; the upgraded one has the same rows.
        let old = try DatabaseQueue(path: snapshot.path)
        let oldApplied = try await old.read { try ReviewStoreSchema.migrator.appliedMigrations($0) }
        #expect(oldApplied == ["v1", "v2"])
        try old.close()
        #expect(try Self.dump(snapshot) == before)
        #expect(try Self.dump(url) == before)
        let repo = try await store.repository(identity: "old", displayName: "old", path: nil)
        #expect(try await store.threads(repo: repo, commit: ObjectID(hex: String(repeating: "c", count: 40))!).isEmpty)
        #expect(try await store.encodings(repo: repo)["a.c"] == "GB18030")

        // Opening again migrates nothing and copies nothing.
        let again = try ReviewStore(url: url)
        #expect(again.lastSnapshot == nil)
    }

    @Test func newDatabaseNeedsNoSnapshot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-new-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try ReviewStore(url: dir.appendingPathComponent("review.sqlite"))
        #expect(store.lastSnapshot == nil)
        #expect(!FileManager.default.fileExists(atPath: ReviewStore.backupDirectory(for: dir.appendingPathComponent("review.sqlite")).path))
    }

    @Test func sessionsAreKeyedByRefNames() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        let a = try await store.session(repo: repo, kind: .range, base: "main", head: "feature")
        let b = try await store.session(repo: repo, kind: .range, base: "main", head: "feature")
        let c = try await store.session(repo: repo, kind: .range, base: "main", head: "other")
        #expect(a.id == b.id)
        #expect(a.id != c.id)
        #expect(a.title == "main...feature")
        #expect(a.status == .unreviewed && a.headOid == nil)

        try await store.recordOpened(base: oid("1"), head: oid("2"), session: a.id)
        try await store.setStatus(.changesRequested, session: a.id)
        let list = try await store.sessions(repo: repo)
        #expect(list.first?.id == a.id)   // most recently used first
        #expect(list.first?.headOid == oid("2").hex && list.first?.baseOid == oid("1").hex)
        #expect(list.first?.status == .changesRequested)
        // Commit review state is separate.
        #expect(try await store.status(repo: repo, commit: oid("2")) == .unreviewed)
    }

    @Test func sessionViewedAndThreadsCascade() async throws {
        let store = try ReviewStore(inMemory: Clock().next)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        let s = try await store.session(repo: repo, kind: .range, base: "main", head: "feature")
        try await store.setViewed(true, session: s.id, path: "a.c", blob: oid("b"))
        #expect(try await store.viewedFiles(session: s.id) == ["a.c": oid("b").hex])
        try await store.setViewed(false, session: s.id, path: "a.c", blob: nil)
        #expect(try await store.viewedFiles(session: s.id).isEmpty)
        try await store.setViewed(true, session: s.id, path: "b.c", blob: nil)

        let t = NewThread(commit: oid("2"), path: "a.c", side: .new, lines: 3...4, anchorHash: "h", body: "why?", author: "me")
        let id = try await store.addThread(t, repo: repo, session: s.id, base: oid("1"))
        let threads = try await store.threads(session: s.id)
        #expect(threads.count == 1)
        #expect(threads.first?.sessionId == s.id && threads.first?.commitOid == nil)
        #expect(threads.first?.headOid == oid("2").hex && threads.first?.baseOid == oid("1").hex)
        #expect(try await store.comments(thread: id).map(\.bodyMd) == ["why?"])
        // Single-commit lookups do not see session threads.
        #expect(try await store.threads(repo: repo, commit: oid("2")).isEmpty)

        try await store.deleteSession(s.id)
        #expect(try await store.threads(session: s.id).isEmpty)
        #expect(try await store.comments(thread: id).isEmpty)
        #expect(try await store.viewedFiles(session: s.id).isEmpty)
        #expect(try await store.sessions(repo: repo).isEmpty)
    }
}
