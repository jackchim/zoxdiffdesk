import DiffCore
import Foundation
import Highlight
import Testing

/// Expected spans were cross-checked with py-tree-sitter running the same queries and the
/// same precedence rule (innermost capture wins, later pattern wins on a tie).
struct HighlighterTests {
    private func tokens(_ source: String, _ grammar: String, line: Int) async throws -> [String] {
        let bytes = Array(source.utf8)
        let result = try #require(try await Highlighter().highlight(bytes, grammar: grammar))
        let start = result.lineStarts[line - 1]
        return result.spans(line: line).map { span in
            let text = String(decoding: bytes[(start + span.range.lowerBound)..<(start + span.range.upperBound)], as: UTF8.self)
            return "\(span.token):\(text)"
        }
    }

    @Test func everyBundledQueryCompiles() async throws {
        let counts = try await Highlighter().validateAll()
        #expect(Set(counts.keys) == ["c", "swift", "python", "javascript", "typescript", "tsx", "json",
                                     "markdown", "markdown_inline",
                                     // M3-09
                                     "cpp", "rust", "go", "java", "kotlin", "bash", "yaml", "toml", "html",
                                     "css", "sql", "verilog", "make", "cmake", "devicetree"])
        #expect(counts.values.allSatisfy { $0 > 0 })
    }

    @Test func swift() async throws {
        let src = "let x = \"hi\" // note\nfunc f(a: Int) -> Bool { return true }\n"
        #expect(try await tokens(src, "swift", line: 1) == [
            "keyword:let", "variable:x", "operator:=", "string:\"hi\"", "comment:// note"])
        #expect(try await tokens(src, "swift", line: 2) == [
            "keyword:func", "function:f", "punctuation:(", "variable:a", "punctuation::", "type:Int",
            "punctuation:)", "operator:->", "type:Bool", "punctuation:{", "keyword:return", "constant:true",
            "punctuation:}"])
    }

    @Test func c() async throws {
        let src = "int main(void) {\n  return 0; /* c */\n}\n"
        #expect(try await tokens(src, "c", line: 1) == ["type:int", "function:main", "type:void"])
        #expect(try await tokens(src, "c", line: 2) == [
            "keyword:return", "number:0", "punctuation:;", "comment:/* c */"])
    }

    @Test func python() async throws {
        let src = "def f(x):\n    return \"a\\n\" + str(x)  # c\n"
        #expect(try await tokens(src, "python", line: 1) == ["keyword:def", "function:f", "variable:x"])
        #expect(try await tokens(src, "python", line: 2) == [
            "keyword:return", "string:\"a", "escape:\\n", "string:\"", "operator:+", "function:str",
            "variable:x", "comment:# c"])
    }

    @Test func javascriptPredicates() async throws {
        // `#match?` turns MAX_SIZE into a constant; `#eq?` turns require into a builtin.
        let src = "const MAX_SIZE = 10;\nconst x = require(\"y\");\n"
        #expect(try await tokens(src, "javascript", line: 1) == [
            "keyword:const", "constant:MAX_SIZE", "operator:=", "number:10", "punctuation:;"])
        #expect(try await tokens(src, "javascript", line: 2) == [
            "keyword:const", "variable:x", "operator:=", "function:require", "punctuation:(", "string:\"y\"",
            "punctuation:);"])
    }

    @Test func typescriptAndTSX() async throws {
        #expect(try await tokens("interface A { b: string }\n", "typescript", line: 1) == [
            "keyword:interface", "type:A", "punctuation:{", "property:b", "type:string", "punctuation:}"])
        #expect(try await tokens("const e = <div className=\"a\">hi</div>;\n", "tsx", line: 1) == [
            "keyword:const", "variable:e", "operator:=", "punctuation:<", "tag:div", "attribute:className",
            "operator:=", "string:\"a\"", "punctuation:>", "punctuation:</", "tag:div", "punctuation:>;"])
    }

    @Test func json() async throws {
        #expect(try await tokens("{\"a\": [1, true, null]}\n", "json", line: 1) == [
            "property:\"a\"", "number:1", "constant:true", "constant:null"])
    }

    @Test func markdownRunsTheInlineGrammar() async throws {
        let src = "# Title\n\nSome `code` and [link](http://x.y).\n"
        #expect(try await tokens(src, "markdown", line: 1) == ["punctuation:#", "keyword:Title"])
        #expect(try await tokens(src, "markdown", line: 3) == [
            "punctuation:`", "string:code", "punctuation:`", "punctuation:[", "tag:link", "punctuation:](",
            "tag:http://x.y", "punctuation:)"])
    }

    @Test func multiLineTokensColourEveryLine() async throws {
        // A hunk that starts inside a block comment is still coloured: the whole file is parsed.
        let src = "/* one\n two\n three */\nint x;\n"
        #expect(try await tokens(src, "c", line: 2) == ["comment: two"])
        #expect(try await tokens(src, "c", line: 4) == ["type:int", "variable:x", "punctuation:;"])
    }

    @Test func grammarForPath() {
        #expect(Highlighter.grammar(forPath: "a/b.swift") == "swift")
        #expect(Highlighter.grammar(forPath: "App.tsx") == "tsx")
        #expect(Highlighter.grammar(forPath: "x.ts") == "typescript")
        #expect(Highlighter.grammar(forPath: "README.md") == "markdown")
        #expect(Highlighter.grammar(forPath: "x.h") == "c")
        #expect(Highlighter.grammar(forPath: "x.cpp") == "cpp")
        #expect(Highlighter.grammar(forPath: "x.rs") == "rust")
        #expect(Highlighter.grammar(forPath: "x.m") == nil)
    }

    @Test func cacheByBlob() async throws {
        let h = Highlighter(cacheLimit: 2)
        let bytes = Array("let a = 1\n".utf8)
        let first = try await h.highlight(bytes, grammar: "swift", cacheKey: "blob1")
        // Same key returns the cached result even if the bytes differ (blobs never change).
        let second = try await h.highlight(Array("zzz\n".utf8), grammar: "swift", cacheKey: "blob1")
        #expect(first == second)
        #expect(await h.cacheHits == 1)
        _ = try await h.highlight(bytes, grammar: "swift", cacheKey: "blob2")
        _ = try await h.highlight(bytes, grammar: "swift", cacheKey: "blob3")
        _ = try await h.highlight(bytes, grammar: "swift", cacheKey: "blob1")
        #expect(await h.cacheHits == 1)  // blob1 was evicted
    }

    @Test func emptyAndUnknown() async throws {
        let empty = try #require(try await Highlighter().highlight([], grammar: "swift"))
        #expect(empty.lineCount == 1)
        await #expect(throws: HighlightError.unknownGrammar("cobol")) {
            try await Highlighter().highlight([1], grammar: "cobol")
        }
    }

    @Test func diffLineSpans() async throws {
        let old = try #require(try await Highlighter().highlight(Array("let a = 1\n".utf8), grammar: "swift"))
        let new = try #require(try await Highlighter().highlight(Array("var a = 2\n".utf8), grammar: "swift"))
        let del = DiffLine(kind: .deletion, oldNumber: 1, newNumber: nil, textRange: 0..<9)
        let add = DiffLine(kind: .addition, oldNumber: nil, newNumber: 1, textRange: 0..<5)
        #expect(HighlightedText.spans(for: del, old: old, new: new).last == HighlightSpan(8..<9, .number))
        // Clipped to the line's own length.
        #expect(HighlightedText.spans(for: add, old: old, new: new).allSatisfy { $0.range.upperBound <= 5 })
    }

    /// Beside the other suites on a macOS 26 runner it once took 22 s (1.6 s alone), so CI
    /// runs it alone, as it does the other timing tests.
    @Test(.disabled(if: ProcessInfo.processInfo.environment["ZDD_TIMINGS"] == "alone", "run by itself in a later CI step"))
    func largeFileIsQuickEnough() async throws {
        // The release benchmark (zdd-bench micro) holds the 80 ms target; debug builds only
        // need to stay well clear of a hang.
        let bytes = Array(HighlightSample.swift(lines: 5000).utf8)
        let clock = ContinuousClock()
        let start = clock.now
        let result = try #require(try await Highlighter().highlight(bytes, grammar: "swift"))
        let elapsed = clock.now - start
        #expect(result.lineCount >= 5000)
        #expect(elapsed < .seconds(5))
    }
}

/// M3-10: the highlight cache has a byte budget and is dropped on memory pressure.
struct HighlightCacheBudgetTests {
    @Test func purgeEmptiesTheCacheAndHighlightingStillWorks() async throws {
        let h = Highlighter()
        let bytes = Array("let a = 1\nlet b = 2\n".utf8)
        let first = try await h.highlight(bytes, grammar: "swift", cacheKey: "blob1")
        let used = await h.cacheUsage
        #expect(used.count == 1 && used.bytes > 0)
        #expect(await h.purgeCache() == used.bytes)
        #expect(await h.cacheUsage.count == 0)
        let again = try await h.highlight(bytes, grammar: "swift", cacheKey: "blob1")
        #expect(again == first)
        #expect(await h.cacheHits == 0)              // read again, not from the cache
    }

    @Test func byteBudgetEvictsOldResults() async throws {
        let bytes = Array((1...200).map { "let v\($0) = \($0)\n" }.joined().utf8)
        let one = try #require(try await Highlighter().highlight(bytes, grammar: "swift"))
        // Room for about one result: storing a second evicts the first.
        let h = Highlighter(byteLimit: one.estimatedBytes + one.estimatedBytes / 2)
        _ = try await h.highlight(bytes, grammar: "swift", cacheKey: "x")
        _ = try await h.highlight(bytes, grammar: "swift", cacheKey: "y")
        #expect(await h.cacheUsage.count == 1)
        _ = try await h.highlight(bytes, grammar: "swift", cacheKey: "y")
        #expect(await h.cacheHits == 1)
    }
}
