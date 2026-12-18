/// One hit of "find in diff" (design plan M2-13, US-13).
public struct FindMatch: Hashable, Sendable {
    /// The line the hit is on.
    public var line: LineRef
    /// Byte range of the hit inside the line text, like `LineDecorations` ranges.
    public var range: Range<Int>

    public init(line: LineRef, range: Range<Int>) { self.line = line; self.range = range }
}

/// Finds text in parsed diff lines. Matching is on bytes: the caller encodes the query in each
/// file's encoding. ASCII letters match either case unless `caseSensitive`.
public enum DiffFind {
    /// Every hit in one file, in file order; hits on a line do not overlap.
    /// - Parameter index: the file's position in the diff, used for `LineRef.file`.
    public static func matches(in file: FileDiff, index: Int, query: [UInt8],
                               caseSensitive: Bool = false) -> [FindMatch] {
        guard !query.isEmpty else { return [] }
        let needle = caseSensitive ? query : query.map(lower)
        var out: [FindMatch] = []
        for (h, hunk) in file.hunks.enumerated() {
            for (l, line) in hunk.lines.enumerated() {
                let text = file.storage[line.textRange]
                guard text.count >= needle.count else { continue }
                let base = text.startIndex
                var at = base
                let last = text.endIndex - needle.count
                while at <= last {
                    if same(text, at, needle, caseSensitive) {
                        out.append(FindMatch(line: LineRef(file: index, hunk: h, line: l),
                                             range: (at - base)..<(at - base + needle.count)))
                        at += needle.count
                    } else {
                        at += 1
                    }
                }
            }
        }
        return out
    }

    @inline(__always)
    static func lower(_ b: UInt8) -> UInt8 { b >= 0x41 && b <= 0x5A ? b + 0x20 : b }

    @inline(__always)
    static func same(_ text: ArraySlice<UInt8>, _ at: Int, _ needle: [UInt8], _ caseSensitive: Bool) -> Bool {
        for i in 0..<needle.count {
            let b = text[at + i]
            if (caseSensitive ? b : lower(b)) != needle[i] { return false }
        }
        return true
    }
}
