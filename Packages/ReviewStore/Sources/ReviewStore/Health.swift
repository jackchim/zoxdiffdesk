import Diagnostics
import Foundation
import GRDB

// MARK: - Database health and write failures (M2-23, design plan §4.8; M2-25, §10b)

/// What the database file looks like before the app opens it for writing.
public enum StoreHealth: Equatable, Sendable {
    /// Missing (a new one is made), or readable with migrations this build knows.
    case ok
    /// Written by a newer version of the app: it has migrations this build does not know. It is
    /// opened read-only so nothing of the newer version's data is lost (§10b).
    case newer(unknown: [String])
    /// `PRAGMA quick_check` failed, or the file is not a database. It is opened read-only, if
    /// it opens at all, and the user is shown how to restore a backup (§4.8).
    case damaged(String)
}

/// Why a write failed, in the terms of the error table (§4.8).
public enum StoreFailure: String, Error, Equatable, Sendable {
    /// `SQLITE_FULL`: the disk, or the database's page limit, is full.
    case full = "store.full"
    /// `SQLITE_BUSY` after waiting 5 seconds, or `SQLITE_LOCKED`.
    case busy = "store.busy"
    /// The store was opened read-only.
    case readOnly = "store.readOnly"

    /// The failure a database error stands for; nil for errors that retrying won't fix.
    public init?(_ error: any Error) {
        if let f = error as? StoreFailure { self = f; return }
        guard let e = error as? DatabaseError else { return nil }
        switch e.resultCode {
        case .SQLITE_FULL: self = .full
        case .SQLITE_BUSY, .SQLITE_LOCKED: self = .busy
        case .SQLITE_READONLY: self = .readOnly
        default: return nil
        }
    }

    /// The error code written to the log.
    public var code: String { rawValue }
}

extension ReviewStore {
    /// Looks at the database at `url` without changing it.
    public static func inspect(_ url: URL) -> StoreHealth {
        guard FileManager.default.fileExists(atPath: url.path) else { return .ok }
        do {
            var config = Configuration()
            config.readonly = true
            let q = try DatabaseQueue(path: url.path, configuration: config)
            defer { try? q.close() }
            let ok = try q.read { try String.fetchAll($0, sql: "PRAGMA quick_check") } == ["ok"]
            guard ok else {
                AppLog.error(.store, code: "store.corrupt", "quick_check failed before opening")
                return .damaged("quick_check failed")
            }
            let applied = try q.read { try appliedIdentifiers($0) }
            let known = Set(ReviewStoreSchema.migrator.migrations)
            let unknown = applied.filter { !known.contains($0) }
            if !unknown.isEmpty {
                AppLog.notice(.store, "database has \(unknown.count) migrations from a newer version")
                return .newer(unknown: unknown)
            }
            return .ok
        } catch {
            AppLog.error(.store, code: "store.corrupt", "can't read the database: \(StoreFailure(error)?.code ?? "unreadable")")
            return .damaged(String(describing: error))
        }
    }

    /// Opens the database at `url` without migrating it; every write fails with
    /// `StoreFailure.readOnly`. Used for a damaged database and for one from a newer version.
    public init(readOnly url: URL, now: @escaping @Sendable () -> Date = Date.init) throws {
        var config = Configuration()
        config.readonly = true
        config.foreignKeysEnabled = true
        config.busyMode = .timeout(5)
        let q = try DatabaseQueue(path: url.path, configuration: config)
        self.init(writer: q, url: url, now: now)
    }

    /// Whether writes are refused.
    public var isReadOnly: Bool { db.configuration.readonly }

    /// Every migration recorded in the file, including ones this build does not register
    /// (GRDB's `appliedMigrations` lists only registered ones).
    static func appliedIdentifiers(_ db: Database) throws -> [String] {
        guard try db.tableExists("grdb_migrations") else { return [] }
        return try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY rowid")
    }

    /// The id of a repository already in the database, without writing anything; for a
    /// read-only store, where `repository(identity:displayName:path:)` can't record it.
    public func existingRepository(identity: String) throws -> Int64? {
        try db.read { try Int64.fetchOne($0, sql: "SELECT id FROM repository WHERE identity = ?", arguments: [identity]) }
    }

    /// Tests: lets the file grow by at most `extraPages` pages, so the next large write fails
    /// with `SQLITE_FULL` as on a full disk; nil lifts the limit.
    func limitPages(_ extraPages: Int?) throws {
        try db.writeWithoutTransaction { d in
            if let extraPages {
                let n = try Int.fetchOne(d, sql: "PRAGMA page_count") ?? 0
                _ = try Int.fetchOne(d, sql: "PRAGMA max_page_count = \(n + extraPages)")
            } else {
                _ = try Int.fetchOne(d, sql: "PRAGMA max_page_count = 4294967294")
            }
        }
    }
}
