import DiffCore
import Foundation
import GRDB
import Testing
@testable import ReviewStore

private func oid(_ c: Character) -> ObjectID { ObjectID(hex: String(repeating: c, count: 40))! }

private func thread(_ body: String) -> NewThread {
    NewThread(commit: oid("a"), path: "a.txt", side: .new, lines: 1...1, anchorHash: "h", body: body, author: "Me")
}

/// M2-23 rows "数据库忙或磁盘已满" and "数据库损坏", and M2-25's read-only opening.
@Suite(.serialized)
struct HealthTests {
    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-health-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("review.sqlite")
    }

    @Test func fullDiskFailsTheWriteAndRecovers() async throws {
        let url = try temp()
        let store = try ReviewStore(url: url)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        try await store.limitPages(0)
        let big = String(repeating: "comment text ", count: 20_000)
        do {
            _ = try await store.addThread(thread(big), repo: repo)
            Issue.record("expected SQLITE_FULL")
        } catch {
            #expect(StoreFailure(error) == .full, "\(error)")
        }
        #expect(try await store.threads(repo: repo, commit: oid("a")).isEmpty)
        try await store.limitPages(nil)
        _ = try await store.addThread(thread(big), repo: repo)
        #expect(try await store.threads(repo: repo, commit: oid("a")).count == 1)
    }

    @Test func busyWriterWaitsInsteadOfFailing() async throws {
        let url = try temp()
        let store = try ReviewStore(url: url)
        let repo = try await store.repository(identity: "r", displayName: "r", path: nil)
        let other = try DatabaseQueue(path: url.path)
        let holding = Task.detached {
            try other.inTransaction(.immediate) { _ in
                Thread.sleep(forTimeInterval: 1.0)
                return .commit
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        // Without a busy timeout this fails at once with SQLITE_BUSY.
        try await store.setStatus(.approved, repo: repo, commit: oid("a"))
        try await holding.value
        #expect(try await store.status(repo: repo, commit: oid("a")) == .approved)
    }

    @Test func inspectSeesNewDamagedAndNewer() async throws {
        let missing = try temp()
        #expect(ReviewStore.inspect(missing) == .ok)

        let good = try temp()
        _ = try ReviewStore(url: good)
        #expect(ReviewStore.inspect(good) == .ok)

        let garbage = try temp()
        try Data(repeating: 0x5A, count: 8192).write(to: garbage)
        guard case .damaged = ReviewStore.inspect(garbage) else { Issue.record("expected damaged"); return }

        let newer = try temp()
        do {
            let s = try ReviewStore(url: newer)
            _ = try await s.repository(identity: "r", displayName: "r", path: nil)
        }
        let q = try DatabaseQueue(path: newer.path)
        try await q.write { try $0.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99-from-the-future')") }
        try q.close()
        #expect(ReviewStore.inspect(newer) == .newer(unknown: ["v99-from-the-future"]))
    }

    @Test func readOnlyStoreReadsAndRefusesWrites() async throws {
        let url = try temp()
        do {
            let s = try ReviewStore(url: url)
            let repo = try await s.repository(identity: "r", displayName: "r", path: nil)
            _ = try await s.addThread(thread("kept"), repo: repo)
        }
        let ro = try ReviewStore(readOnly: url)
        #expect(await ro.isReadOnly)
        let repos = try await ro.repositories()
        #expect(repos.count == 1)
        let repo = try #require(repos.first?.id)
        #expect(try await ro.threads(repo: repo, commit: oid("a")).count == 1)
        do {
            _ = try await ro.addThread(thread("lost?"), repo: repo)
            Issue.record("expected a read-only failure")
        } catch {
            #expect(StoreFailure(error) == .readOnly, "\(error)")
        }
    }
}
