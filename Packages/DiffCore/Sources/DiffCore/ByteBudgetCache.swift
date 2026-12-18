// MARK: - Memory control (M3-10, design plan §8 "内存控制")

/// A least-recently-used cache bounded by an estimated byte cost instead of an entry count.
///
/// Parsed diffs and highlight results vary from a few hundred bytes to tens of megabytes, so a
/// count limit either wastes memory or evicts too eagerly. Each entry carries the cost its
/// owner estimates; when the total goes over `limit`, the least recently used entries go first.
/// An entry larger than the whole budget is not kept at all.
public struct ByteBudgetCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private struct Entry: Sendable {
        var value: Value
        var cost: Int
        var tick: UInt64
    }

    /// The most bytes the cache keeps.
    public var limit: Int {
        didSet { evict() }
    }
    /// The most entries the cache keeps, whatever their cost.
    public var maxCount: Int {
        didSet { evict() }
    }
    private var entries: [Key: Entry] = [:]
    private var clock: UInt64 = 0
    /// The estimated bytes held now.
    public private(set) var totalCost = 0

    /// An empty cache that keeps at most `limit` estimated bytes and `maxCount` entries.
    public init(limit: Int, maxCount: Int = .max) {
        self.limit = max(0, limit)
        self.maxCount = max(0, maxCount)
    }

    /// How many entries the cache holds.
    public var count: Int { entries.count }

    /// The value for `key`, marking it as recently used.
    public mutating func value(for key: Key) -> Value? {
        guard var e = entries[key] else { return nil }
        clock &+= 1
        e.tick = clock
        entries[key] = e
        return e.value
    }

    /// Whether `key` is cached, without marking it as used.
    public func contains(_ key: Key) -> Bool { entries[key] != nil }

    /// Stores `value` with its estimated `cost` in bytes, then evicts down to the budget.
    public mutating func insert(_ value: Value, for key: Key, cost: Int) {
        let cost = max(0, cost)
        if let old = entries.removeValue(forKey: key) { totalCost -= old.cost }
        guard cost <= limit, maxCount > 0 else { return }
        clock &+= 1
        entries[key] = Entry(value: value, cost: cost, tick: clock)
        totalCost += cost
        evict()
    }

    /// Drops one entry.
    public mutating func removeValue(for key: Key) {
        if let old = entries.removeValue(forKey: key) { totalCost -= old.cost }
    }

    /// Drops everything and returns the estimated bytes released.
    @discardableResult
    public mutating func removeAll() -> Int {
        let freed = totalCost
        entries.removeAll()
        totalCost = 0
        return freed
    }

    private mutating func evict() {
        guard totalCost > limit || entries.count > maxCount else { return }
        // Oldest first. Eviction is rare next to lookups, so one sort here is cheaper than
        // keeping a linked list in order on every hit.
        for (key, e) in entries.sorted(by: { $0.value.tick < $1.value.tick }) {
            guard totalCost > limit || entries.count > maxCount else { break }
            entries.removeValue(forKey: key)
            totalCost -= e.cost
        }
    }
}

extension FileDiff {
    /// A rough count of the bytes this parsed file keeps alive: the patch bytes, every line
    /// record and the header ranges. Used as the cost in `ByteBudgetCache`.
    public var estimatedBytes: Int {
        let lines = hunks.reduce(0) { $0 + $1.lines.count }
        return storage.count
            + lines * MemoryLayout<DiffLine>.stride
            + hunks.count * MemoryLayout<Hunk>.stride
            + headerRanges.count * MemoryLayout<Range<Int>>.stride
            + MemoryLayout<FileDiff>.stride
    }
}
