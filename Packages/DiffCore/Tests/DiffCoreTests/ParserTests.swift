import Foundation
import Testing
@testable import DiffCore

struct ParserTests {
    func parse(_ s: String) throws -> DiffResult { try DiffStreamParser.parse(Array(s.utf8)) }

    @Test func hunkHeaderForms() throws {
        let h = try DiffStreamParser.parseHunkHeader(ArraySlice("@@ -12,0 +13 @@ func x()".utf8), base: 100)
        #expect(h.oldStart == 12 && h.oldCount == 0 && h.newStart == 13 && h.newCount == 1)
        #expect(h.sectionRange == 115..<124)   // " func x()"
        #expect(throws: DiffParseError.self) {
            _ = try DiffStreamParser.parseHunkHeader(ArraySlice("@@ -a +1 @@".utf8), base: 0)
        }
    }

    @Test func patchOnlyInputWithoutRawSummary() throws {
        let r = try parse("""
        diff --git a/x b/x
        index 1111111..2222222 100644
        --- a/x
        +++ b/x
        @@ -1,2 +1,2 @@
        -old
        +new
         same

        """)
        #expect(r.rawEntries.isEmpty)
        #expect(r.files.count == 1)
        let f = r.files[0]
        #expect(f.additions == 1 && f.deletions == 1)
        #expect(f.hunks[0].lines.map(\.kind) == [.deletion, .addition, .context])
        #expect(f.hunks[0].lines[2].oldNumber == 2 && f.hunks[0].lines[2].newNumber == 2)
        #expect(String(decoding: f.text(of: f.hunks[0].lines[1]), as: UTF8.self) == "new")
    }

    @Test func hunkEndsByCountNotByPrefix() throws {
        // A deleted line whose text is "-- a/x" looks like a header line ("--- a/x").
        let r = try parse("""
        diff --git a/x b/x
        --- a/x
        +++ b/x
        @@ -1 +0,0 @@
        --- a/x
        diff --git a/y b/y
        --- a/y
        +++ b/y
        @@ -0,0 +1 @@
        +y

        """)
        #expect(r.files.count == 2)
        #expect(r.files[0].hunks[0].lines.count == 1)
        #expect(String(decoding: r.files[0].text(of: r.files[0].hunks[0].lines[0]), as: UTF8.self) == "-- a/x")
    }

    @Test func truncatedHunkIsAnError() {
        #expect(throws: DiffParseError.self) {
            _ = try parse("diff --git a/x b/x\n@@ -1,3 +1,3 @@\n a\n")
        }
    }

    @Test func gitQuoting() {
        #expect(GitQuote.cQuote(Array("a/plain 中文.txt".utf8)) == Array("a/plain 中文.txt".utf8))
        #expect(GitQuote.cQuote(Array("a/t\tq\"b\\".utf8)) == Array("\"a/t\\tq\\\"b\\\\\"".utf8))
        #expect(GitQuote.cQuote([0x61, 0x01]) == Array("\"a\\001\"".utf8))
    }

    @Test func splitAlignmentPairsRuns() throws {
        let r = try parse("""
        diff --git a/x b/x
        @@ -1,5 +1,3 @@
         a
        -b
        -c
        +B
         d
        -e

        """)
        let rows = SplitAligner.rows(r.files[0].hunks[0])
        #expect(rows.count == 5)
        #expect(rows[1].left?.kind == .deletion && rows[1].right?.kind == .addition)
        #expect(rows[2].left?.kind == .deletion && rows[2].right == nil)
        #expect(rows[4].left?.kind == .deletion && rows[4].right == nil)
        // Left column = old side, right column = new side, in order.
        #expect(rows.compactMap(\.left).map(\.oldNumber) == [1, 2, 3, 4, 5])
        #expect(rows.compactMap(\.right).map(\.newNumber) == [1, 2, 3])
    }
}

struct TextDecodingTests {
    let td = TextDecoding(preferredLanguage: "zh-Hans")

    @Test func utf8AndBOM() {
        #expect(td.detect(Array("你好".utf8)).source == .utf8)
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("x".utf8)
        let e = td.detect(bom)
        #expect(e.source == .bom && e.bomLength == 3)
        #expect(TextDecoding.decode(bom, as: e) == "x")
        #expect(td.detect([0xFF, 0xFE, 0x41, 0x00]).encoding == .utf16LittleEndian)
    }

    @Test func attributeWins() {
        #expect(td.detect(Array("abc".utf8), attribute: "UTF-16LE").source == .attribute)
    }

    @Test func unknownFallsBackToLatin1() {
        let bytes: [UInt8] = [0x81, 0xFF, 0xFE, 0x30]
        let e = TextDecoding(candidates: []).detect(bytes)
        #expect(e.isUnknown && e.encoding == .isoLatin1)
        #expect(TextDecoding.decode(bytes, as: e).unicodeScalars.count == 4)
    }

    @Test func strictUTF8() {
        #expect(TextDecoding.isValidUTF8(Array("ok ✓".utf8)))
        #expect(!TextDecoding.isValidUTF8([0xC3]))
        #expect(!TextDecoding.isValidUTF8([0xED, 0xA0, 0x80]))   // UTF-16 surrogate encoded in UTF-8
    }

    #if canImport(Darwin)
    @Test func gb18030Candidate() throws {
        let bytes: [UInt8] = [0xC4, 0xE3, 0xBA, 0xC3]   // 你好
        let e = td.detect(bytes)
        #expect(e.source == .candidate)
        #expect(TextDecoding.decode(bytes, as: e) == "你好")
    }
    #endif

    @Test func attributeMeansUTF8InTheDiff() {
        // git stores files with working-tree-encoding as UTF-8, so the diff bytes are UTF-8.
        let e = td.detect(Array("你好".utf8), attribute: "GB18030")
        #expect(e.source == .attribute && e.encoding == .utf8)
        // Bytes committed before the attribute existed are decoded with it.
        let legacy = td.detect([0x81, 0x30, 0x81, 0x30], attribute: "ISO-8859-1")
        #expect(legacy.source == .attribute && legacy.encoding == .isoLatin1)
    }

    @Test func manualChoiceWins() {
        let e = td.detect(Array("abc".utf8), attribute: "UTF-16LE", override: .isoLatin1)
        #expect(e.source == .manual && e.encoding == .isoLatin1)
    }

    @Test func menuChoices() {
        let ids = TextDecoding.choices.map(\.id)
        #expect(ids.first == "UTF-8")
        #expect(ids.contains("Shift_JIS") && ids.contains("ISO-8859-1"))
        #expect(TextDecoding.choice(id: "shift_jis")?.encoding == .shiftJIS)
        #if canImport(Darwin)
        #expect(ids.contains("GB18030") && ids.contains("Big5") && ids.contains("EUC-KR"))
        #endif
    }

    #if canImport(Darwin)
    /// M1-27 acceptance samples: GB18030 (with a four-byte sequence), Big5 and Shift-JIS.
    @Test func cjkSamples() throws {
        let gb: [UInt8] = [196, 227, 186, 195, 163, 172, 202, 192, 189, 231, 162, 227, 148, 57, 252, 54]
        let eGB = TextDecoding(preferredLanguage: "zh-Hans").detect(gb)
        #expect(eGB.source == .candidate)
        #expect(TextDecoding.decode(gb, as: eGB) == "你好，世界€😀")

        let big5: [UInt8] = [193, 99, 197, 233, 164, 164, 164, 229]
        let eBig5 = TextDecoding(preferredLanguage: "zh-Hant-TW").detect(big5)
        #expect(TextDecoding.decode(big5, as: eBig5) == "繁體中文")

        let sjis: [UInt8] = [147, 250, 150, 123, 140, 234, 131, 101, 131, 76, 131, 88, 131, 103]
        let eSJIS = TextDecoding(preferredLanguage: "ja-JP").detect(sjis)
        #expect(TextDecoding.decode(sjis, as: eSJIS) == "日本語テキスト")

        // A Big5 file seen with the simplified-Chinese default is fixed by picking Big5 by hand.
        let manual = TextDecoding(preferredLanguage: "zh-Hans").detect(big5, override: try #require(TextDecoding.choice(id: "Big5")).encoding)
        #expect(TextDecoding.decode(big5, as: manual) == "繁體中文")
    }
    #endif

    @Test func defaultCandidatesByLanguage() {
        #expect(TextDecoding.defaultCandidates(for: "ja-JP") == [.shiftJIS])
        #expect(TextDecoding.defaultCandidates(for: "en-US").isEmpty)
    }

    /// M2-05: a conflicted path in `diff-index --cached` or `diff-files -0` output is a raw
    /// record with "* Unmerged path" in place of a patch block.
    @Test func unmergedPathHasNoPatchBlock() throws {
        let z = String(repeating: "0", count: 40)
        let a = String(repeating: "a", count: 40), b = String(repeating: "b", count: 40)
        let text = ":000000 100644 \(z) \(z) U\0c.txt\0:100644 100644 \(a) \(b) M\0d.txt\0\0"
            + "* Unmerged path c.txt\ndiff --git a/d.txt b/d.txt\nindex \(a)..\(b) 100644\n--- a/d.txt\n+++ b/d.txt\n"
            + "@@ -1 +1 @@\n-x\n+y\n"
        let r = try DiffStreamParser.parse(Array(text.utf8))
        #expect(r.files.count == 2)
        let conflicted = try #require(r.files.first { $0.status == .unmerged })
        #expect(conflicted.newPath == GitPath("c.txt"))
        #expect(conflicted.gitHeaderRange == nil && conflicted.storage.isEmpty)
        let changed = try #require(r.files.first { $0.status == .modified })
        #expect(changed.additions == 1 && changed.deletions == 1)
        // Only a conflict, as `diff-index --cached HEAD` prints it during a merge.
        let alone = try DiffStreamParser.parse(Array(":100644 000000 \(a) \(z) U\0c.txt\0\0* Unmerged path c.txt\n".utf8))
        #expect(alone.files.map(\.status) == [.unmerged])
        let once = DiffSerializer.serialize(r)
        #expect(DiffSerializer.serialize(try DiffStreamParser.parse(once)) == once)
    }
}
