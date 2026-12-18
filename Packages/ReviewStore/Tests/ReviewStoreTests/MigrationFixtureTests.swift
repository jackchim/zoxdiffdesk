import DiffCore
import Foundation
import GRDB
import ReviewStore
import Testing
import TestSupport

/// M2-25 (design plan §10b, "验证"): one fixture database per released schema version, kept in
/// `Tests/Fixtures/schema/` exactly as a build of that version left it. Each is migrated to the
/// newest version and checked row by row. A change to a released migration makes its fixture's
/// schema differ from what the migrator builds today, which fails here.
struct MigrationFixtureTests {
    static let dir = TestRepo.packageRoot().appendingPathComponent("Tests/Fixtures/schema")
    static let released = (1...ReviewStoreSchema.version).map { "v\($0)" }

    private func temp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("review.sqlite")
    }

    /// Loads `schema-<version>.sql` into a new database file.
    private func load(_ version: String) async throws -> URL {
        let sql = try String(contentsOf: Self.dir.appendingPathComponent("schema-\(version).sql"), encoding: .utf8)
        let url = try temp()
        // The dump creates tables in name order, so `comment` comes before the `thread` it
        // refers to: check the references once everything is in.
        var config = Configuration()
        config.foreignKeysEnabled = false
        let q = try DatabaseQueue(path: url.path, configuration: config)
        try await q.write { try $0.execute(sql: sql) }
        let broken: [String] = try await q.read { db in try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").map { "\($0)" } }
        #expect(broken.isEmpty, "\(version): \(broken)")
        try q.close()
        return url
    }

    /// The tables and indexes of a database as SQLite stores them, without GRDB's own table.
    private func schema(_ q: DatabaseQueue) async throws -> [String] {
        try await q.read { db in
            try Row.fetchAll(db, sql: """
                SELECT type, name, sql FROM sqlite_master
                WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' ORDER BY type, name
                """).map { "\($0)" }
        }
    }

    private func oid(_ c: Character) throws -> ObjectID {
        try #require(ObjectID(hex: String(repeating: c, count: 40)))
    }

    @Test func everyReleasedVersionHasAFixture() {
        for v in Self.released {
            #expect(FileManager.default.fileExists(atPath: Self.dir.appendingPathComponent("schema-\(v).sql").path), "\(v)")
        }
    }

    @Test(arguments: MigrationFixtureTests.released)
    func fixtureMatchesItsMigrations(_ version: String) async throws {
        let fixture = try DatabaseQueue(path: try await load(version).path)
        let fresh = try DatabaseQueue(path: try temp().path)
        try ReviewStoreSchema.migrator.migrate(fresh, upTo: version)
        #expect(try await schema(fixture) == schema(fresh), "migration \(version) or an earlier one changed after release")
        let applied = try await fixture.read { try String.fetchAll($0, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid") }
        #expect(applied == Array(Self.released.prefix { $0 <= version }))
        try fixture.close(); try fresh.close()
    }

    @Test(arguments: MigrationFixtureTests.released)
    func fixtureMigratesToTheNewestVersionWithEveryRow(_ version: String) async throws {
        let url = try await load(version)
        let store = try ReviewStore(url: url)
        #expect(try await store.appliedMigrations() == Self.released)
        if version == Self.released.last {
            #expect(store.lastSnapshot == nil)
        } else {
            let snapshot = try #require(store.lastSnapshot)
            #expect(snapshot.lastPathComponent == "pre-migration-\(version)-\(Self.released.last ?? "").sqlite")
        }
        #expect(try await store.quickCheck())

        let repos = try await store.repositories()
        #expect(repos.map(\.identity) == ["fixture-identity"])
        #expect(repos.first?.lastPath == "/Users/me/src/fixture")
        let repo = try await store.repository(identity: "fixture-identity", displayName: "fixture", path: "/Users/me/src/fixture")
        #expect(repo == 1)
        #expect(try await store.status(repo: repo, commit: oid("a")) == .approved)
        #expect(try await store.status(repo: repo, commit: oid("b")) == .changesRequested)
        let viewed = try await store.viewedFiles(repo: repo, commit: oid("a"))
        #expect(viewed.keys.sorted() == ["README.md", "src/main.c"])
        #expect(viewed["src/main.c"] == .some(String(repeating: "c", count: 40)))

        let threads = try await store.threads(repo: repo, commit: oid("b"))
        #expect(threads.map(\.path) == ["old.txt", "src/main.c"])
        #expect(threads.map(\.side) == [.old, .new])
        #expect(threads.map(\.lineStart) == [3, 10] && threads.map(\.lineEnd) == [3, 12])
        let first = try await store.comments(thread: try #require(threads.last?.id))
        #expect(first.map(\.bodyMd) == ["Why **42**?", "Fixed in the next commit."])
        #expect(first.map(\.author) == ["Alice", "Bob"])
        #expect(first.last?.editedAt == Date(timeIntervalSince1970: 1_765_000_300))
        let second = try await store.comments(thread: try #require(threads.first?.id))
        #expect(second.map(\.bodyMd) == ["中文评论也要保留。"])

        let encodings = try await store.encodings(repo: repo)
        #expect(encodings == (version >= "v2" ? ["legacy/gbk.txt": "GB18030"] : [:]))

        let sessions = try await store.sessions(repo: repo)
        if version >= "v3" {
            let s = try #require(sessions.first)
            #expect(sessions.count == 1)
            #expect(s.kind == .range && s.baseRef == "main" && s.headRef == "feature" && s.status == .inProgress)
            #expect(try await store.viewedFiles(session: s.id).keys.sorted() == ["src/main.c"])
            let range = try await store.threads(session: s.id)
            #expect(range.map(\.lineStart) == [5])
            #expect(try await store.comments(thread: try #require(range.first?.id)).map(\.bodyMd) == ["Range comment"])
        } else {
            #expect(sessions.isEmpty)
        }

        // The upgraded database takes new data.
        _ = try await store.addComment(thread: try #require(threads.last?.id), body: "after the upgrade", author: "Carol")
        try await store.setEncoding("Shift_JIS", repo: repo, path: "jp.txt")
    }
}
