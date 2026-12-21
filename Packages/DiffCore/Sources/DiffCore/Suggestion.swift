import Foundation

/// Suggested changes in comments and the patch that applies one (1.1-04, US-18).
///
/// A comment suggests a change with a fenced block whose info string is `suggestion`, as on
/// GitHub. The block's lines replace the lines the thread is on. Only the first such block of a
/// comment counts, and a block that is never closed is not a suggestion yet.
public enum Suggestion {
    /// A suggestion found in a comment.
    public struct Block: Hashable, Sendable {
        /// The replacement lines, without line endings. Empty means "delete these lines".
        public var lines: [String]
        /// The comment's text with the block taken out, for showing the rest as Markdown.
        public var remainder: String

        /// Makes a block.
        public init(lines: [String], remainder: String) {
            self.lines = lines; self.remainder = remainder
        }
    }

    /// The first closed ```` ```suggestion ```` block of a comment, or nil.
    ///
    /// The opening fence is three or more backticks, indented by at most three spaces; the
    /// closing fence uses at least as many backticks and nothing else (CommonMark's rule).
    public static func find(in markdown: String) -> Block? {
        let text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var i = 0
        while i < lines.count {
            if let width = openingFence(lines[i]) {
                var j = i + 1
                while j < lines.count {
                    if isClosingFence(lines[j], width: width) {
                        let body = Array(lines[(i + 1)..<j])
                        let rest = (Array(lines[..<i]) + Array(lines[(j + 1)...])).joined(separator: "\n")
                        return Block(lines: body, remainder: rest.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    j += 1
                }
                return nil
            }
            i += 1
        }
        return nil
    }

    /// A fenced block holding `lines`, ready to edit, with a fence longer than any run of
    /// backticks inside it.
    public static func block(for lines: [String]) -> String {
        var longest = 0
        for line in lines {
            var run = 0
            for c in line {
                run = c == "`" ? run + 1 : 0
                longest = max(longest, run)
            }
        }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return ([fence + "suggestion"] + lines + [fence]).joined(separator: "\n")
    }

    /// Width of an opening suggestion fence, or nil.
    static func openingFence(_ line: String) -> Int? {
        let (indent, rest) = splitIndent(line)
        guard indent <= 3 else { return nil }
        let ticks = rest.prefix { $0 == "`" }.count
        guard ticks >= 3 else { return nil }
        let info = rest.dropFirst(ticks).trimmingCharacters(in: .whitespaces)
        return info == "suggestion" ? ticks : nil
    }

    static func isClosingFence(_ line: String, width: Int) -> Bool {
        let (indent, rest) = splitIndent(line)
        guard indent <= 3 else { return false }
        let ticks = rest.prefix { $0 == "`" }.count
        return ticks >= width && rest.dropFirst(ticks).allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func splitIndent(_ line: String) -> (Int, Substring) {
        let spaces = line.prefix { $0 == " " }.count
        return (spaces, line.dropFirst(spaces))
    }

    /// Lines of context kept on each side of the change, as `git diff` does.
    public static let context = 3

    /// A unified patch, in the form `git apply` reads, that replaces lines `range` (1-based,
    /// inclusive) of a file with `replacement`.
    ///
    /// - Parameters:
    ///   - path: the file's path relative to the top level; quoted as git quotes it.
    ///   - file: the whole file, as stored in the commit.
    ///   - range: the lines to replace; nil comes back when it is not inside the file.
    ///   - replacement: the new lines in the file's encoding, without line endings. They take
    ///     the line ending of the first replaced line (`\r\n` or `\n`). When the replaced lines
    ///     include the last line and the file ends without a newline, so does the result.
    /// - Returns: nil when the range is outside the file, or when the replacement is the same
    ///   as the lines it replaces (there would be nothing to apply).
    public static func patch(path: GitPath, file: [UInt8], range: ClosedRange<Int>, replacement: [[UInt8]]) -> [UInt8]? {
        let lines = ContextExpansion.lines(of: file)
        guard range.lowerBound >= 1, range.upperBound <= lines.count else { return nil }
        let endsWithNewline = file.last == 0x0A
        let last = lines.count
        let crlf = lines[range.lowerBound - 1].last == 0x0D
        let new = replacement.map { line -> [UInt8] in
            var l = line
            while l.last == 0x0D { l.removeLast() }
            return crlf ? l + [0x0D] : l
        }
        let old = lines[(range.lowerBound - 1)..<range.upperBound].map { Array($0) }
        guard old != new else { return nil }

        let before = max(1, range.lowerBound - context)
        let after = min(last, range.upperBound + context)
        let oldCount = after - before + 1
        let newCount = oldCount - old.count + new.count
        let newStart = newCount == 0 ? before - 1 : before

        let a = GitQuote.cQuote(Array("a/".utf8) + path.bytes)
        let b = GitQuote.cQuote(Array("b/".utf8) + path.bytes)
        var out: [UInt8] = Array("diff --git ".utf8) + a + [0x20] + b + [0x0A]
        out += Array("--- ".utf8) + a + [0x0A]
        out += Array("+++ ".utf8) + b + [0x0A]
        out += Array("@@ -\(span(before, oldCount)) +\(span(newStart, newCount)) @@\n".utf8)

        let noNewline = Array("\\ No newline at end of file\n".utf8)
        func emit(_ mark: UInt8, _ line: some Sequence<UInt8>, isLast: Bool) {
            out.append(mark); out += line; out.append(0x0A)
            if isLast && !endsWithNewline { out += noNewline }
        }
        for n in before..<range.lowerBound { emit(0x20, lines[n - 1], isLast: n == last) }
        for n in range { emit(0x2D, lines[n - 1], isLast: n == last) }
        for (k, line) in new.enumerated() {
            emit(0x2B, line, isLast: range.upperBound == last && k == new.count - 1)
        }
        if range.upperBound < after {
            for n in (range.upperBound + 1)...after { emit(0x20, lines[n - 1], isLast: n == last) }
        }
        return out
    }

    private static func span(_ start: Int, _ count: Int) -> String {
        count == 1 ? "\(start)" : "\(start),\(count)"
    }
}
