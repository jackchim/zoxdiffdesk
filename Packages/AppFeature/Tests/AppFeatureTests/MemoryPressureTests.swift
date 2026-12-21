@testable import AppFeature
import Diagnostics
import DiffCore
@testable import DiffUI
import Foundation
import Testing
import TestSupport

/// M3-10: going back to a commit does not ask git again, and simulated memory pressure empties
/// the caches without breaking the review on screen. Serialized: a simulated purge empties every
/// live diff cache, so it must not run while the other test counts what its cache holds.
@MainActor
@Suite(.serialized)
struct MemoryPressureTests {
    static func threeCommits() throws -> TestRepo {
        let repo = try TestRepo()
        try repo.write("a.swift", "let a = 1\n"); try repo.commit("one")
        try repo.write("a.swift", "let a = 2\n"); try repo.commit("two")
        try repo.write("b.swift", "let b = 3\n"); try repo.commit("three")
        return repo
    }

    @Test func returningToACommitUsesTheParsedDiffCache() async throws {
        let repo = try Self.threeCommits()
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let first = try await launch.select("two")
        let firstRows = first.rows.count
        _ = try await launch.select("one")
        let diffs = launch.counter.count("diff")
        let again = try await launch.select("two")
        #expect(launch.counter.count("diff") == diffs)
        #expect(again.diffCalls == 0)
        #expect(again.rows.count == firstRows)
        #expect(launch.model.diffCache.usage.count >= 2)
    }

    @Test func simulatedPressureEmptiesCachesAndTheReviewStillWorks() async throws {
        let repo = try Self.threeCommits()
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        _ = try await launch.select("two")
        _ = try await CommitReview.highlighter.highlight(Array("let x = 1\n".utf8), grammar: "swift", cacheKey: "m3-10-test")
        #expect(launch.model.diffCache.usage.count > 0)

        let monitor = MemoryPressureMonitor()
        AppCaches.install(on: monitor)
        AppCaches.install(on: monitor)                      // a second install adds nothing
        #expect(monitor.handlerNames == ["app caches"])
        let purged = NotificationWaiter(DiffTableView.purgeCachesNotification)
        monitor.simulate(.critical)
        // The purge runs off the event's queue; give it a moment.
        for _ in 0..<100 where !purged.fired { try await Task.sleep(for: .milliseconds(20)) }
        #expect(purged.fired)
        #expect(launch.model.diffCache.usage.count == 0)

        // The review on screen keeps its files, and other commits load from git again.
        let shown = try #require(launch.model.review)
        #expect(!shown.rows.isEmpty)
        let diffs = launch.counter.count("diff")
        let one = try await launch.select("one")
        #expect(launch.counter.count("diff") == diffs + 1)
        #expect(one.diffCalls == 1 && !one.rows.isEmpty)
    }

    @Test func diffTableDropsLaidOutText() {
        let c = DiffTableView.Coordinator()
        c.purgeCaches(Notification(name: DiffTableView.purgeCachesNotification))
        #expect(c.cachedLineCount == 0)
    }
}

/// Notes whether a notification was posted.
@MainActor
final class NotificationWaiter {
    private(set) var fired = false
    nonisolated(unsafe) private var token: (any NSObjectProtocol)?

    init(_ name: Notification.Name) {
        token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fired = true }
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}
