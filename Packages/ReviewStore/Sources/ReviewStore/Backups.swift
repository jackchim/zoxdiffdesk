import Diagnostics
import Foundation
import GRDB

// MARK: - Backups and restore (M2-25, design plan §10b "数据版本、备份与恢复")

/// A copy of the review database in `Backups/`.
public struct BackupInfo: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        /// `daily-<date>.sqlite`: the day's automatic copy.
        case daily
        /// `pre-migration-<from>-<to>.sqlite`: taken before a migration.
        case preMigration
        /// `replaced-<time>.sqlite`: the database that a restore replaced.
        case replaced
        case other
    }

    public var url: URL
    public var kind: Kind
    public var date: Date
    /// Rows in `repository` and `comment`, or nil when the copy can't be read.
    public var repositories: Int?
    public var comments: Int?
}

/// What the daily backup did.
public struct DailyBackupResult: Hashable, Sendable {
    /// The new copy, or nil when today's copy already existed.
    public var backup: URL?
    /// Older daily copies removed to keep seven.
    public var removed: [URL]
    /// `PRAGMA integrity_check` of the new copy, run once a week; nil when not run this time.
    public var integrity: String?
}

/// Why a restore did not happen. The database in place is left as it was.
public enum RestoreError: Error, Equatable, CustomStringConvertible {
    /// The copy is not a review database this build can open.
    case unreadableBackup(String)

    public var description: String {
        switch self {
        case .unreadableBackup(let why): "The backup can't be opened: \(why)"
        }
    }
}

extension ReviewStore {
    /// Daily copies kept in `Backups/`.
    public static let dailyBackupsKept = 7

    /// `PRAGMA quick_check`, run at every launch; true when it answers "ok".
    public func quickCheck() throws -> Bool {
        let ok = try db.read { try String.fetchAll($0, sql: "PRAGMA quick_check") } == ["ok"]
        if !ok { AppLog.error(.store, code: "store.corrupt", "quick_check failed") }
        return ok
    }

    /// What a diagnostic report may say about the database (§10b): the schema version and
    /// the number of rows in each table, never a row itself, and the last integrity check.
    public func summary() throws -> (version: String, rows: [String: Int], lastIntegrityCheck: String?) {
        let (version, rows) = try db.read { d -> (String, [String: Int]) in
            let applied = try ReviewStoreSchema.migrator.appliedMigrations(d)
            let tables = try String.fetchAll(d, sql: """
                SELECT name FROM sqlite_master WHERE type = 'table'
                AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%' ORDER BY name
                """)
            var rows: [String: Int] = [:]
            for t in tables {
                let quoted = "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                rows[t] = try Int.fetchOne(d, sql: "SELECT COUNT(*) FROM \(quoted)") ?? 0
            }
            return (applied.last ?? "none", rows)
        }
        var last: String?
        if let url {
            let file = Self.backupDirectory(for: url).appendingPathComponent("last-integrity-result")
            last = (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) }
        }
        return (version, rows, last)
    }

    /// The day's backup (§10b): on the first launch of a day, copies the database with SQLite's
    /// online backup to `Backups/daily-<yyyy-MM-dd>.sqlite`, keeps the newest seven, and once a
    /// week runs `PRAGMA integrity_check` on the copy. Reviews can go on while it runs.
    public func dailyBackup(calendar: Calendar = .current) throws -> DailyBackupResult {
        guard let url else { return DailyBackupResult(backup: nil, removed: [], integrity: nil) }
        let date = now()
        let dir = Self.backupDirectory(for: url)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let target = dir.appendingPathComponent("daily-\(day).sqlite")
        guard !FileManager.default.fileExists(atPath: target.path) else {
            return DailyBackupResult(backup: nil, removed: [], integrity: nil)
        }
        let partial = dir.appendingPathComponent("daily-\(day).sqlite.partial")
        try? FileManager.default.removeItem(at: partial)
        let copy = try DatabaseQueue(path: partial.path)
        try db.backup(to: copy)
        var integrity: String?
        let marker = dir.appendingPathComponent("last-integrity-check")
        let lastCheck = (try? Data(contentsOf: marker)).flatMap { Double(String(decoding: $0, as: UTF8.self)) }
        if lastCheck.map({ date.timeIntervalSince1970 - $0 >= 7 * 86_400 }) ?? true {
            integrity = try copy.read { try String.fetchAll($0, sql: "PRAGMA integrity_check") }.joined(separator: "\n")
            try Data(String(date.timeIntervalSince1970).utf8).write(to: marker, options: .atomic)
            let verdict = integrity == "ok" ? "ok" : "failed"
            let stamp = ISO8601DateFormatter().string(from: date)
            try? Data("\(verdict) at \(stamp)".utf8).write(to: dir.appendingPathComponent("last-integrity-result"), options: .atomic)
            if verdict == "ok" { AppLog.notice(.store, "integrity_check ok") }
            else { AppLog.error(.store, code: "store.integrityCheckFailed", "integrity_check failed") }
        }
        try copy.close()
        try FileManager.default.moveItem(at: partial, to: target)

        let daily = Self.backups(in: dir).filter { $0.kind == .daily }.sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
        var removed: [URL] = []
        for old in daily.dropFirst(Self.dailyBackupsKept) {
            try FileManager.default.removeItem(at: old.url)
            removed.append(old.url)
        }
        AppLog.notice(.store, "daily backup written, \(removed.count) old removed")
        return DailyBackupResult(backup: target, removed: removed, integrity: integrity)
    }

    /// Closes the database. The store can't be used afterwards; restore needs this first.
    public func close() throws {
        try db.close()
    }

    /// Every copy in `Backups/` beside the database at `url`, newest first, with its size in
    /// repositories and comments ("设置 > 数据 > 从备份恢复").
    public static func backups(for url: URL) -> [BackupInfo] {
        backups(in: backupDirectory(for: url)).sorted { $0.date > $1.date }
    }

    static func backups(in dir: URL) -> [BackupInfo] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "sqlite" }.map { f in
            let name = f.lastPathComponent
            let kind: BackupInfo.Kind = name.hasPrefix("daily-") ? .daily
                : name.hasPrefix("pre-migration-") ? .preMigration
                : name.hasPrefix("replaced-") ? .replaced : .other
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            // Not read-only: a copy of a WAL database needs its -shm file made to be read.
            let counts = try? DatabaseQueue(path: f.path).read { db in
                (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM repository") ?? 0,
                 try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM comment") ?? 0)
            }
            return BackupInfo(url: f, kind: kind, date: date, repositories: counts?.0, comments: counts?.1)
        }
    }

    /// Puts a backup in place of the database at `url` (§10b "恢复"). The store on `url` must
    /// be closed first. The current file is moved to `Backups/replaced-<time>.sqlite`, never
    /// overwritten, so a restore can itself be undone; if any step fails, it is put back.
    /// Returns the new store, migrated to this build's schema, and where the old file went.
    public static func restore(_ backup: URL, to url: URL, now: @escaping @Sendable () -> Date = Date.init)
        throws -> (store: ReviewStore, replaced: URL?) {
        let fm = FileManager.default
        // The copy must be a database this build can open, checked before anything moves.
        do {
            let q = try DatabaseQueue(path: backup.path)
            let ok = try q.read { try String.fetchAll($0, sql: "PRAGMA quick_check") } == ["ok"]
            // Every applied migration, including ones this build does not know.
            let applied = try q.read { try ReviewStore.appliedIdentifiers($0) }
            try q.close()
            guard ok else { throw RestoreError.unreadableBackup("quick_check failed") }
            let known = Set(ReviewStoreSchema.migrator.migrations)
            guard !applied.isEmpty, applied.allSatisfy(known.contains) else {
                throw RestoreError.unreadableBackup("not a review database of this or an earlier version")
            }
        } catch let e as RestoreError {
            throw e
        } catch {
            throw RestoreError.unreadableBackup(String(describing: error))
        }

        let dir = backupDirectory(for: url)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(now().timeIntervalSince1970)
        let sidecars = ["", "-wal", "-shm"]
        var replaced: URL?
        var moved: [(from: URL, to: URL)] = []
        func putBack() {
            for s in sidecars { try? fm.removeItem(at: URL(fileURLWithPath: url.path + s)) }
            for m in moved.reversed() { try? fm.moveItem(at: m.to, to: m.from) }
        }
        do {
            if fm.fileExists(atPath: url.path) {
                var target = dir.appendingPathComponent("replaced-\(stamp).sqlite")
                var n = 1
                while fm.fileExists(atPath: target.path) {
                    target = dir.appendingPathComponent("replaced-\(stamp)-\(n).sqlite"); n += 1
                }
                for s in sidecars {
                    let from = URL(fileURLWithPath: url.path + s), to = URL(fileURLWithPath: target.path + s)
                    if fm.fileExists(atPath: from.path) {
                        try fm.moveItem(at: from, to: to)
                        moved.append((from, to))
                    }
                }
                replaced = target
            }
            let copy = try DatabaseQueue(path: url.path)
            let source = try DatabaseQueue(path: backup.path)
            try source.backup(to: copy)
            try source.close()
            try copy.close()
            let store = try ReviewStore(url: url, now: now)
            return (store, replaced)
        } catch {
            putBack()
            throw error
        }
    }
}
