import Foundation
import GRDB
import GitKit
import DiffCore

// Contract C3: the public methods of `ReviewStore` are part of the contract (docs/contracts.md).

// MARK: - Store

/// The review database (design plan §5.5): one SQLite file in WAL mode, all access through
/// this actor. `now` is injectable so tests get stable timestamps.
public actor ReviewStore {
    private let db: any DatabaseWriter
    private let now: @Sendable () -> Date

    /// Opens (creating if needed) the database at `url` and runs pending migrations.
    public init(url: URL, now: @escaping @Sendable () -> Date = Date.init) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.foreignKeysEnabled = true
        let pool = try DatabasePool(path: url.path, configuration: config)
        try ReviewStoreSchema.migrator.migrate(pool)
        db = pool
        self.now = now
    }

    /// In-memory store for tests and previews.
    public init(inMemory now: @escaping @Sendable () -> Date = Date.init) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        try ReviewStoreSchema.migrator.migrate(queue)
        db = queue
        self.now = now
    }

    /// Names of the applied migrations, oldest first.
    public func appliedMigrations() throws -> [String] {
        try db.read { try ReviewStoreSchema.migrator.appliedMigrations($0) }
    }

    // MARK: Repositories (M1-09)

    /// Returns the repository's row id, creating the row on first open; updates the
    /// display name and last path, so a moved or re-cloned repository keeps its reviews.
    public func repository(identity: String, displayName: String, path: String?) throws -> Int64 {
        let t = now()
        return try db.write { db in
            if var r = try RepositoryRecord.filter(Column("identity") == identity).fetchOne(db) {
                r.displayName = displayName
                r.lastPath = path
                try r.update(db)
                return r.id!
            }
            var r = RepositoryRecord(identity: identity, displayName: displayName, lastPath: path, createdAt: t)
            try r.insert(db)
            return r.id!
        }
    }

    public func repositories() throws -> [RepositoryRecord] {
        try db.read { try RepositoryRecord.order(Column("id").desc).fetchAll($0) }
    }

    public func deleteRepository(_ repo: Int64) throws {
        _ = try db.write { try RepositoryRecord.deleteOne($0, key: repo) }
    }

    // MARK: Commit status (M1-16)

    public func setStatus(_ status: ReviewStatus, repo: Int64, commit: ObjectID) throws {
        let t = now()
        try db.write { db in
            try db.execute(sql: """
                INSERT INTO commit_review (repo_id, commit_oid, status, updated_at) VALUES (?, ?, ?, ?)
                ON CONFLICT (repo_id, commit_oid) DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at
                """, arguments: [repo, commit.hex, status.rawValue, t.timeIntervalSince1970])
        }
    }

    public func status(repo: Int64, commit: ObjectID) throws -> ReviewStatus {
        try db.read { db in
            try CommitReviewRecord
                .filter(Column("repo_id") == repo && Column("commit_oid") == commit.hex)
                .fetchOne(db)?.status ?? .unreviewed
        }
    }

    // MARK: Viewed files (M1-16)

    /// Marks or unmarks a file as viewed. `blob` is the file's new blob, so a later change
    /// to the file can clear the mark (§5.7).
    public func setViewed(_ viewed: Bool, repo: Int64, commit: ObjectID, path: String, blob: ObjectID?) throws {
        let t = now()
        try db.write { db in
            if viewed {
                try db.execute(sql: """
                    INSERT INTO file_view (repo_id, commit_oid, path, blob_oid, viewed_at) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT (repo_id, commit_oid, path) DO UPDATE SET blob_oid = excluded.blob_oid, viewed_at = excluded.viewed_at
                    """, arguments: [repo, commit.hex, path, blob?.hex, t.timeIntervalSince1970])
            } else {
                try FileViewRecord
                    .filter(Column("repo_id") == repo && Column("commit_oid") == commit.hex && Column("path") == path)
                    .deleteAll(db)
            }
        }
    }

    /// Viewed files of a commit: path → blob recorded when it was marked.
    public func viewedFiles(repo: Int64, commit: ObjectID) throws -> [String: String?] {
        try db.read { db in
            let rows = try FileViewRecord
                .filter(Column("repo_id") == repo && Column("commit_oid") == commit.hex).fetchAll(db)
            return Dictionary(rows.map { ($0.path, $0.blobOid) }, uniquingKeysWith: { a, _ in a })
        }
    }

    // MARK: Threads and comments (M1-15)

    /// Creates a thread with its first comment; returns the thread id.
    public func addThread(_ t: NewThread, repo: Int64) throws -> ThreadID {
        let time = now()
        return try db.write { db in
            var thread = ThreadRecord(repoId: repo, commitOid: t.commit.hex,
                                      path: t.path, side: t.side, lineStart: t.lines.lowerBound,
                                      lineEnd: t.lines.upperBound, anchorHash: t.anchorHash, createdAt: time)
            try thread.insert(db)
            var c = CommentRecord(threadId: thread.id!, bodyMd: t.body, author: t.author, createdAt: time)
            try c.insert(db)
            return thread.id!
        }
    }

    public func threads(repo: Int64, commit: ObjectID) throws -> [ThreadRecord] {
        try db.read { try Self.threadsRequest(repo: repo, commit: commit).fetchAll($0) }
    }

    /// Live thread list for the UI: emits the current list, then after every change.
    public nonisolated func observeThreads(repo: Int64, commit: ObjectID) -> AsyncValueObservation<[ThreadRecord]> {
        ValueObservation
            .tracking { try Self.threadsRequest(repo: repo, commit: commit).fetchAll($0) }
            .values(in: db)
    }

    private static func threadsRequest(repo: Int64, commit: ObjectID) -> QueryInterfaceRequest<ThreadRecord> {
        ThreadRecord
            .filter(Column("repo_id") == repo && Column("commit_oid") == commit.hex)
            .order(Column("path"), Column("line_start"), Column("id"))
    }

    public func comments(thread: ThreadID) throws -> [CommentRecord] {
        try db.read { db in
            try CommentRecord.filter(Column("thread_id") == thread).order(Column("created_at"), Column("id")).fetchAll(db)
        }
    }

    @discardableResult
    public func addComment(thread: ThreadID, body: String, author: String) throws -> Int64 {
        let t = now()
        return try db.write { db in
            var c = CommentRecord(threadId: thread, bodyMd: body, author: author, createdAt: t)
            try c.insert(db)
            return c.id!
        }
    }

    public func editComment(_ id: Int64, body: String) throws {
        let t = now()
        try db.write { db in
            guard var c = try CommentRecord.fetchOne(db, key: id) else { return }
            c.bodyMd = body
            c.editedAt = t
            try c.update(db)
        }
    }

    /// Deletes a comment; deleting a thread's last comment deletes the thread.
    public func deleteComment(_ id: Int64) throws {
        try db.write { db in
            guard let c = try CommentRecord.fetchOne(db, key: id) else { return }
            _ = try CommentRecord.deleteOne(db, key: id)
            if try CommentRecord.filter(Column("thread_id") == c.threadId).fetchCount(db) == 0 {
                _ = try ThreadRecord.deleteOne(db, key: c.threadId)
            }
        }
    }

    public func setResolved(_ resolved: Bool, thread: ThreadID) throws {
        try db.write { db in
            try db.execute(sql: "UPDATE thread SET resolved = ? WHERE id = ?", arguments: [resolved, thread])
        }
    }

    // MARK: File encodings (M1-27, migration v2)

    /// Records the encoding picked by hand for a file, or clears it with nil.
    public func setEncoding(_ id: String?, repo: Int64, path: String) throws {
        let t = now()
        try db.write { db in
            if let id {
                try db.execute(sql: """
                    INSERT INTO file_encoding (repo_id, path, encoding, updated_at) VALUES (?, ?, ?, ?)
                    ON CONFLICT (repo_id, path) DO UPDATE SET encoding = excluded.encoding, updated_at = excluded.updated_at
                    """, arguments: [repo, path, id, t.timeIntervalSince1970])
            } else {
                try db.execute(sql: "DELETE FROM file_encoding WHERE repo_id = ? AND path = ?", arguments: [repo, path])
            }
        }
    }

    /// Encodings picked by hand in a repository: path → `TextDecoding.choices` id.
    public func encodings(repo: Int64) throws -> [String: String] {
        try db.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT path, encoding FROM file_encoding WHERE repo_id = ?", arguments: [repo])
            return Dictionary(rows.map { ($0["path"] as String, $0["encoding"] as String) }, uniquingKeysWith: { a, _ in a })
        }
    }
}
