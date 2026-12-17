import DiffCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Searches loaded commits by message, author and object name (design plan M2-12, US-13).
///
/// Each commit's text is lowercased once, when it is added, into one byte buffer; a query
/// scans that buffer with `memchr` and `memcmp`, so filtering 100 000 commits stays well under
/// the 100 ms target even in a debug build.
public struct CommitSearch: Sendable {
    /// What the user typed, split into words. A commit matches when it contains every word.
    public struct Query: Hashable, Sendable {
        /// Lowercased words.
        public let words: [String]

        public init(_ text: String) {
            words = text.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        }

        /// True when there is nothing to search for.
        public var isEmpty: Bool { words.isEmpty }
    }

    /// Lowercased subject, body, author name and email and object name of every commit,
    /// each followed by a 0 byte.
    private var text: [UInt8] = []
    /// Where each commit's text starts in `text`.
    private var starts: [Int] = []

    /// The number of commits indexed.
    public var count: Int { starts.count }

    public init(_ commits: [Commit] = []) { append(commits) }

    /// Indexes more commits, in list order.
    public mutating func append(_ commits: [Commit]) {
        text.reserveCapacity(text.count + commits.count * 96)
        for c in commits {
            starts.append(text.count)
            let key = [c.subject, c.body, c.authorName, c.authorEmail, c.oid.hex].joined(separator: "\n").lowercased()
            text.append(contentsOf: key.utf8.map { $0 == 0 ? 0x20 : $0 })
            text.append(0)
        }
    }

    /// Forgets every commit.
    public mutating func removeAll() { text.removeAll(); starts.removeAll() }

    /// Positions, in list order, of the commits that contain every word of the query.
    public func matches(_ query: Query) -> [Int] {
        guard !query.isEmpty else { return Array(0..<count) }
        var hits = [Bool](repeating: true, count: count)
        for word in query.words {
            let found = commits(containing: Array(word.utf8))
            for i in hits.indices where hits[i] && !found[i] { hits[i] = false }
        }
        return hits.indices.filter { hits[$0] }
    }

    /// For each commit, whether its text contains `word`.
    private func commits(containing word: [UInt8]) -> [Bool] {
        var found = [Bool](repeating: false, count: count)
        guard let first = word.first, !text.isEmpty else { return found }
        text.withUnsafeBufferPointer { buffer in
            word.withUnsafeBufferPointer { w in
                guard let base = buffer.baseAddress, let wordBase = w.baseAddress else { return }
                let end = buffer.count
                var at = 0
                while at + word.count <= end {
                    guard let hit = memchr(base + at, Int32(first), end - at) else { return }
                    let p = UnsafeRawPointer(hit).assumingMemoryBound(to: UInt8.self) - base
                    if p + word.count > end { return }
                    if memcmp(base + p, wordBase, word.count) == 0 {
                        let commit = index(containing: p)
                        found[commit] = true
                        at = commit + 1 < starts.count ? starts[commit + 1] : end
                    } else {
                        at = p + 1
                    }
                }
            }
        }
        return found
    }

    /// The commit whose text holds byte `offset`.
    private func index(containing offset: Int) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }
}
