import Foundation

/// The "recently opened" list (M1-09). Entries are keyed by repository identity, so opening a
/// moved repository updates its path instead of adding a second entry. Stored as a small JSON
/// file next to the review database.
public struct RecentRepositories: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Hashable {
        public var identity: String
        public var displayName: String
        public var path: String
        public var openedAt: Date
        public init(identity: String, displayName: String, path: String, openedAt: Date) {
            self.identity = identity; self.displayName = displayName; self.path = path; self.openedAt = openedAt
        }
    }

    public private(set) var items: [Item] = []
    public var limit: Int

    public init(limit: Int = 12) { self.limit = limit }

    /// Moves the repository to the front (most recent first).
    public mutating func opened(_ item: Item) {
        items.removeAll { $0.identity == item.identity }
        items.insert(item, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
    }

    public mutating func remove(identity: String) { items.removeAll { $0.identity == identity } }

    /// A missing or unreadable file gives an empty list.
    public static func load(from url: URL, limit: Int = 12) -> RecentRepositories {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: url),
              var list = try? decoder.decode(RecentRepositories.self, from: data) else {
            return RecentRepositories(limit: limit)
        }
        list.limit = limit
        return list
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .secondsSince1970
        try enc.encode(self).write(to: url, options: .atomic)
    }
}
