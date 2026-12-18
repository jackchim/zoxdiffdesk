import DiffCore
import DiffUI
import Diagnostics
import Foundation
import GitKit
import Highlight

// MARK: - Memory control (M3-10, design plan §8 "内存控制")

/// Parsed commit diffs kept across commit switches, by estimated bytes.
///
/// A commit's diff never changes, so going back to a commit shows it again without asking git.
/// The budget is the design plan's 256 MB; the least recently viewed commits go first. On
/// memory pressure every cache is dropped and diffs are read from git again when needed.
/// Each window's model has its own cache, so tests that build several models never share one.
final class ParsedDiffCache: @unchecked Sendable {
    /// Which diff: the repository, both sides and the options it was read with.
    struct Key: Hashable, Sendable {
        var repository: String
        var path: String
        var parent: ObjectID?
        var commit: ObjectID
        var options: DiffOptions
    }

    /// The design plan's default budget for parsed diffs.
    static let defaultLimit = 256 << 20

    private let lock = NSLock()
    private var cache: ByteBudgetCache<Key, [FileDiff]>

    init(limit: Int = ParsedDiffCache.defaultLimit) {
        cache = ByteBudgetCache(limit: limit)
        Self.live.add(self)
    }

    /// Every cache that is alive, so memory pressure reaches all of them.
    static let live = LiveCaches()

    final class LiveCaches: @unchecked Sendable {
        private struct Weak { weak var cache: ParsedDiffCache? }
        private let lock = NSLock()
        private var items: [Weak] = []

        func add(_ c: ParsedDiffCache) {
            lock.lock(); defer { lock.unlock() }
            items.removeAll { $0.cache == nil }
            items.append(Weak(cache: c))
        }

        var all: [ParsedDiffCache] {
            lock.lock(); defer { lock.unlock() }
            return items.compactMap(\.cache)
        }
    }

    func files(for key: Key) -> [FileDiff]? {
        lock.lock(); defer { lock.unlock() }
        return cache.value(for: key)
    }

    func store(_ files: [FileDiff], for key: Key) {
        let cost = files.reduce(0) { $0 + $1.estimatedBytes }
        lock.lock(); defer { lock.unlock() }
        cache.insert(files, for: key, cost: cost)
    }

    /// Drops every diff and returns the estimated bytes released.
    @discardableResult
    func removeAll() -> Int {
        lock.lock(); defer { lock.unlock() }
        return cache.removeAll()
    }

    /// How many diffs are kept and their estimated bytes.
    var usage: (count: Int, bytes: Int) {
        lock.lock(); defer { lock.unlock() }
        return (cache.count, cache.totalCost)
    }
}

/// Connects the app's caches to memory-pressure events.
///
/// Both a warning and a critical event drop highlight results, laid-out text and parsed diffs.
/// What is on screen stays: a review keeps its own files, and lines are laid out again as they
/// are drawn. Nothing here is needed for correctness, only for speed.
public enum AppCaches {
    private static let registration = Registration()

    /// Starts listening on `monitor` (the system's events in the app; a test monitor in tests).
    /// Calling it again with the same monitor does nothing.
    public static func install(on monitor: MemoryPressureMonitor = .shared) {
        registration.install(on: monitor)
    }

    /// Drops every cache now and waits until the highlight cache is empty too.
    public static func purgeAll() async {
        let diffs = ParsedDiffCache.live.all.reduce(0) { $0 + $1.removeAll() }
        let highlights = await CommitReview.highlighter.purgeCache()
        AppLog.notice(.ui, "caches purged: diffs \(diffs / 1024) KB, highlights \(highlights / 1024) KB")
        await MainActor.run {
            NotificationCenter.default.post(name: DiffTableView.purgeCachesNotification, object: nil)
        }
    }

    private final class Registration: @unchecked Sendable {
        private let lock = NSLock()
        private var tokens: [ObjectIdentifier: MemoryPressureMonitor.Token] = [:]

        func install(on monitor: MemoryPressureMonitor) {
            lock.lock(); defer { lock.unlock() }
            let id = ObjectIdentifier(monitor)
            guard tokens[id] == nil else { return }
            tokens[id] = monitor.register("app caches") { _ in
                Task { await AppCaches.purgeAll() }
            }
            monitor.start()
        }
    }
}
