import Foundation
import Testing
@testable import DiffCore

/// 1.1-03: reading `git diff-tree --cc` output. The samples were produced by git 2.43.
struct CombinedDiffTests {
    static let a = String(repeating: "a", count: 40), b = String(repeating: "b", count: 40)
    static let c = String(repeating: "c", count: 40), z = String(repeating: "0", count: 40)

    /// A two-parent merge whose conflicts were resolved by hand, with a quoted path.
    static let twoParents = """
    diff --cc f.txt
    index \(Self.a),\(Self.b)..\(Self.c)
    --- a/f.txt
    +++ b/f.txt
    @@@ -1,5 -1,5 +1,6 @@@ ctx
      a
    - B1
     -B2
    ++B12
      c
      d
     -e
     +E1
    ++new
    diff --cc "sp\\tace\\303\\251.txt"
    index \(Self.a),\(Self.b)..\(Self.c)
    --- "a/sp\\tace\\303\\251.txt"
    +++ "b/sp\\tace\\303\\251.txt"
    @@@ -1,1 -1,1 +1,1 @@@
    - z
     -y
    ++w

    """

    static func text(_ f: FileDiff, _ h: Int, _ l: Int) -> String {
        String(decoding: f.text(of: f.hunks[h].lines[l]), as: UTF8.self)
    }
    static func marks(_ f: FileDiff, _ h: Int, _ l: Int) -> String {
        String(decoding: f.parentMarks(of: f.hunks[h].lines[l]), as: UTF8.self)
    }

    @Test func twoParentMerge() throws {
        let files = try CombinedDiffParser.parse(Array(Self.twoParents.utf8))
        #expect(files.count == 2)
        let f = files[0]
        #expect(f.combinedParents == 2)
        #expect(f.raw?.newPath == GitPath("f.txt"))
        #expect(f.raw?.oldOID == Self.a && f.raw?.newOID == Self.c && f.raw?.status == .modified)
        #expect(f.hunks.count == 1)
        let h = f.hunks[0]
        #expect(h.oldStart == 1 && h.oldCount == 5 && h.newStart == 1 && h.newCount == 6)
        #expect(String(decoding: f.storage[h.sectionRange], as: UTF8.self) == " ctx")
        #expect(h.lines.map(\.kind) == [.context, .deletion, .deletion, .addition, .context, .context,
                                        .deletion, .addition, .addition])
        #expect(h.lines.map(\.newNumber) == [1, nil, nil, 2, 3, 4, nil, 5, 6])
        #expect(h.lines.allSatisfy { $0.oldNumber == nil })
        #expect((0..<9).map { Self.text(f, 0, $0) } == ["a", "B1", "B2", "B12", "c", "d", "e", "E1", "new"])
        #expect((0..<9).map { Self.marks(f, 0, $0) } == ["  ", "- ", " -", "++", "  ", "  ", " -", " +", "++"])
        #expect(f.additions == 3 && f.deletions == 3)
        // The quoted path is unquoted, octal escapes included (é is \303\251).
        #expect(files[1].raw?.newPath == GitPath("sp\tace\u{e9}.txt"))
        #expect(files[1].hunks[0].lines.map(\.kind) == [.deletion, .deletion, .addition])
    }

    /// An octopus merge of three parents, with a new binary file, a file the merge itself added
    /// and a file it deleted.
    @Test func octopusMerge() throws {
        let out = """
        diff --cc a
        index \(Self.a),\(Self.a),\(Self.a)..\(Self.c)
        --- a/a
        +++ b/a
        @@@@ -1,5 -1,5 -1,5 +1,5 @@@@
           l1
        ---l2
        +++ALL
           l3

        ---l5
        +++l5
        diff --cc b.bin
        index \(Self.z),\(Self.z),\(Self.z)..\(Self.c)
        new file mode 100644
        Binary files differ
        diff --cc evil
        index \(Self.z),\(Self.z),\(Self.z)..\(Self.c)
        new file mode 100644
        --- /dev/null
        +++ b/evil
        @@@@ -1,0 -1,0 -1,0 +1,1 @@@@
        +++evil
        diff --cc gone
        index \(Self.b),\(Self.b),\(Self.b)..\(Self.z)
        deleted file mode 100644,100644,100644
        --- a/gone
        +++ /dev/null
        @@@@ -1,1 -1,1 -1,1 +1,0 @@@@
        ---keep
        """
        let files = try CombinedDiffParser.parse(Array(out.utf8))
        #expect(files.map { $0.raw?.newPath.description } == ["a", "b.bin", "evil", "gone"])
        #expect(files.allSatisfy { $0.combinedParents == 3 })
        let a = files[0]
        #expect(a.combinedParents == 3)
        // The empty line lost its blank marks; it is still a context line of the result.
        #expect(a.hunks[0].lines.map(\.kind) == [.context, .deletion, .addition, .context, .context, .deletion, .addition])
        #expect(a.hunks[0].lines.map(\.newNumber) == [1, nil, 2, 3, 4, nil, 5])
        #expect(Self.marks(a, 0, 4) == "   " && Self.text(a, 0, 4) == "")
        #expect(files[1].isBinary && files[1].raw?.status == .added)
        #expect(files[2].raw?.status == .added && files[2].raw?.newMode == "100644")
        #expect(files[2].hunks[0].lines.map(\.kind) == [.addition])
        #expect(files[3].raw?.status == .deleted && files[3].raw?.oldMode == "100644" && files[3].raw?.newMode == "000000")
        #expect(files[3].hunks[0].lines.map(\.kind) == [.deletion])
    }

    /// git counts a line lost from a parent next to a hunk without showing it, so a parent's
    /// range can be larger than its lines. The hunk still ends at the next header.
    @Test func parentRangesThatDoNotAddUp() throws {
        let out = """
        diff --cc f
        index \(Self.a),\(Self.b)..\(Self.c)
        --- a/f
        +++ b/f
        @@@ -65,6 -65,9 +63,6 @@@ line 6
          line 64
        + line 67
          line 68
        --line 70
        ++R 68
          line 71
        @@@ -129,1 -127,1 +124,2 @@@
          line 125
        ++R ins 128
        """
        let files = try CombinedDiffParser.parse(Array(out.utf8))
        #expect(files.count == 1 && files[0].hunks.count == 2)
        #expect(files[0].hunks[0].lines.count == 6 && files[0].hunks[1].lines.count == 2)
        #expect(files[0].hunks[1].lines.map(\.newNumber) == [124, 125])
    }

    @Test func malformedOutputIsRejected() throws {
        let head = "diff --cc f\nindex \(Self.a),\(Self.b)..\(Self.c)\n--- a/f\n+++ b/f\n"
        let bad = [
            head + "@@@ -1,2 -1,2 +1,2 @@@\n  x\n",                   // result lines missing
            head + "@@@ -1,1 -1,1 +1,1 @@@\n+-x\n",                   // + and - on one line
            head + "@@@ -1,1 -1,1 +1,1 @@@\n  x\nstray\n",            // junk after a hunk
            head + "@@ -1,1 +1,1 @@\n x\n",                           // an ordinary hunk
            head + "@@@ -1,1 -1,1 +1,1 @@@\n  x\n@@@@ -1,1 -1,1 -1,1 +1,1 @@@@\n   y\n", // parent count changes
            "diff --cc \"unterminated\n",
            "garbage\n",
        ]
        for s in bad {
            #expect(throws: DiffParseError.self, "\(s)") { try CombinedDiffParser.parse(Array(s.utf8)) }
        }
        #expect(try CombinedDiffParser.parse([]).isEmpty)
    }

    @Test func unquote() {
        #expect(GitQuote.cUnquote(Array("plain name".utf8)) == Array("plain name".utf8))
        #expect(GitQuote.cUnquote(Array("\"a\\\"b\\\\c\\n\\001\"".utf8)) == Array("a\"b\\c\n\u{1}".utf8))
        for bad in ["\"abc", "\"a\\q\"", "\"a\\09\"", "\"a\\\""] {
            #expect(GitQuote.cUnquote(Array(bad.utf8)) == nil, "\(bad)")
        }
        // Round trip with the quoting the stream parser expects.
        let raw: [UInt8] = [0x61, 0x09, 0x22, 0x5C, 0x7F, 0xC3, 0xA9]
        #expect(GitQuote.cUnquote(GitQuote.cQuote(raw)) == raw)
    }

    @Test func rowsOfACombinedFile() throws {
        let files = try CombinedDiffParser.parse(Array(Self.twoParents.utf8))
        let rows = DisplayRowBuilder(pointerText: Set(files.indices)).rows(for: files)
        #expect(rows.filter { if case .unified = $0 { true } else { false } }.count == 12)
        #expect(files[0].parentMarks(of: DiffLine(kind: .context, oldNumber: nil, newNumber: nil, textRange: 0..<0)).isEmpty)
    }
}
