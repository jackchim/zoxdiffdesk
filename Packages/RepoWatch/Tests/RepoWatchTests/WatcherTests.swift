import Foundation
import Testing
import RepoWatch
import TestSupport

/// The next batch from a stream, or `nil` after `timeout`. A timeout cancels the waiting
/// iterator, which ends an `AsyncStream`, so a timeout is only expected on a stream's last use.
func nextBatch(_ stream: AsyncStream<Set<RepoChange>>, timeout: Duration) async -> Set<RepoChange>? {
    await withTaskGroup(of: Set<RepoChange>?.self) { group in
        group.addTask {
            var it = stream.makeAsyncIterator()
            return await it.next()
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

@Suite(.serialized)
struct WatcherTests {
    @Test func coalescerMergesOneWindow() async {
        let c = ChangeCoalescer(window: .milliseconds(150))
        await c.add([.indexChanged])
        await c.add([.worktreeChanged])
        await c.add([])
        await c.add([.indexChanged])
        #expect(await nextBatch(c.batches, timeout: .seconds(2)) == [.indexChanged, .worktreeChanged])
        await c.add([.refsChanged])
        #expect(await nextBatch(c.batches, timeout: .seconds(2)) == [.refsChanged])
        await c.finish()
    }

    #if canImport(CoreServices)
    /// M2-02 acceptance: after switching branches, a batch with the ref change arrives within
    /// 500 ms on the benchmark Mac. CI fails at twice that (plan §8, owner's decision of
    /// 2026-12-17) and prints the time.
    @Test func switchingBranchesIsReportedQuickly() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n")
        _ = try repo.commit("init")
        let git = repo.url.appendingPathComponent(".git").path
        let watcher = RepoWatcher(layout: RepoLayout(topLevel: repo.url.path, gitDir: git, commonDir: git),
                                  watchWorkingTree: false)
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(500))

        let clock = ContinuousClock()
        _ = try repo.run(["switch", "-q", "-c", "other"])
        let done = clock.now
        let batch = await nextBatch(watcher.changes, timeout: .seconds(5))
        let elapsed = clock.now - done
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        print("M2-02 branch switch reported after \(Int(ms)) ms (target 500 ms on the benchmark Mac): \(batch.map { "\($0)" } ?? "nothing")")
        #expect(batch?.contains(.refsChanged) == true)
        #expect(batch?.contains(.headMoved) == true)
        #expect(ms < 1000)

        // Working-tree edits are not reported unless asked for (a late git-directory event
        // from the switch may still arrive, so only the kind is checked).
        try repo.write("a.txt", "changed\n")
        let later = await nextBatch(watcher.changes, timeout: .milliseconds(800))
        #expect(later?.contains(.worktreeChanged) != true)
    }

    @Test func workingTreeChangesWhenWatched() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n")
        _ = try repo.commit("init")
        let git = repo.url.appendingPathComponent(".git").path
        let watcher = RepoWatcher(layout: RepoLayout(topLevel: repo.url.path, gitDir: git, commonDir: git),
                                  watchWorkingTree: true)
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(500))
        try repo.write("b.txt", "new\n")
        #expect(await nextBatch(watcher.changes, timeout: .seconds(5)) == [.worktreeChanged])
        _ = try repo.run(["add", "b.txt"])
        let staged = await nextBatch(watcher.changes, timeout: .seconds(5))
        #expect(staged?.contains(.indexChanged) == true)
    }
    #endif
}
