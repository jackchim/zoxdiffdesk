import Foundation
import GRDB
import GitKit
import DiffCore

// Contract C3 (design plan §5.5, frozen at M1-03; see docs/contracts.md): the v1 schema and
// the record types. Schema changes only through new migrations.

/// Identifies a reviewed file the way the design plan's §8 does: the commit pair plus the
/// blob object names, so a "viewed" mark disappears when the file changes.
public struct ReviewKey: Hashable, Codable, Sendable {
    public let parent: String?
    public let commit: String
    public let path: String
    public let oldBlob: String
    public let newBlob: String

    public init(parent: ObjectID?, commit: ObjectID, file: FileDiff) {
        self.parent = parent?.hex
        self.commit = commit.hex
        self.path = (file.newPath ?? file.oldPath)?.description ?? ""
        self.oldBlob = file.raw?.oldOID ?? ""
        self.newBlob = file.raw?.newOID ?? ""
    }
}

public enum ReviewStoreSchema {
    /// Number of registered migrations; bumped with every schema change.
    public static let version = 3

    /// Initial migration, verbatim from design plan §5.5 (listing "初始迁移 v1").
    public static let v1 = """
    CREATE TABLE repository (
      id INTEGER PRIMARY KEY, identity TEXT NOT NULL UNIQUE,
      display_name TEXT NOT NULL, last_path TEXT, created_at REAL NOT NULL);

    CREATE TABLE commit_review (
      id INTEGER PRIMARY KEY,
      repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
      commit_oid TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'unreviewed'
        CHECK (status IN ('unreviewed','in_progress','approved','changes_requested')),
      updated_at REAL NOT NULL, UNIQUE (repo_id, commit_oid));

    CREATE TABLE file_view (
      id INTEGER PRIMARY KEY,
      repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
      commit_oid TEXT NOT NULL, path TEXT NOT NULL, blob_oid TEXT,
      viewed_at REAL NOT NULL, UNIQUE (repo_id, commit_oid, path));

    CREATE TABLE thread (
      id INTEGER PRIMARY KEY,
      repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
      commit_oid TEXT,
      base_oid TEXT, head_oid TEXT,
      path TEXT NOT NULL, side TEXT NOT NULL CHECK (side IN ('old','new')),
      line_start INTEGER NOT NULL, line_end INTEGER NOT NULL,
      anchor_hash TEXT NOT NULL,
      resolved INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL);
    CREATE INDEX thread_lookup ON thread(repo_id, commit_oid, path);

    CREATE TABLE comment (
      id INTEGER PRIMARY KEY,
      thread_id INTEGER NOT NULL REFERENCES thread(id) ON DELETE CASCADE,
      body_md TEXT NOT NULL, author TEXT NOT NULL,
      created_at REAL NOT NULL, edited_at REAL);
    """

    /// v2 (approved 2026-12-17, M1-27): the encoding a reviewer picked by hand for one file
    /// (design plan §6.2). Keyed by path, so the choice holds for every commit of the file.
    /// `encoding` is a `TextDecoding.choices` id such as "GB18030".
    public static let v2 = """
    CREATE TABLE file_encoding (
      id INTEGER PRIMARY KEY,
      repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
      path TEXT NOT NULL, encoding TEXT NOT NULL,
      updated_at REAL NOT NULL, UNIQUE (repo_id, path));
    """

    /// v3 (approved 2026-12-17, M2-03; docs/C3-v3-proposal.md): range and working-tree review
    /// sessions. Only adds tables and one nullable column; rows of v1 and v2 are not touched.
    /// Whether a session comment is outdated is worked out when it loads, never stored.
    public static let v3 = """
    CREATE TABLE review_session (
      id INTEGER PRIMARY KEY,
      repo_id INTEGER NOT NULL REFERENCES repository(id) ON DELETE CASCADE,
      kind TEXT NOT NULL CHECK (kind IN ('range','worktree')),
      base_ref TEXT NOT NULL,
      head_ref TEXT NOT NULL,
      base_oid TEXT, head_oid TEXT,
      status TEXT NOT NULL DEFAULT 'unreviewed'
        CHECK (status IN ('unreviewed','in_progress','approved','changes_requested')),
      created_at REAL NOT NULL, updated_at REAL NOT NULL,
      UNIQUE (repo_id, kind, base_ref, head_ref));

    CREATE TABLE session_file_view (
      id INTEGER PRIMARY KEY,
      session_id INTEGER NOT NULL REFERENCES review_session(id) ON DELETE CASCADE,
      path TEXT NOT NULL, blob_oid TEXT,
      viewed_at REAL NOT NULL, UNIQUE (session_id, path));

    ALTER TABLE thread ADD COLUMN session_id INTEGER REFERENCES review_session(id) ON DELETE CASCADE;
    CREATE INDEX thread_session ON thread(session_id, path);
    """

    public static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in try db.execute(sql: v1) }
        m.registerMigration("v2") { db in try db.execute(sql: v2) }
        m.registerMigration("v3") { db in try db.execute(sql: v3) }
        return m
    }
}

// MARK: - Records
//
// Columns are snake_case and dates are REAL seconds since 1970, as in the v1 schema. Records
// map rows by hand (no Codable strategies) so the on-disk format is spelled out here.

extension Date {
    fileprivate var db: Double { timeIntervalSince1970 }
    fileprivate init(db: Double) { self.init(timeIntervalSince1970: db) }
}

public struct RepositoryRecord: Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "repository"
    public var id: Int64?
    /// SHA-256 of the sorted root commit names (design plan §5.3).
    public var identity: String
    public var displayName: String
    public var lastPath: String?
    public var createdAt: Date

    public init(id: Int64? = nil, identity: String, displayName: String, lastPath: String?, createdAt: Date) {
        self.id = id; self.identity = identity; self.displayName = displayName
        self.lastPath = lastPath; self.createdAt = createdAt
    }
    public init(row: Row) {
        id = row["id"]; identity = row["identity"]; displayName = row["display_name"]
        lastPath = row["last_path"]; createdAt = Date(db: row["created_at"])
    }
    public func encode(to c: inout PersistenceContainer) {
        c["id"] = id; c["identity"] = identity; c["display_name"] = displayName
        c["last_path"] = lastPath; c["created_at"] = createdAt.db
    }
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public enum ReviewStatus: String, Codable, Sendable, CaseIterable {
    case unreviewed, inProgress = "in_progress", approved, changesRequested = "changes_requested"
}

public struct CommitReviewRecord: Hashable, Sendable, FetchableRecord, TableRecord {
    public static let databaseTableName = "commit_review"
    public var id: Int64
    public var repoId: Int64
    public var commitOid: String
    public var status: ReviewStatus
    public var updatedAt: Date

    public init(row: Row) {
        id = row["id"]; repoId = row["repo_id"]; commitOid = row["commit_oid"]
        status = ReviewStatus(rawValue: row["status"]) ?? .unreviewed
        updatedAt = Date(db: row["updated_at"])
    }
}

public struct FileViewRecord: Hashable, Sendable, FetchableRecord, TableRecord {
    public static let databaseTableName = "file_view"
    public var id: Int64
    public var repoId: Int64
    public var commitOid: String
    public var path: String
    public var blobOid: String?
    public var viewedAt: Date

    public init(row: Row) {
        id = row["id"]; repoId = row["repo_id"]; commitOid = row["commit_oid"]
        path = row["path"]; blobOid = row["blob_oid"]; viewedAt = Date(db: row["viewed_at"])
    }
}

public struct ThreadRecord: Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "thread"
    public var id: Int64?
    public var repoId: Int64
    /// Single-commit review; nil for range review.
    public var commitOid: String?
    public var baseOid: String?
    public var headOid: String?
    public var path: String
    public var side: DiffSide
    public var lineStart: Int
    public var lineEnd: Int
    /// Fingerprint of the anchored line and three lines either side (§5.6), for re-anchoring.
    public var anchorHash: String
    public var resolved: Bool
    public var createdAt: Date
    /// The review session the thread belongs to (v3); nil for single-commit review.
    public var sessionId: Int64?

    public init(id: Int64? = nil, repoId: Int64, commitOid: String?, baseOid: String? = nil, headOid: String? = nil,
                path: String, side: DiffSide, lineStart: Int, lineEnd: Int, anchorHash: String,
                resolved: Bool = false, createdAt: Date, sessionId: Int64? = nil) {
        self.id = id; self.repoId = repoId; self.commitOid = commitOid; self.baseOid = baseOid
        self.headOid = headOid; self.path = path; self.side = side; self.lineStart = lineStart
        self.lineEnd = lineEnd; self.anchorHash = anchorHash; self.resolved = resolved; self.createdAt = createdAt
        self.sessionId = sessionId
    }
    public init(row: Row) {
        id = row["id"]; repoId = row["repo_id"]; commitOid = row["commit_oid"]
        baseOid = row["base_oid"]; headOid = row["head_oid"]; path = row["path"]
        side = DiffSide(rawValue: row["side"]) ?? .new
        lineStart = row["line_start"]; lineEnd = row["line_end"]; anchorHash = row["anchor_hash"]
        resolved = row["resolved"]; createdAt = Date(db: row["created_at"])
        sessionId = row["session_id"]
    }
    public func encode(to c: inout PersistenceContainer) {
        c["id"] = id; c["repo_id"] = repoId; c["commit_oid"] = commitOid
        c["base_oid"] = baseOid; c["head_oid"] = headOid; c["path"] = path
        c["side"] = side.rawValue; c["line_start"] = lineStart; c["line_end"] = lineEnd
        c["anchor_hash"] = anchorHash; c["resolved"] = resolved; c["created_at"] = createdAt.db
        c["session_id"] = sessionId
    }
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public struct CommentRecord: Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "comment"
    public var id: Int64?
    public var threadId: Int64
    public var bodyMd: String
    public var author: String
    public var createdAt: Date
    public var editedAt: Date?

    public init(id: Int64? = nil, threadId: Int64, bodyMd: String, author: String, createdAt: Date, editedAt: Date? = nil) {
        self.id = id; self.threadId = threadId; self.bodyMd = bodyMd; self.author = author
        self.createdAt = createdAt; self.editedAt = editedAt
    }
    public init(row: Row) {
        id = row["id"]; threadId = row["thread_id"]; bodyMd = row["body_md"]; author = row["author"]
        createdAt = Date(db: row["created_at"])
        editedAt = (row["edited_at"] as Double?).map(Date.init(db:))
    }
    public func encode(to c: inout PersistenceContainer) {
        c["id"] = id; c["thread_id"] = threadId; c["body_md"] = bodyMd; c["author"] = author
        c["created_at"] = createdAt.db; c["edited_at"] = editedAt?.db
    }
    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// What the UI supplies to start a thread on a single commit.
public struct NewThread: Hashable, Sendable {
    public var commit: ObjectID
    public var path: String
    public var side: DiffSide
    public var lines: ClosedRange<Int>
    public var anchorHash: String
    public var body: String
    public var author: String
    public init(commit: ObjectID, path: String, side: DiffSide, lines: ClosedRange<Int>,
                anchorHash: String, body: String, author: String) {
        self.commit = commit; self.path = path; self.side = side; self.lines = lines
        self.anchorHash = anchorHash; self.body = body; self.author = author
    }
}


// MARK: - Review sessions (v3, M2-03)

/// What a session reviews: a range `base...head` (like a pull request's "Files changed"), or
/// the working tree against `HEAD`.
public enum SessionKind: String, Codable, Sendable, CaseIterable {
    case range, worktree
}

/// A review session (design plan §7.2). It is keyed by ref names, not object names, so it
/// follows a branch as it moves; `baseOid`/`headOid` are what the refs pointed at when the
/// session was last opened, to tell that new commits arrived.
public struct ReviewSessionRecord: Hashable, Sendable, Identifiable, FetchableRecord, TableRecord {
    public static let databaseTableName = "review_session"
    public var id: Int64
    public var repoId: Int64
    public var kind: SessionKind
    /// For example `main`; `HEAD` for a working-tree session.
    public var baseRef: String
    /// For example `feature`; empty for a working-tree session.
    public var headRef: String
    /// The merge base when last opened.
    public var baseOid: String?
    /// The head commit when last opened.
    public var headOid: String?
    public var status: ReviewStatus
    public var createdAt: Date
    public var updatedAt: Date

    /// `main...feature`, or `HEAD` for the working tree.
    public var title: String { kind == .range ? "\(baseRef)...\(headRef)" : baseRef }

    public init(row: Row) {
        id = row["id"]; repoId = row["repo_id"]
        kind = SessionKind(rawValue: row["kind"]) ?? .range
        baseRef = row["base_ref"]; headRef = row["head_ref"]
        baseOid = row["base_oid"]; headOid = row["head_oid"]
        status = ReviewStatus(rawValue: row["status"]) ?? .unreviewed
        createdAt = Date(db: row["created_at"]); updatedAt = Date(db: row["updated_at"])
    }
}

/// A file marked viewed in a session, with the blob it had (§5.7: the mark clears when the
/// file changes, for example after the head branch moves).
public struct SessionFileViewRecord: Hashable, Sendable, FetchableRecord, TableRecord {
    public static let databaseTableName = "session_file_view"
    public var id: Int64
    public var sessionId: Int64
    public var path: String
    public var blobOid: String?
    public var viewedAt: Date

    public init(row: Row) {
        id = row["id"]; sessionId = row["session_id"]; path = row["path"]
        blobOid = row["blob_oid"]; viewedAt = Date(db: row["viewed_at"])
    }
}
