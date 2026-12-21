import DiffCore
import Foundation
import TreeSitter
import TreeSitterGrammars

/// Errors from building a grammar's highlight query. These mean a bundled query does not fit
/// its bundled grammar, which the tests catch; at run time the file is shown as plain text.
public enum HighlightError: Error, Equatable, Sendable {
    case unknownGrammar(String)
    case missingQuery(String)
    case badQuery(grammar: String, offset: Int, kind: Int)
    case languageRejected(String)
}

/// Syntax colouring of one whole file (design plan D4 and §6.3, M1-07).
///
/// The old and new versions of a file are parsed whole, never hunk by hunk, so a hunk that
/// starts inside a comment or a string is still coloured correctly. Spans are kept per line,
/// in UTF-8 byte offsets relative to the line start, like every `HighlightSpan`.
public struct HighlightedText: Hashable, Sendable {
    /// Byte offset where each line starts; line `n` (1-based) starts at `lineStarts[n - 1]`.
    public let lineStarts: [Int]
    /// Spans for each line, relative to the line start. Plain text has no span.
    public let lines: [[HighlightSpan]]

    public var lineCount: Int { lines.count }

    /// A rough count of the bytes this result keeps alive, for the highlight cache's budget.
    public var estimatedBytes: Int {
        lineStarts.count * MemoryLayout<Int>.stride
            + lines.reduce(0) { $0 + MemoryLayout<[HighlightSpan]>.stride + $1.count * MemoryLayout<HighlightSpan>.stride }
    }

    /// Spans for 1-based line `number`; empty when out of range.
    public func spans(line number: Int) -> [HighlightSpan] {
        number >= 1 && number <= lines.count ? lines[number - 1] : []
    }

    /// Splits a per-byte map of `TokenKind` raw values into per-line spans.
    static func build(bytes: [UInt8], paint: [UInt8]) -> HighlightedText {
        var starts = [0]
        var lines: [[HighlightSpan]] = []
        var current: [HighlightSpan] = []
        var lineStart = 0
        var runStart = -1
        var runKind: UInt8 = TokenKind.plain.rawValue
        func closeRun(at end: Int) {
            if runStart >= 0, runKind != TokenKind.plain.rawValue, let k = TokenKind(rawValue: runKind) {
                current.append(HighlightSpan((runStart - lineStart)..<(end - lineStart), k))
            }
            runStart = -1
        }
        for i in 0..<bytes.count {
            if bytes[i] == 10 {
                closeRun(at: i)
                lines.append(current); current = []
                lineStart = i + 1
                starts.append(lineStart)
                continue
            }
            let k = paint[i]
            if runStart >= 0, k == runKind { continue }
            closeRun(at: i)
            runStart = i; runKind = k
        }
        closeRun(at: bytes.count)
        lines.append(current)
        return HighlightedText(lineStarts: starts, lines: lines)
    }
}

/// Parses files with the bundled tree-sitter grammars and runs their highlight queries.
/// Parsers and compiled queries are created once per grammar and reused; results are cached
/// by the caller's key (blob object name + grammar), since blobs never change.
public actor Highlighter {
    /// Files larger than this are shown plain (design plan §8: highlighting must not delay the
    /// first paint, and very large files are rarely read line by line).
    public static let maxBytes = 4 << 20

    private let parsers = ParserStore()
    private var queries: [String: CompiledQuery] = [:]
    private var cache: ByteBudgetCache<String, HighlightedText>
    public private(set) var cacheHits = 0
    /// Time spent in each phase of the last uncached call (for the benchmark).
    public private(set) var lastPhases = HighlightPhases()

    /// The default byte budget for cached highlight results (M3-10).
    public static let defaultByteLimit = 64 << 20

    /// A highlighter that keeps at most `cacheLimit` results and `byteLimit` estimated bytes.
    public init(cacheLimit: Int = 256, byteLimit: Int = Highlighter.defaultByteLimit) {
        cache = ByteBudgetCache(limit: byteLimit, maxCount: cacheLimit)
    }

    /// Drops every cached result, for memory pressure (design plan §8). Returns the estimated
    /// bytes released. Parsers and compiled queries are kept: they are small and slow to build.
    @discardableResult
    public func purgeCache() -> Int { cache.removeAll() }

    /// How many results are cached and their estimated bytes.
    public var cacheUsage: (count: Int, bytes: Int) { (cache.count, cache.totalCost) }

    /// The grammar for a repository-relative path, or nil for plain text.
    public static func grammar(forPath path: String, registry: LanguageRegistry = .standard) -> String? {
        if path.lowercased().hasSuffix(".tsx") { return "tsx" }
        guard let id = registry.language(forPath: path)?.id else { return nil }
        return Grammar.byID[id] != nil ? id : nil
    }

    /// Highlights a whole file. Returns nil for files over `maxBytes`.
    public func highlight(_ bytes: [UInt8], grammar id: String, cacheKey: String? = nil) throws -> HighlightedText? {
        let key = cacheKey.map { "\(id):\($0)" }
        if let key, let hit = cache.value(for: key) {
            cacheHits += 1
            return hit
        }
        guard bytes.count <= Self.maxBytes else { return nil }
        guard let grammar = Grammar.byID[id] else { throw HighlightError.unknownGrammar(id) }

        let clock = ContinuousClock()
        let t0 = clock.now
        var paint = [UInt8](repeating: TokenKind.plain.rawValue, count: bytes.count)
        var captures: [Capture] = []
        guard let tree = try parse(bytes, grammar: grammar, ranges: nil) else { return nil }
        defer { ts_tree_delete(tree) }
        let t1 = clock.now
        let query = try compiled(grammar)
        query.collect(tree: tree, bytes: bytes, patternBase: 0, into: &captures)

        if let inlineID = grammar.inlineGrammar, let inline = Grammar.byID[inlineID] {
            // Markdown: inline content is a second grammar run over the block grammar's
            // `inline` nodes (the injection the markdown grammar documents).
            // Each inline node is parsed on its own, as the grammar's injection query asks.
            let inlineQuery = try compiled(inline)
            for range in Self.nodeRanges(named: "inline", in: tree) {
                guard let inner = try parse(bytes, grammar: inline, ranges: [range]) else { continue }
                inlineQuery.collect(tree: inner, bytes: bytes, patternBase: query.patternCount, into: &captures)
                ts_tree_delete(inner)
            }
        }

        let t2 = clock.now
        // Innermost capture wins; for the same range, the later pattern wins. The bundled
        // queries rely on this: each starts with a catch-all such as `(identifier) @variable`
        // and refines it further down.
        captures.sort { a, b in
            let la = a.end - a.start, lb = b.end - b.start
            return la != lb ? la > lb : a.pattern < b.pattern
        }
        for c in captures {
            for i in c.start..<c.end { paint[i] = c.kind }
        }
        let result = HighlightedText.build(bytes: bytes, paint: paint)
        lastPhases = HighlightPhases(parse: t1 - t0, query: t2 - t1, paint: clock.now - t2, captures: captures.count)
        if let key { store(key, result) }
        return result
    }

    /// Checks that every bundled grammar loads and its query compiles.
    public func validateAll() throws -> [String: Int] {
        var out: [String: Int] = [:]
        for g in Grammar.all {
            _ = try parser(for: g)
            out[g.id] = try compiled(g).patternCount
        }
        return out
    }

    // MARK: - Internals

    private func store(_ key: String, _ value: HighlightedText) {
        cache.insert(value, for: key, cost: value.estimatedBytes)
    }

    private func parser(for g: Grammar) throws -> OpaquePointer {
        if let p = parsers.map[g.id] { return p }
        guard let p = ts_parser_new() else { throw HighlightError.languageRejected(g.id) }
        guard ts_parser_set_language(p, g.language()) else {
            ts_parser_delete(p)
            throw HighlightError.languageRejected(g.id)
        }
        parsers.map[g.id] = p
        return p
    }

    private func compiled(_ g: Grammar) throws -> CompiledQuery {
        if let q = queries[g.id] { return q }
        let q = try CompiledQuery(grammar: g)
        queries[g.id] = q
        return q
    }

    private func parse(_ bytes: [UInt8], grammar g: Grammar, ranges: [TSRange]?) throws -> OpaquePointer? {
        let p = try parser(for: g)
        if let ranges {
            _ = ranges.withUnsafeBufferPointer { ts_parser_set_included_ranges(p, $0.baseAddress, UInt32($0.count)) }
        } else {
            _ = ts_parser_set_included_ranges(p, nil, 0)
        }
        defer { if ranges != nil { _ = ts_parser_set_included_ranges(p, nil, 0) } }
        if bytes.isEmpty { return ts_parser_parse_string_encoding(p, nil, "", 0, TSInputEncodingUTF8) }
        return bytes.withUnsafeBytes { raw in
            ts_parser_parse_string_encoding(p, nil, raw.baseAddress!.assumingMemoryBound(to: CChar.self),
                                            UInt32(raw.count), TSInputEncodingUTF8)
        }
    }

    /// Ranges of every node of one type, in document order (nested ones are not visited).
    static func nodeRanges(named type: String, in tree: OpaquePointer) -> [TSRange] {
        var out: [TSRange] = []
        var c = ts_tree_cursor_new(ts_tree_root_node(tree))
        defer { ts_tree_cursor_delete(&c) }
        walk: while true {
            let node = ts_tree_cursor_current_node(&c)
            let hit = String(cString: ts_node_type(node)) == type
            if hit {
                out.append(TSRange(start_point: ts_node_start_point(node), end_point: ts_node_end_point(node),
                                   start_byte: ts_node_start_byte(node), end_byte: ts_node_end_byte(node)))
            }
            if !hit && ts_tree_cursor_goto_first_child(&c) { continue }
            while !ts_tree_cursor_goto_next_sibling(&c) {
                if !ts_tree_cursor_goto_parent(&c) { break walk }
            }
        }
        return out
    }
}

/// Where the time of one `Highlighter.highlight` call went.
public struct HighlightPhases: Hashable, Sendable {
    public var parse: Duration = .zero
    public var query: Duration = .zero
    public var paint: Duration = .zero
    public var captures = 0
}

/// Owns the parsers so they are freed with the highlighter.
final class ParserStore {
    var map: [String: OpaquePointer] = [:]
    deinit {
        for p in map.values { ts_parser_delete(p) }
    }
}

/// One capture to paint: a byte range, its token kind and the pattern that produced it.
struct Capture {
    var start: Int
    var end: Int
    var kind: UInt8
    var pattern: Int
}

/// A bundled grammar: its parser entry point and highlight query.
struct Grammar: Sendable {
    let id: String
    let language: @Sendable () -> OpaquePointer
    /// For markdown: the grammar that highlights `inline` nodes.
    var inlineGrammar: String? = nil

    static let all: [Grammar] = [
        Grammar(id: "c", language: { tree_sitter_c() }),
        Grammar(id: "swift", language: { tree_sitter_swift() }),
        Grammar(id: "python", language: { tree_sitter_python() }),
        Grammar(id: "javascript", language: { tree_sitter_javascript() }),
        Grammar(id: "typescript", language: { tree_sitter_typescript() }),
        Grammar(id: "tsx", language: { tree_sitter_tsx() }),
        Grammar(id: "json", language: { tree_sitter_json() }),
        Grammar(id: "markdown", language: { tree_sitter_markdown() }, inlineGrammar: "markdown_inline"),
        Grammar(id: "markdown_inline", language: { tree_sitter_markdown_inline() }),
        // Added for 1.0 (M3-09).
        Grammar(id: "cpp", language: { tree_sitter_cpp() }),
        Grammar(id: "rust", language: { tree_sitter_rust() }),
        Grammar(id: "go", language: { tree_sitter_go() }),
        Grammar(id: "java", language: { tree_sitter_java() }),
        Grammar(id: "kotlin", language: { tree_sitter_kotlin() }),
        Grammar(id: "bash", language: { tree_sitter_bash() }),
        Grammar(id: "yaml", language: { tree_sitter_yaml() }),
        Grammar(id: "toml", language: { tree_sitter_toml() }),
        Grammar(id: "html", language: { tree_sitter_html() }),
        Grammar(id: "css", language: { tree_sitter_css() }),
        Grammar(id: "sql", language: { tree_sitter_sql() }),
        Grammar(id: "verilog", language: { tree_sitter_verilog() }),
        Grammar(id: "make", language: { tree_sitter_make() }),
        Grammar(id: "cmake", language: { tree_sitter_cmake() }),
        Grammar(id: "devicetree", language: { tree_sitter_devicetree() }),
    ]
    static let byID: [String: Grammar] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    func querySource() throws -> String {
        guard let url = Bundle.module.url(forResource: id, withExtension: "scm", subdirectory: "Queries"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw HighlightError.missingQuery(id)
        }
        return text
    }
}

extension HighlightedText {
    /// Syntax spans for one diff line: deletions come from the old file, everything else from
    /// the new file. Spans are clipped to the line's text so a stale result never overruns it.
    public static func spans(for line: DiffLine, old: HighlightedText?, new: HighlightedText?) -> [HighlightSpan] {
        let source = line.kind == .deletion ? old : new
        guard let source, let number = line.kind == .deletion ? line.oldNumber : line.newNumber else { return [] }
        let length = line.textRange.count
        return source.spans(line: number).compactMap { span in
            let end = min(span.range.upperBound, length)
            return span.range.lowerBound < end ? HighlightSpan(span.range.lowerBound..<end, span.token) : nil
        }
    }
}

/// Generated source used by the tests and the release benchmark (M1-07: 5000 lines < 80 ms).
public enum HighlightSample {
    public static func swift(lines: Int) -> String {
        var out = "import Foundation\n\n"
        var n = 0
        while out.utf8.count < lines * 40 && n < lines {
            out += """
            /// Adds two numbers, sample \(n).
            func add\(n)(_ a: Int, _ b: Int) -> Int {
                let total = a + b * \(n) // keep it simple
                if total > 1_000 { print("big: \\(total)") }
                return total
            }

            """
            n += 1
        }
        var text = out.split(separator: "\n", omittingEmptySubsequences: false).prefix(lines).joined(separator: "\n")
        text += "\n"
        return text
    }
}
