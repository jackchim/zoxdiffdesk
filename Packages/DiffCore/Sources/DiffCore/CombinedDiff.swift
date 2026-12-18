import Foundation

/// Parser for `git diff-tree --cc`: the combined diff of a merge commit against all of its
/// parents (design plan §6.1, 1.1-03).
///
/// Each file starts with `diff --cc <path>`. A hunk header has one `@` more than the number of
/// parents (`@@@ -1,5 -1,5 +1,6 @@@` for two) and gives a range for every parent and for the
/// result. Every line of a hunk starts with one mark per parent: `+` in a result line that the
/// parent lacks, `-` in a line the parent has but the result dropped, a space otherwise.
///
/// git's parent ranges in a `--cc` header are not exact: a line lost from a parent next to a
/// hunk can be counted without being shown. So a hunk ends at the first line that does not start
/// with marks (the next `@@@` or `diff --cc`; no header line of a file starts with marks once a
/// hunk began), and only the result's count, which is exact, is checked: a hunk whose result
/// lines fall short is truncated output.
///
/// Each file becomes a `FileDiff` with `combinedParents` set and a raw record made from its
/// header (status, the first parent's object and the result's). Lines carry result line numbers
/// only, since the parents' numbers cannot be trusted. Paths after `diff --cc` are unquoted.
public enum CombinedDiffParser {
    /// The most parents a combined diff is read for. An octopus merge with more is shown
    /// against its first parent only.
    public static let maxParents = 32

    /// Parses a whole `git diff-tree --cc --no-commit-id` output.
    public static func parse(_ bytes: some Sequence<UInt8>) throws -> [FileDiff] {
        var p = Parser()
        let all = Array(bytes)
        var start = all.startIndex
        while start < all.endIndex {
            let end = all[start...].firstIndex(of: 10) ?? all.endIndex
            try p.line(all[start..<end])
            start = end + 1
        }
        try p.close()
        return p.files
    }

    private struct Parser {
        var files: [FileDiff] = []
        /// The file being read; meaningful only while `path` is set.
        var current = FileDiff(raw: nil)
        var path: GitPath?
        var parents = 0
        /// Parents named on the `index` line, for a file without hunks (a binary file).
        var indexParents = 0
        /// Result lines left in the current hunk.
        var resultLeft = 0
        var inHunk = false
        var resultLine = 0
        var oldOID = "", newOID = "", oldMode = "", newMode = ""
        var status = FileStatus.modified

        mutating func line(_ line: ArraySlice<UInt8>) throws {
            if !inHunk, line.starts(with: CombinedDiffParser.diffCC) {
                try close()
                let quoted = Array(line.dropFirst(CombinedDiffParser.diffCC.count))
                guard let name = GitQuote.cUnquote(quoted), !name.isEmpty else { throw Self.bad(line) }
                path = GitPath(bytes: name)
                current = FileDiff(raw: nil)
                let r = Self.append(line, to: &current)
                current.gitHeaderRange = r
                parents = 0; indexParents = 0; oldOID = ""; newOID = ""; oldMode = ""; newMode = ""; status = .modified
                return
            }
            guard path != nil else {
                if line.isEmpty { return }
                throw Self.bad(line)
            }
            if line.first == UInt8(ascii: "\\") {
                markNoNewline()
                _ = Self.append(line, to: &current)
                return
            }
            if inHunk {
                if try hunkLine(line) { return }
                try endHunk()
                if line.starts(with: CombinedDiffParser.diffCC) { try self.line(line); return }
                // After a hunk comes the next hunk or the next file, nothing else.
                guard line.first == UInt8(ascii: "@") else { throw Self.bad(line) }
            }
            let r = Self.append(line, to: &current)
            if line.first == UInt8(ascii: "@") {
                try hunkHeader(line, at: r)
            } else {
                current.headerRanges.append(r)
                header(line)
            }
        }

        /// Reads the extended header: object names, modes, new and deleted files, binary.
        mutating func header(_ line: ArraySlice<UInt8>) {
            let s = String(decoding: line, as: UTF8.self)
            func firstAndResult(_ v: Substring) -> (String, String)? {
                let halves = v.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
                guard halves.count == 3, halves[1].isEmpty else { return nil }
                return (String(halves[0].split(separator: ",").first ?? ""), String(halves[2]))
            }
            if s.hasPrefix("index "), case let (a, b)? = firstAndResult(s.dropFirst(6)) {
                oldOID = a; newOID = b
                indexParents = s.dropFirst(6).prefix { $0 != "." }.split(separator: ",").count
            } else if s.hasPrefix("mode "), case let (a, b)? = firstAndResult(s.dropFirst(5)) {
                oldMode = a; newMode = b
            } else if s.hasPrefix("new file mode ") {
                status = .added; oldMode = "000000"; newMode = String(s.dropFirst(14))
            } else if s.hasPrefix("deleted file mode ") {
                status = .deleted; newMode = "000000"
                oldMode = String(s.dropFirst(18).split(separator: ",").first ?? "")
            } else if s.hasPrefix("Binary files ") {
                current.isBinary = true
            }
        }

        mutating func hunkHeader(_ line: ArraySlice<UInt8>, at r: Range<Int>) throws {
            let ats = line.prefix { $0 == UInt8(ascii: "@") }.count
            let n = ats - 1
            guard n >= 2, n <= CombinedDiffParser.maxParents, parents == 0 || parents == n else { throw Self.badHunk(line) }
            parents = n
            var i = line.startIndex + ats
            func expect(_ b: UInt8) throws {
                guard i < line.endIndex, line[i] == b else { throw Self.badHunk(line) }
                i += 1
            }
            func number() throws -> Int {
                var v = 0, digits = 0
                while i < line.endIndex, line[i] >= 0x30, line[i] <= 0x39, digits < 10 {
                    v = v * 10 + Int(line[i] - 0x30); i += 1; digits += 1
                }
                guard digits > 0 else { throw Self.badHunk(line) }
                return v
            }
            func range() throws -> (Int, Int) {
                let start = try number()
                guard i < line.endIndex, line[i] == UInt8(ascii: ",") else { return (start, 1) }
                i += 1
                return (start, try number())
            }
            var ranges: [(Int, Int)] = []
            for _ in 0..<n {
                try expect(0x20); try expect(UInt8(ascii: "-"))
                ranges.append(try range())
            }
            try expect(0x20); try expect(UInt8(ascii: "+"))
            let result = try range()
            try expect(0x20)
            for _ in 0..<ats { try expect(UInt8(ascii: "@")) }
            let base = r.lowerBound + (i - line.startIndex)
            current.hunks.append(Hunk(oldStart: ranges[0].0, oldCount: ranges[0].1, newStart: result.0,
                                       newCount: result.1, sectionRange: base..<r.upperBound))
            resultLeft = result.1
            resultLine = result.0
            inHunk = true
        }

        /// A hunk ended: every result line its header counts must have come.
        mutating func endHunk() throws {
            inHunk = false
            guard resultLeft == 0 else {
                throw DiffParseError.truncatedHunk(file: path?.description ?? "?")
            }
        }

        /// Reads one line of a hunk; returns false when the line has no marks, so the hunk ended.
        mutating func hunkLine(_ line: ArraySlice<UInt8>) throws -> Bool {
            let plus = UInt8(ascii: "+"), minus = UInt8(ascii: "-")
            var marks = Array(line.prefix(parents))
            var text = line.dropFirst(parents)
            guard marks.allSatisfy({ $0 == 0x20 || $0 == plus || $0 == minus }) else { return false }
            if marks.count < parents {
                // An empty context line whose blank marks were trimmed.
                guard marks.allSatisfy({ $0 == 0x20 }) else { return false }
                marks += Array(repeating: 0x20, count: parents - marks.count)
                text = []
            }
            let inResult = !marks.contains(minus)
            if !inResult, marks.contains(plus) { throw Self.bad(line) }
            if inResult {
                resultLeft -= 1
                guard resultLeft >= 0 else { throw Self.bad(line) }
            }
            let start = current.storage.count
            current.storage.append(contentsOf: marks)
            current.storage.append(contentsOf: text)
            current.storage.append(10)
            let textRange = (start + parents)..<(current.storage.count - 1)
            let kind: DiffLine.Kind = !inResult ? .deletion : marks.contains(plus) ? .addition : .context
            let new: Int? = inResult ? resultLine : nil
            if inResult { resultLine += 1 }
            let h = current.hunks.count - 1
            current.hunks[h].lines.append(DiffLine(kind: kind, oldNumber: nil, newNumber: new, textRange: textRange))
            return true
        }

        mutating func markNoNewline() {
            guard let hi = current.hunks.indices.last, let li = current.hunks[hi].lines.indices.last else { return }
            current.hunks[hi].lines[li].noNewlineAtEnd = true
        }

        mutating func close() throws {
            guard let path else { return }
            var f = current
            self.path = nil
            current = FileDiff(raw: nil)
            if inHunk {
                inHunk = false
                guard resultLeft == 0 else { throw DiffParseError.truncatedHunk(file: path.description) }
            }
            f.combinedParents = parents > 0 ? parents : min(max(indexParents, 2), CombinedDiffParser.maxParents)
            f.raw = RawEntry(oldMode: oldMode, newMode: newMode, oldOID: oldOID, newOID: newOID, status: status,
                             scoreDigits: "", oldPath: path, newPath: path)
            files.append(f)
        }

        static func append(_ line: ArraySlice<UInt8>, to f: inout FileDiff) -> Range<Int> {
            let start = f.storage.count
            f.storage.append(contentsOf: line)
            f.storage.append(10)
            return start..<(start + line.count)
        }

        static func bad(_ line: ArraySlice<UInt8>) -> DiffParseError {
            .unexpectedLine(String(decoding: line.prefix(200), as: UTF8.self))
        }
        static func badHunk(_ line: ArraySlice<UInt8>) -> DiffParseError {
            .badHunkHeader(String(decoding: line.prefix(200), as: UTF8.self))
        }
    }

    static let diffCC = Array("diff --cc ".utf8)
}

extension FileDiff {
    /// The marks before a line of a combined diff, one per parent (`+`, `-` or a space); empty
    /// for an ordinary diff.
    public func parentMarks(of line: DiffLine) -> ArraySlice<UInt8> {
        let n = combinedParents
        guard n > 0, line.textRange.lowerBound >= n, line.textRange.lowerBound <= storage.count else { return [] }
        return storage[(line.textRange.lowerBound - n)..<line.textRange.lowerBound]
    }
}

extension GitQuote {
    /// The inverse of `cQuote`: the bytes of a path git printed, quoted or not. Returns `nil`
    /// for a quoted path that is not well formed.
    public static func cUnquote(_ bytes: [UInt8]) -> [UInt8]? {
        guard bytes.first == 0x22 else { return bytes }
        guard bytes.count >= 2, bytes.last == 0x22 else { return nil }
        var out: [UInt8] = []
        var i = 1
        let end = bytes.count - 1
        while i < end {
            let b = bytes[i]
            if b != 0x5C { out.append(b); i += 1; continue }
            i += 1
            guard i < end else { return nil }
            let e = bytes[i]
            switch e {
            case UInt8(ascii: "a"): out.append(0x07)
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "v"): out.append(0x0B)
            case UInt8(ascii: "f"): out.append(0x0C)
            case UInt8(ascii: "r"): out.append(0x0D)
            case 0x22, 0x5C: out.append(e)
            case UInt8(ascii: "0")...UInt8(ascii: "3"):
                guard i + 2 < end else { return nil }
                var v = 0
                for k in 0..<3 {
                    let d = bytes[i + k]
                    guard d >= UInt8(ascii: "0"), d <= UInt8(ascii: "7") else { return nil }
                    v = v * 8 + Int(d - UInt8(ascii: "0"))
                }
                out.append(UInt8(v))
                i += 2
            default: return nil
            }
            i += 1
        }
        return out
    }
}
