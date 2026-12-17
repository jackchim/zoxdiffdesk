import Foundation
import Testing
@testable import DiffCore

/// M2-13: find in diff.
struct DiffFindTests {
    static let patch = """
    diff --git a/a b/a
    --- a/a
    +++ b/a
    @@ -1,3 +1,3 @@
     let Value = value + VALUE
    -old value
    +new Valve
    @@ -10,1 +10,1 @@
    -café
    +cafe

    """

    func file() throws -> FileDiff { try #require(DiffStreamParser.parse(Array(Self.patch.utf8)).files.first) }

    @Test func testFindsEveryHitInEitherCase() throws {
        let f = try file()
        let hits = DiffFind.matches(in: f, index: 3, query: Array("value".utf8))
        #expect(hits == [
            FindMatch(line: LineRef(file: 3, hunk: 0, line: 0), range: 4..<9),
            FindMatch(line: LineRef(file: 3, hunk: 0, line: 0), range: 12..<17),
            FindMatch(line: LineRef(file: 3, hunk: 0, line: 0), range: 20..<25),
            FindMatch(line: LineRef(file: 3, hunk: 0, line: 1), range: 4..<9),
        ])
        #expect(DiffFind.matches(in: f, index: 0, query: Array("Value".utf8), caseSensitive: true).count == 1)
    }

    @Test func testNonASCIIMatchesExactly() throws {
        let f = try file()
        #expect(DiffFind.matches(in: f, index: 0, query: Array("café".utf8)) ==
                [FindMatch(line: LineRef(file: 0, hunk: 1, line: 0), range: 0..<5)])
        #expect(DiffFind.matches(in: f, index: 0, query: Array("CAFÉ".utf8)).isEmpty)
        #expect(DiffFind.matches(in: f, index: 0, query: []).isEmpty)
    }

    @Test func testHitsDoNotOverlap() throws {
        let text = "diff --git a/b b/b\n--- a/b\n+++ b/b\n@@ -0,0 +1 @@\n+aaaa\n"
        let f = try #require(DiffStreamParser.parse(Array(text.utf8)).files.first)
        #expect(DiffFind.matches(in: f, index: 0, query: Array("aa".utf8)).map(\.range) == [0..<2, 2..<4])
    }
}
