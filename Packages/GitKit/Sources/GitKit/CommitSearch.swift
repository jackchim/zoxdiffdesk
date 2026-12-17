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
    ///
    /// The first word is found by scanning the whole buffer once; every other word is only
    /// looked for inside the commits that are still candidates, so each extra word costs less.
    public func matches(_ query: Query) -> [Int] {
        guard !query.isEmpty else { return Array(0..<count) }
        guard count > 0 else { return [] }
        let words = query.words.map { Array($0.utf8) }
        return text.withUnsafeBufferPointer { t -> [Int] in
            starts.withUnsafeBufferPointer { s -> [Int] in
                guard let base = t.baseAddress, let startBase = s.baseAddress else { return [] }
                let total = t.count, n = s.count
                var candidates = Self.commits(containing: words[0], base: base, total: total, starts: startBase, count: n)
                for word in words.dropFirst() where !candidates.isEmpty {
                    candidates = word.withUnsafeBufferPointer { w -> [Int] in
                        guard let wordBase = w.baseAddress else { return candidates }
                        return candidates.filter { c in
                            let from = startBase[c], to = c + 1 < n ? startBase[c + 1] : total
                            return Self.find(wordBase, w.count, in: base, from: from, to: to) != nil
                        }
                    }
                }
                return candidates
            }
        }
    }

    /// Every commit whose text contains `word`, in order, from one pass over the buffer.
    private static func commits(containing word: [UInt8], base: UnsafePointer<UInt8>, total: Int,
                                starts: UnsafePointer<Int>, count n: Int) -> [Int] {
        word.withUnsafeBufferPointer { w -> [Int] in
            guard let wordBase = w.baseAddress else { return [] }
            var out: [Int] = []
            var commit = 0, at = 0
            while let p = find(wordBase, w.count, in: base, from: at, to: total) {
                while commit + 1 < n && starts[commit + 1] <= p { commit += 1 }
                out.append(commit)
                guard commit + 1 < n else { break }
                commit += 1
                at = starts[commit]
            }
            return out
        }
    }

    /// The offset of the first copy of `word` that lies entirely in `from..<to`, or nil.
    private static func find(_ word: UnsafePointer<UInt8>, _ length: Int, in base: UnsafePointer<UInt8>,
                             from: Int, to: Int) -> Int? {
        guard length > 0 else { return nil }
        let first = Int32(word[0])
        var at = from
        while at + length <= to {
            guard let hit = memchr(base + at, first, to - at - length + 1) else { return nil }
            let p = UnsafeRawPointer(hit).assumingMemoryBound(to: UInt8.self) - base
            if length == 1 || memcmp(base + p + 1, word + 1, length - 1) == 0 { return p }
            at = p + 1
        }
        return nil
    }
}
