import Testing
@testable import DiffCore

/// 1.1-04 (US-18): suggestion blocks in comments and the patch that applies one.
struct SuggestionTests {
    @Test func findsTheFirstClosedBlock() throws {
        let md = "Try this:\n```suggestion\nlet x = 1\n\nlet y = 2\n```\nThanks\n```suggestion\nignored\n```"
        let b = try #require(Suggestion.find(in: md))
        #expect(b.lines == ["let x = 1", "", "let y = 2"])
        #expect(b.remainder == "Try this:\nThanks\n```suggestion\nignored\n```")
    }

    @Test func fencesFollowCommonMark() throws {
        // A longer fence lets the block hold a shorter one.
        let long = try #require(Suggestion.find(in: "````suggestion\n```\ncode\n```\n````"))
        #expect(long.lines == ["```", "code", "```"])
        // Up to three spaces of indent, CRLF comments, an empty block (delete the lines).
        #expect(try #require(Suggestion.find(in: "   ```suggestion\r\nx\r\n   ```")).lines == ["x"])
        #expect(try #require(Suggestion.find(in: "```suggestion\n```")).lines.isEmpty)
        // Not suggestions: no closing fence, another info string, too much indent, a short fence.
        for md in ["```suggestion\nx", "```swift\nx\n```", "    ```suggestion\nx\n```", "``suggestion\nx\n``",
                   "```suggestion\nx\n``", "```suggestion\nx\n``` y"] {
            #expect(Suggestion.find(in: md) == nil, "\(md)")
        }
        #expect(Suggestion.find(in: "no block here") == nil)
    }

    @Test func blockUsesALongEnoughFence() throws {
        #expect(Suggestion.block(for: ["a", "b"]) == "```suggestion\na\nb\n```")
        let tricky = ["x = \"````\""]
        let text = Suggestion.block(for: tricky)
        #expect(text.hasPrefix("`````suggestion\n"))
        #expect(try #require(Suggestion.find(in: text)).lines == tricky)
    }

    private func patch(_ file: String, _ range: ClosedRange<Int>, _ lines: [String], path: String = "f.txt") -> String? {
        Suggestion.patch(path: GitPath(path), file: Array(file.utf8), range: range,
                         replacement: lines.map { Array($0.utf8) }).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func patchInTheMiddle() {
        let file = (1...10).map { "l\($0)\n" }.joined()
        #expect(patch(file, 5...6, ["new"]) == """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -2,8 +2,7 @@
         l2
         l3
         l4
        -l5
        -l6
        +new
         l7
         l8
         l9

        """)
    }

    @Test func patchAtTheEndWithoutANewline() {
        #expect(patch("a\nb\nc", 3...3, ["C"]) == """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -1,3 +1,3 @@
         a
         b
        -c
        \\ No newline at end of file
        +C
        \\ No newline at end of file

        """)
        // Context that reaches the last line carries the marker once.
        #expect(patch("a\nb\nc", 1...1, ["A"])?.hasSuffix(" c\n\\ No newline at end of file\n") == true)
    }

    @Test func deletionCrlfAndQuoting() throws {
        // Deleting every line leaves an empty file: the new range is 0,0.
        #expect(patch("only\n", 1...1, [])?.contains("@@ -1 +0,0 @@\n-only\n") == true)
        // The replacement takes the replaced line's CRLF ending.
        let crlf = try #require(patch("a\r\nb\r\n", 2...2, ["B"]))
        #expect(crlf.hasSuffix(" a\r\n-b\r\n+B\r\n"))
        // Paths are quoted the way git quotes them.
        #expect(patch("x\n", 1...1, ["y"], path: "tab\there")?.hasPrefix("diff --git \"a/tab\\there\" \"b/tab\\there\"\n") == true)
    }

    @Test func nothingToApply() {
        #expect(patch("a\nb\n", 1...1, ["a"]) == nil)       // same as now
        #expect(patch("a\nb\n", 2...3, ["x"]) == nil)       // past the end
        #expect(patch("", 1...1, ["x"]) == nil)             // empty file
    }
}
