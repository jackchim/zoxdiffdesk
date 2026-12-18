import Foundation
import Testing
@testable import DiffCore

/// 1.1-01 and 1.1-02: what counts as an LFS pointer or a gitlink, from patch text alone.
struct PointerParseTests {
    static let oid = String(repeating: "c", count: 64)

    static func lines(_ s: String) -> [ArraySlice<UInt8>] {
        s.split(separator: "\n", omittingEmptySubsequences: false).map { ArraySlice(Array($0.utf8)) }
    }

    @Test func pointerParsing() {
        let v = "version https://git-lfs.github.com/spec/v1"
        #expect(LFSPointer.parse(lines: Self.lines("\(v)\noid sha256:\(Self.oid)\nsize 12345"))
                == LFSPointer(oid: Self.oid, size: 12345))
        // Extension lines sort before `oid`; the legacy version URL is accepted.
        #expect(LFSPointer.parse(lines: Self.lines("version https://hawser.github.com/spec/v1\next-0-foo sha256:\(Self.oid)\noid sha256:\(Self.oid)\nsize 0"))
                == LFSPointer(oid: Self.oid, size: 0))
        let rejected = [
            "oid sha256:\(Self.oid)\n\(v)\nsize 1",                 // version not first
            "\(v)\nsize 1\noid sha256:\(Self.oid)",                 // keys out of order
            "\(v)\noid sha256:\(Self.oid)",                         // no size
            "\(v)\noid md5:\(Self.oid)\nsize 1",                    // wrong hash
            "\(v)\noid sha256:\(Self.oid.uppercased())\nsize 1",    // upper-case hex
            "\(v)\noid sha256:\(Self.oid)\nsize -1",                // not digits
            "\(v)\noid sha256:\(Self.oid)\nsize 99999999999999999999", // too large
            "version https://example.com/spec/v1\noid sha256:\(Self.oid)\nsize 1",
            "\(v)\noid sha256:\(Self.oid)\nsize 1\nzzz other",      // unknown key
            "\(v)\noid sha256:\(Self.oid)\nsize 1\n",               // trailing empty line
        ]
        for text in rejected { #expect(LFSPointer.parse(lines: Self.lines(text)) == nil, "\(text)") }
        // A long file is never a pointer.
        let long = "\(v)\next-0-a \(String(repeating: "x", count: 1100))\noid sha256:\(Self.oid)\nsize 1"
        #expect(LFSPointer.parse(lines: Self.lines(long)) == nil)
    }

    static let patch = """
    diff --git a/big.psd b/big.psd
    index 1111111..2222222 100644
    --- a/big.psd
    +++ b/big.psd
    @@ -1,3 +1,3 @@
     version https://git-lfs.github.com/spec/v1
    -oid sha256:\(String(repeating: "a", count: 64))
    -size 10
    +oid sha256:\(String(repeating: "b", count: 64))
    +size 20
    diff --git a/tail.txt b/tail.txt
    index 1111111..2222222 100644
    --- a/tail.txt
    +++ b/tail.txt
    @@ -4,3 +4,3 @@
     version https://git-lfs.github.com/spec/v1
    -oid sha256:\(String(repeating: "a", count: 64))
    +oid sha256:\(String(repeating: "b", count: 64))
     size 10
    diff --git a/lib b/lib
    index 3333333333333333333333333333333333333333..4444444444444444444444444444444444444444 160000
    --- a/lib
    +++ b/lib
    @@ -1 +1 @@
    -Subproject commit 3333333333333333333333333333333333333333
    +Subproject commit 4444444444444444444444444444444444444444-dirty

    """

    @Test func summaryRows() throws {
        let files = try DiffStreamParser.parse(Array(Self.patch.utf8)).files
        let a = LFSPointer(oid: String(repeating: "a", count: 64), size: 10)
        let b = LFSPointer(oid: String(repeating: "b", count: 64), size: 20)
        let lib = SubmoduleChange(old: ObjectID(hex: String(repeating: "3", count: 40)),
                                  new: ObjectID(hex: String(repeating: "4", count: 40)), dirty: true)
        #expect(files[1].lfsPointers == nil, "a hunk that does not start at line 1 is not the whole file")
        #expect(files[0].submoduleChange == nil && files[1].submoduleChange == nil)
        #expect(files[2].submoduleChange == lib)
        #expect(files[2].lfsPointers == nil)

        let rows = DisplayRowBuilder().rows(for: files)
        #expect(rows.filter { if case .placeholder = $0 { true } else { false } } == [
            .placeholder(file: 0, reason: .lfsPointer(old: a, new: b)),
            .placeholder(file: 2, reason: .submodule(lib)),
        ])
        // A comment on a pointer's line keeps the lines, so the comment shows.
        let commented = DisplayRowBuilder(threads: [ThreadAnchor(file: 0, side: .new, line: 2): [7]]).rows(for: files)
        #expect(commented.contains(.thread(7)))
        #expect(!commented.contains(.placeholder(file: 0, reason: .lfsPointer(old: a, new: b))))
        #expect(DisplayRowBuilder(pointerText: [0, 2]).rows(for: files)
                    .allSatisfy { if case .placeholder = $0 { false } else { true } })
    }
}
