import Foundation
import Testing
import DiffCore
import ReviewStore

/// M2-24: what the diagnostic report may say about the database.
struct SummaryTests {
    @Test func summaryCountsRowsWithoutReadingThem() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-summary-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try ReviewStore(url: dir.appendingPathComponent("reviews.sqlite"))
        let repo = try await store.repository(identity: "id", displayName: "Secret name", path: "/secret/path")
        let commit = try #require(ObjectID(hex: String(repeating: "a", count: 40)))
        try await store.setStatus(.approved, repo: repo, commit: commit)
        let s = try await store.summary()
        #expect(s.version.hasPrefix("v"))
        #expect(s.rows["repository"] == 1)
        #expect(s.rows.keys.allSatisfy { !$0.hasPrefix("grdb_") && !$0.hasPrefix("sqlite_") })
        #expect(s.lastIntegrityCheck == nil)
        let text = "\(s)"
        #expect(!text.contains("Secret") && !text.contains("/secret"))
        _ = try await store.dailyBackup()
        #expect(try await store.summary().lastIntegrityCheck?.hasPrefix("ok at ") == true)
    }
}
