import Foundation
import Testing
@testable import DiffCore

/// M1-13 (file tree) and M1-18 (context expansion) on hand-written patches. The checks against
/// git itself are in GitKitTests (FileTreeGitTests).
struct FileTreeTests {
    static let patch = """
    :100644 100644 1111111 2222222 M\u{0}Sources/App/main.swift\u{0}:000000 100644 0000000 3333333 A\u{0}Sources/App/View.swift\u{0}:100644 100644 4444444 4444444 R100\u{0}old.md\u{0}docs/new.md\u{0}:100644 000000 5555555 0000000 D\u{0}z.txt\u{0}\u{0}diff --git a/Sources/App/main.swift b/Sources/App/main.swift
    index 1111111..2222222 100644
    --- a/Sources/App/main.swift
    +++ b/Sources/App/main.swift
    @@ -1,2 +1,2 @@
    -a
    +b
     c
    diff --git a/Sources/App/View.swift b/Sources/App/View.swift
    new file mode 100644
    index 0000000..3333333
    --- /dev/null
    +++ b/Sources/App/View.swift
    @@ -0,0 +1,3 @@
    +1
    +2
    +3
    diff --git a/old.md b/docs/new.md
    similarity index 100%
    rename from old.md
    rename to docs/new.md
    diff --git a/z.txt b/z.txt
    deleted file mode 100644
    index 5555555..0000000
    --- a/z.txt
    +++ /dev/null
    @@ -1 +0,0 @@
    -z

    """

    func tree(_ filter: String = "") throws -> FileTree {
        FileTree(files: try DiffStreamParser.parse(Array(Self.patch.utf8)).files, filter: filter)
    }

    @Test func foldsSingleDirectoriesAndSortsDirectoriesFirst() throws {
        let t = try tree()
        #expect(t.fileCount == 4)
        #expect(t.additions == 4 && t.deletions == 2)
        #expect(t.roots.map(\.name) == ["Sources/App", "docs", "z.txt"])
        let app = t.roots[0]
        #expect(app.additions == 4 && app.deletions == 1)
        #expect(app.children?.map(\.name) == ["View.swift", "main.swift"])
        #expect(app.children?.map(\.status) == ["A", "M"])
        let renamed = try #require(t.roots[1].children?.first)
        #expect(renamed.status == "R" && renamed.oldPath == "old.md" && renamed.path == "docs/new.md")
        #expect(t.leaves.map(\.fileIndex) == [1, 0, 2, 3])
    }

    @Test func filtersBySubstringAndGlob() throws {
        #expect(try tree("view").leaves.map(\.path) == ["Sources/App/View.swift"])
        #expect(try tree("*.swift").leaves.count == 2)
        #expect(try tree("Sources/*/*.swift").leaves.count == 2)
        #expect(try tree("Sources/*.swift").leaves.isEmpty)
        #expect(try tree("**/new.md").leaves.map(\.path) == ["docs/new.md"])
        #expect(try tree("nothing").roots.isEmpty)
        // Totals describe the commit, not the filtered view.
        #expect(try tree("nothing").fileCount == 4)
    }
}

struct ContextExpansionTests {
    /// Two hunks of a 100-line file with 50 hidden lines between them (US-06's case).
    static let patch = """
    diff --git a/f b/f
    --- a/f
    +++ b/f
    @@ -8,7 +8,7 @@
     8
     9
     10
    -11
    +eleven
     12
     13
     14
    @@ -65,7 +65,8 @@
     65
     66
     67
    +new
     68
     69
     70
     71

    """

    static let newSide: [ArraySlice<UInt8>] = {
        var text = (1...100).map(String.init)
        text[10] = "eleven"
        text.insert("new", at: 67)
        return ContextExpansion.lines(of: Array((text.joined(separator: "\n") + "\n").utf8))
    }()

    func file() throws -> FileDiff { try #require(DiffStreamParser.parse(Array(Self.patch.utf8)).files.first) }

    /// Unified rows as (old, new, text) for checking numbers and content together.
    func lines(_ f: FileDiff) -> [(Int?, Int?, String)] {
        f.hunks.flatMap { $0.lines }.map { ($0.oldNumber, $0.newNumber, String(decoding: f.text(of: $0), as: UTF8.self)) }
    }

    @Test func linesSplitLikeGit() {
        #expect(ContextExpansion.lines(of: []).isEmpty)
        #expect(ContextExpansion.lines(of: Array("a\nb".utf8)).map { Array($0) } == [Array("a".utf8), Array("b".utf8)])
        #expect(ContextExpansion.lines(of: Array("a\n\n".utf8)).count == 2)
    }

    @Test func expandDownTwentyThenAll() throws {
        let f = try file()
        let gaps = DisplayRowBuilder().gaps(in: f)
        #expect(gaps.map(\.new) == [1..<8, 15..<65])
        let middle = gaps[1]
        #expect(middle.count == 50)

        let down = ContextExpansion.expand(f, gap: middle, direction: .down, newSide: Self.newSide)
        #expect(down.hunks.count == 2)
        #expect(down.hunks[0].newCount == 27 && down.hunks[0].oldCount == 27)
        let shown = lines(down).filter { $0.1.map { $0 >= 15 && $0 < 65 } ?? false }
        #expect(shown.map(\.1) == (15..<35).map { Optional($0) })
        #expect(shown.allSatisfy { $0.0 == $0.1 && $0.2 == String($0.1 ?? 0) })
        let left = DisplayRowBuilder().gaps(in: down)
        #expect(left.map(\.new) == [1..<8, 35..<65])

        let all = ContextExpansion.expand(down, gap: left[1], direction: .all, newSide: Self.newSide)
        #expect(all.hunks.count == 1)
        let h = all.hunks[0]
        #expect(h.oldStart == 8 && h.newStart == 8 && h.oldCount == 64 && h.newCount == 65)
        // Line numbers are continuous on both sides and the text is the file's.
        #expect(lines(all).compactMap(\.1) == Array(8...72))
        #expect(lines(all).compactMap(\.0) == Array(8...71))
        for (_, n, text) in lines(all) where n != nil {
            #expect(String(decoding: Self.newSide[n! - 1], as: UTF8.self) == text)
        }
    }

    @Test func expandUpGrowsTheHunkBelow() throws {
        let f = try file()
        let gap = DisplayRowBuilder().gaps(in: f)[1]
        let up = ContextExpansion.expand(f, gap: gap, direction: .up, newSide: Self.newSide)
        #expect(up.hunks[1].oldStart == 45 && up.hunks[1].newStart == 45)
        #expect(up.hunks[1].oldCount == 27 && up.hunks[1].newCount == 28)
        #expect(DisplayRowBuilder().gaps(in: up).map(\.new) == [1..<8, 15..<45])
    }

    @Test func leadingGapOnlyGrowsUpwards() throws {
        let f = try file()
        let gap = DisplayRowBuilder().gaps(in: f)[0]
        let down = ContextExpansion.expand(f, gap: gap, direction: .down, newSide: Self.newSide)
        #expect(down.hunks[0].oldStart == 1 && down.hunks[0].newStart == 1)
        #expect(DisplayRowBuilder().gaps(in: down).map(\.new) == [15..<65])
    }

    @Test func expandAllRevealsEveryGap() throws {
        let all = ContextExpansion.expandAll(try file(), newSide: Self.newSide)
        #expect(all.hunks.count == 1)
        #expect(lines(all).compactMap(\.1) == Array(1...72))
    }

    @Test func aShortFileLeavesTheDiffAlone() throws {
        let f = try file()
        let gap = DisplayRowBuilder().gaps(in: f)[1]
        #expect(ContextExpansion.expand(f, gap: gap, direction: .all, newSide: Array(Self.newSide.prefix(20))) == f)
    }
}

struct AnchorFingerprintTests {
    @Test func ignoresWhitespaceAndDependsOnNeighbours() throws {
        let f = try #require(DiffStreamParser.parse(Array(ContextExpansionTests.patch.utf8)).files.first)
        let a = AnchorFingerprint.hash(file: f, side: .new, line: 11)
        #expect(a.count == 16)
        #expect(a == AnchorFingerprint.hash(file: f, side: .new, line: 11))
        #expect(a != AnchorFingerprint.hash(file: f, side: .new, line: 12))
        #expect(a != AnchorFingerprint.hash(file: f, side: .old, line: 11))   // "eleven" vs "11"
        let spaced = try #require(DiffStreamParser.parse(Array(ContextExpansionTests.patch
            .replacingOccurrences(of: "+eleven", with: "+  elev en\t").utf8)).files.first)
        #expect(AnchorFingerprint.hash(file: spaced, side: .new, line: 11) == a)
    }
}
