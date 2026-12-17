import DiffCore
import Foundation
import GRDB

// MARK: - Export format (M2-15, design plan §10b "导出格式版本")

/// A JSON export of reviews: commit reviews and range sessions with their status, viewed files
/// and comment threads. `docs/export-schema-v1.json` is the format's definition.
///
/// Adding optional fields keeps `schemaVersion`; removing, renaming or changing the meaning of
/// a field raises it. Import accepts the current and the previous major version.
public struct ReviewExport: Codable, Hashable, Sendable {
    /// The format version written by this build.
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// The app that wrote the file, for example "0.0.1".
    public var appVersion: String
    public var exportedAt: Date
    public var repository: Repository
    public var reviews: [Review]

    public init(appVersion: String, exportedAt: Date, repository: Repository, reviews: [Review]) {
        schemaVersion = Self.currentSchemaVersion
        self.appVersion = appVersion; self.exportedAt = exportedAt
        self.repository = repository; self.reviews = reviews
    }

    /// The repository, by the identity that survives moving or re-cloning it (§5.3).
    public struct Repository: Codable, Hashable, Sendable {
        public var identity: String
        public var displayName: String
        public init(identity: String, displayName: String) { self.identity = identity; self.displayName = displayName }
    }

    /// What a review covers.
    public enum Kind: String, Codable, Hashable, Sendable {
        /// One commit against its first parent.
        case commit
        /// `baseRef...headRef`.
        case range
        /// The working tree.
        case worktree
    }

    /// One commit review or one session.
    public struct Review: Codable, Hashable, Sendable {
        public var kind: Kind
        /// The commit, for `commit`.
        public var commit: String?
        public var baseRef: String?
        public var headRef: String?
        /// For a session: the merge base and head when it was last opened.
        public var baseOid: String?
        public var headOid: String?
        public var status: ReviewStatus
        public var viewed: [Viewed]
        public var threads: [Thread]

        public init(kind: Kind, commit: String? = nil, baseRef: String? = nil, headRef: String? = nil,
                    baseOid: String? = nil, headOid: String? = nil, status: ReviewStatus,
                    viewed: [Viewed] = [], threads: [Thread] = []) {
            self.kind = kind; self.commit = commit; self.baseRef = baseRef; self.headRef = headRef
            self.baseOid = baseOid; self.headOid = headOid; self.status = status
            self.viewed = viewed; self.threads = threads
        }

        /// `abc1234`, `main...feature` or `HEAD`, for titles.
        public var title: String {
            switch kind {
            case .commit: String((commit ?? "").prefix(10))
            case .range: "\(baseRef ?? "")...\(headRef ?? "")"
            case .worktree: baseRef ?? "HEAD"
            }
        }
    }

    /// A file marked viewed, with the blob it had then.
    public struct Viewed: Codable, Hashable, Sendable {
        public var path: String
        public var blob: String?
        public var viewedAt: Date
        public init(path: String, blob: String?, viewedAt: Date) { self.path = path; self.blob = blob; self.viewedAt = viewedAt }
    }

    /// A comment thread on lines of one side of a file.
    public struct Thread: Codable, Hashable, Sendable {
        public var path: String
        /// "old" or "new".
        public var side: String
        public var lineStart: Int
        public var lineEnd: Int
        public var anchorHash: String
        public var resolved: Bool
        public var createdAt: Date
        /// For a session thread: the merge base and head it was written against.
        public var baseOid: String?
        public var headOid: String?
        public var comments: [Comment]

        public init(path: String, side: String, lineStart: Int, lineEnd: Int, anchorHash: String, resolved: Bool,
                    createdAt: Date, baseOid: String? = nil, headOid: String? = nil, comments: [Comment]) {
            self.path = path; self.side = side; self.lineStart = lineStart; self.lineEnd = lineEnd
            self.anchorHash = anchorHash; self.resolved = resolved; self.createdAt = createdAt
            self.baseOid = baseOid; self.headOid = headOid; self.comments = comments
        }
    }

    public struct Comment: Codable, Hashable, Sendable {
        public var author: String
        /// Markdown.
        public var body: String
        public var createdAt: Date
        public var editedAt: Date?
        public init(author: String, body: String, createdAt: Date, editedAt: Date? = nil) {
            self.author = author; self.body = body; self.createdAt = createdAt; self.editedAt = editedAt
        }
    }

    /// Why a file can't be imported.
    public enum ImportError: Error, Equatable, CustomStringConvertible {
        /// Not a ZoxDiffDesk export, or damaged.
        case unreadable(String)
        /// Written by a newer version of the app.
        case newerVersion(found: Int, supported: Int)
        /// Older than the previous major version.
        case olderVersion(found: Int, supported: Int)

        public var description: String {
            switch self {
            case .unreadable(let why): "The file is not a ZoxDiffDesk review export (\(why))."
            case .newerVersion(let found, let supported):
                "The file uses export format \(found); this version reads formats up to \(supported). Update ZoxDiffDesk to import it."
            case .olderVersion(let found, let supported):
                "The file uses export format \(found), which is too old; this version reads formats \(supported - 1) and \(supported)."
            }
        }
    }

    // MARK: Encoding

    /// Pretty-printed JSON with sorted keys and ISO 8601 times in milliseconds.
    public func jsonData() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(Self.formatTime(date))
        }
        return try e.encode(self)
    }

    /// Reads an export, checking its version first so a newer file gets a clear answer.
    public static func decode(_ data: Data) throws -> ReviewExport {
        struct Probe: Decodable { var schemaVersion: Int }
        let probe: Probe
        do { probe = try JSONDecoder().decode(Probe.self, from: data) } catch {
            throw ImportError.unreadable("no schemaVersion")
        }
        if probe.schemaVersion > currentSchemaVersion {
            throw ImportError.newerVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        if probe.schemaVersion < currentSchemaVersion - 1 {
            throw ImportError.olderVersion(found: probe.schemaVersion, supported: currentSchemaVersion)
        }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            if let date = parseTime(s) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an ISO 8601 time: \(s)")
        }
        do { return try d.decode(ReviewExport.self, from: data) } catch let e as DecodingError {
            throw ImportError.unreadable(String(describing: e))
        }
    }

    /// `2027-01-15T08:00:07.750Z`: UTC, to the millisecond. Written by hand so the same time
    /// always gives the same text on every platform.
    public static func formatTime(_ date: Date) -> String {
        let ms = (date.timeIntervalSince1970 * 1000).rounded()
        let seconds = (ms / 1000).rounded(.down)
        let frac = Int(ms - seconds * 1000)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let whole = f.string(from: Date(timeIntervalSince1970: seconds))
        let digits = String(frac)
        return String(whole.dropLast()) + "." + String(repeating: "0", count: 3 - digits.count) + digits + "Z"
    }

    /// Reads `formatTime`'s text, or an ISO 8601 time with or without fractions of a second.
    /// The result is rounded to the millisecond.
    public static func parseTime(_ text: String) -> Date? {
        var whole = text, fraction = 0.0
        if let dot = text.firstIndex(of: "."), let end = text[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) {
            let digits = text[text.index(after: dot)..<end]
            guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
            fraction = Double("0." + digits) ?? 0
            whole = String(text[..<dot] + text[end...])
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        guard let base = f.date(from: whole) else { return nil }
        let ms = ((base.timeIntervalSince1970 + fraction) * 1000).rounded()
        return Date(timeIntervalSince1970: ms / 1000)
    }
}

/// What an import added; things already in the database are not added twice.
public struct ImportSummary: Hashable, Sendable {
    public var reviews = 0
    public var threads = 0
    public var comments = 0
    public var viewed = 0
    public init() {}
}

// MARK: - Store

extension ReviewStore {
    /// Every review of a repository: commits with a status, viewed file or comment, and all
    /// sessions. Commits come oldest first by their first activity, then sessions.
    public func exportAll(repo: Int64, appVersion: String) throws -> ReviewExport {
        let at = now()
        return try db.read { db in
            let commits = try String.fetchAll(db, sql: """
                SELECT commit_oid FROM (
                  SELECT commit_oid, updated_at AS t FROM commit_review WHERE repo_id = ? AND status != 'unreviewed'
                  UNION ALL SELECT commit_oid, viewed_at FROM file_view WHERE repo_id = ?
                  UNION ALL SELECT commit_oid, created_at FROM thread WHERE repo_id = ? AND commit_oid IS NOT NULL)
                GROUP BY commit_oid ORDER BY MIN(t), commit_oid
                """, arguments: [repo, repo, repo])
            let sessions = try Int64.fetchAll(db, sql: "SELECT id FROM review_session WHERE repo_id = ? ORDER BY created_at, id",
                                              arguments: [repo])
            return try Self.document(db, repo: repo, appVersion: appVersion, at: at,
                                     reviews: commits.map { try Self.commitReview(db, repo: repo, commit: $0) }
                                        + sessions.map { try Self.sessionReview(db, session: $0) })
        }
    }

    /// One commit's review.
    public func export(repo: Int64, commit: ObjectID, appVersion: String) throws -> ReviewExport {
        let at = now()
        return try db.read { db in
            try Self.document(db, repo: repo, appVersion: appVersion, at: at,
                              reviews: [Self.commitReview(db, repo: repo, commit: commit.hex)])
        }
    }

    /// One session's review.
    public func export(session: Int64, appVersion: String) throws -> ReviewExport {
        let at = now()
        return try db.read { db in
            guard let s = try ReviewSessionRecord.fetchOne(db, key: session) else {
                throw DatabaseError(message: "no review session \(session)")
            }
            return try Self.document(db, repo: s.repoId, appVersion: appVersion, at: at,
                                     reviews: [Self.sessionReview(db, session: session)])
        }
    }

    private static func document(_ db: Database, repo: Int64, appVersion: String, at: Date,
                                 reviews: [ReviewExport.Review]) throws -> ReviewExport {
        guard let r = try RepositoryRecord.fetchOne(db, key: repo) else { throw DatabaseError(message: "no repository \(repo)") }
        return ReviewExport(appVersion: appVersion, exportedAt: at,
                            repository: .init(identity: r.identity, displayName: r.displayName), reviews: reviews)
    }

    private static func commitReview(_ db: Database, repo: Int64, commit: String) throws -> ReviewExport.Review {
        let status = try CommitReviewRecord.filter(Column("repo_id") == repo && Column("commit_oid") == commit)
            .fetchOne(db)?.status ?? .unreviewed
        let viewed = try FileViewRecord.filter(Column("repo_id") == repo && Column("commit_oid") == commit)
            .order(Column("path")).fetchAll(db)
            .map { ReviewExport.Viewed(path: $0.path, blob: $0.blobOid, viewedAt: $0.viewedAt) }
        let threads = try ThreadRecord
            .filter(Column("repo_id") == repo && Column("commit_oid") == commit && Column("session_id") == nil)
            .order(Column("path"), Column("line_start"), Column("id")).fetchAll(db)
        return ReviewExport.Review(kind: .commit, commit: commit, status: status, viewed: viewed,
                                   threads: try threads.map { try exportThread(db, $0) })
    }

    private static func sessionReview(_ db: Database, session: Int64) throws -> ReviewExport.Review {
        guard let s = try ReviewSessionRecord.fetchOne(db, key: session) else {
            throw DatabaseError(message: "no review session \(session)")
        }
        let viewed = try SessionFileViewRecord.filter(Column("session_id") == session).order(Column("path")).fetchAll(db)
            .map { ReviewExport.Viewed(path: $0.path, blob: $0.blobOid, viewedAt: $0.viewedAt) }
        let threads = try ThreadRecord.filter(Column("session_id") == session)
            .order(Column("path"), Column("line_start"), Column("id")).fetchAll(db)
        return ReviewExport.Review(kind: s.kind == .range ? .range : .worktree, baseRef: s.baseRef, headRef: s.headRef,
                                   baseOid: s.baseOid, headOid: s.headOid, status: s.status, viewed: viewed,
                                   threads: try threads.map { try exportThread(db, $0) })
    }

    private static func exportThread(_ db: Database, _ t: ThreadRecord) throws -> ReviewExport.Thread {
        let comments = try CommentRecord.filter(Column("thread_id") == t.id).order(Column("created_at"), Column("id"))
            .fetchAll(db)
            .map { ReviewExport.Comment(author: $0.author, body: $0.bodyMd, createdAt: $0.createdAt, editedAt: $0.editedAt) }
        return ReviewExport.Thread(path: t.path, side: t.side.rawValue, lineStart: t.lineStart, lineEnd: t.lineEnd,
                                   anchorHash: t.anchorHash, resolved: t.resolved, createdAt: t.createdAt,
                                   baseOid: t.baseOid, headOid: t.headOid, comments: comments)
    }

    /// Adds an export's reviews to the database in one transaction (US-15). The repository is
    /// found by identity, or added. Status is taken from the file; viewed marks are added or
    /// updated; a thread already present (same place, fingerprint and creation time) is not
    /// added again, so importing the same file twice changes nothing.
    @discardableResult
    public func importReviews(_ e: ReviewExport) throws -> ImportSummary {
        let t = now()
        return try db.write { db in
            var summary = ImportSummary()
            let repo: Int64
            if let r = try RepositoryRecord.filter(Column("identity") == e.repository.identity).fetchOne(db), let id = r.id {
                repo = id
            } else {
                var r = RepositoryRecord(identity: e.repository.identity, displayName: e.repository.displayName,
                                         lastPath: nil, createdAt: t)
                try r.insert(db)
                guard let id = r.id else { throw DatabaseError(message: "repository was not saved") }
                repo = id
            }
            for review in e.reviews {
                summary.reviews += 1
                switch review.kind {
                case .commit:
                    guard let commit = review.commit, !commit.isEmpty else { continue }
                    try db.execute(sql: """
                        INSERT INTO commit_review (repo_id, commit_oid, status, updated_at) VALUES (?, ?, ?, ?)
                        ON CONFLICT (repo_id, commit_oid) DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at
                        """, arguments: [repo, commit, review.status.rawValue, t.timeIntervalSince1970])
                    for v in review.viewed {
                        try db.execute(sql: """
                            INSERT INTO file_view (repo_id, commit_oid, path, blob_oid, viewed_at) VALUES (?, ?, ?, ?, ?)
                            ON CONFLICT (repo_id, commit_oid, path) DO UPDATE SET blob_oid = excluded.blob_oid, viewed_at = excluded.viewed_at
                            """, arguments: [repo, commit, v.path, v.blob, v.viewedAt.timeIntervalSince1970])
                        summary.viewed += 1
                    }
                    try Self.importThreads(db, review.threads, repo: repo, commit: commit, session: nil, into: &summary)
                case .range, .worktree:
                    let kind: SessionKind = review.kind == .range ? .range : .worktree
                    let base = review.baseRef ?? "HEAD", head = review.headRef ?? ""
                    try db.execute(sql: """
                        INSERT INTO review_session (repo_id, kind, base_ref, head_ref, base_oid, head_oid, status, created_at, updated_at)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT (repo_id, kind, base_ref, head_ref) DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at
                        """, arguments: [repo, kind.rawValue, base, head, review.baseOid, review.headOid,
                                         review.status.rawValue, t.timeIntervalSince1970, t.timeIntervalSince1970])
                    guard let session = try Int64.fetchOne(db, sql: """
                        SELECT id FROM review_session WHERE repo_id = ? AND kind = ? AND base_ref = ? AND head_ref = ?
                        """, arguments: [repo, kind.rawValue, base, head]) else { throw DatabaseError(message: "session was not saved") }
                    for v in review.viewed {
                        try db.execute(sql: """
                            INSERT INTO session_file_view (session_id, path, blob_oid, viewed_at) VALUES (?, ?, ?, ?)
                            ON CONFLICT (session_id, path) DO UPDATE SET blob_oid = excluded.blob_oid, viewed_at = excluded.viewed_at
                            """, arguments: [session, v.path, v.blob, v.viewedAt.timeIntervalSince1970])
                        summary.viewed += 1
                    }
                    try Self.importThreads(db, review.threads, repo: repo, commit: nil, session: session, into: &summary)
                }
            }
            return summary
        }
    }

    private static func importThreads(_ db: Database, _ threads: [ReviewExport.Thread], repo: Int64, commit: String?,
                                      session: Int64?, into summary: inout ImportSummary) throws {
        for x in threads {
            guard let side = DiffSide(rawValue: x.side), !x.comments.isEmpty else { continue }
            // Times are compared to the millisecond, which is what the export keeps.
            let ms = (x.createdAt.timeIntervalSince1970 * 1000).rounded()
            let exists = try Bool.fetchOne(db, sql: """
                SELECT EXISTS (SELECT 1 FROM thread WHERE repo_id = ? AND commit_oid IS ? AND session_id IS ?
                  AND path = ? AND side = ? AND line_start = ? AND line_end = ? AND anchor_hash = ?
                  AND ROUND(created_at * 1000) = ?)
                """, arguments: [repo, commit, session, x.path, side.rawValue, x.lineStart, x.lineEnd, x.anchorHash, ms]) ?? false
            if exists { continue }
            var thread = ThreadRecord(repoId: repo, commitOid: commit, baseOid: x.baseOid, headOid: x.headOid,
                                      path: x.path, side: side, lineStart: x.lineStart, lineEnd: x.lineEnd,
                                      anchorHash: x.anchorHash, resolved: x.resolved, createdAt: x.createdAt,
                                      sessionId: session)
            try thread.insert(db)
            guard let id = thread.id else { throw DatabaseError(message: "thread was not saved") }
            summary.threads += 1
            for c in x.comments {
                var record = CommentRecord(threadId: id, bodyMd: c.body, author: c.author, createdAt: c.createdAt,
                                           editedAt: c.editedAt)
                try record.insert(db)
                summary.comments += 1
            }
        }
    }
}
