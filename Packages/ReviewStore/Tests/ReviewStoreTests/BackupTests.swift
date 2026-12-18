import Foundation
import Testing
import DiffCore
import ReviewStore

private func oid(_ c: Character) -> ObjectID { ObjectID(hex: String(repeating: c, count: 40))! }

/// M2-25: daily backups, integrity checks and restore (design plan §10b).
@Suite(.serialized)
struct BackupTests {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var t: Double = 1_800_000_000
        func now() -> Date { lock.lock(); defer { lock.unlock() }; return Date(timeIntervalSince1970: t) }
        func advance(days: Double) { lock.lock(); t += days * 86_400; lock.unlock() }
    }

    private static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? c.timeZone
        return c
    }

    private static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("zdd-backup-\(UUID().uuidString)")
    }

    @Test func dailyBackupOncePerDayKeepsSevenAndChecksWeekly() async throws {
        let dir = Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = Clock()
        let url = dir.appendingPathComponent("reviews.sqlite")
        let store = try ReviewStore(url: url, now: clock.now)
        _ = try await store.repository(identity: "r", displayName: "r", path: nil)
        #expect(try await store.quickCheck())

        let first = try await store.dailyBackup(calendar: Self.utc)
        #expect(first.backup?.lastPathComponent == "daily-2027-01-15.sqlite")
        #expect(first.integrity == "ok")
        let again = try await store.dailyBackup(calendar: Self.utc)
        #expect(again.backup == nil)                                   // once a day

        var checks = 0
        for _ in 1...9 {
            clock.advance(days: 1)
            let r = try await store.dailyBackup(calendar: Self.utc)
            #expect(r.backup != nil)
            if r.integrity != nil { checks += 1 }
        }
        #expect(checks == 1)                                           // day 7 only
        let daily = ReviewStore.backups(for: url).filter { $0.kind == .daily }
        #expect(daily.count == ReviewStore.dailyBackupsKept)
        #expect(daily.map(\.url.lastPathComponent).sorted().first == "daily-2027-01-18.sqlite")
        #expect(daily.allSatisfy { $0.repositories == 1 && $0.comments == 0 })
    }

    @Test func restorePutsBackupInPlaceAndCanBeUndone() async throws {
        let dir = Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = Clock()
        let url = dir.appendingPathComponent("reviews.sqlite")
        let store = try ReviewStore(url: url, now: clock.now)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        _ = try await store.addThread(NewThread(commit: oid("a"), path: "a", side: .new, lines: 1...1, anchorHash: "h",
                                                body: "kept", author: "me"), repo: repo)
        let backup = try #require(try await store.dailyBackup(calendar: Self.utc).backup)
        _ = try await store.addThread(NewThread(commit: oid("a"), path: "b", side: .new, lines: 2...2, anchorHash: "h",
                                                body: "after the backup", author: "me"), repo: repo)
        try await store.close()

        clock.advance(days: 0.5)
        let (restored, replaced) = try ReviewStore.restore(backup, to: url, now: clock.now)
        let replacedFile = try #require(replaced)
        #expect(replacedFile.lastPathComponent.hasPrefix("replaced-"))
        #expect(try await restored.threads(repo: repo, commit: oid("a")).map(\.path) == ["a"])
        let listed = ReviewStore.backups(for: url)
        #expect(listed.contains { $0.kind == .replaced && $0.comments == 2 })
        try await restored.close()

        // Restoring the replaced copy brings the later comment back.
        clock.advance(days: 0.1)
        let (undone, _) = try ReviewStore.restore(replacedFile, to: url, now: clock.now)
        #expect(try await undone.threads(repo: repo, commit: oid("a")).map(\.path) == ["a", "b"])
    }

    @Test func badBackupLeavesDatabaseAlone() async throws {
        let dir = Self.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("reviews.sqlite")
        let store = try ReviewStore(url: url)
        _ = try await store.repository(identity: "r", displayName: "r", path: nil)
        try await store.close()
        let junk = dir.appendingPathComponent("junk.sqlite")
        try Data("not a database".utf8).write(to: junk)
        #expect(throws: RestoreError.self) { _ = try ReviewStore.restore(junk, to: url) }
        let reopened = try ReviewStore(url: url)
        #expect(try await reopened.repositories().map(\.identity) == ["r"])
        #expect(!ReviewStore.backups(for: url).contains { $0.kind == .replaced })
    }
}
