import Foundation
import Testing
@testable import DiffCore

/// Contract C2: row shapes for unified and split view.
struct DisplayRowTests {
    static let patch = """
    diff --git a/a b/a
    --- a/a
    +++ b/a
    @@ -3,5 +3,4 @@ func f()
     x
    -y1
    -y2
    +z1
     w
     v
    @@ -20,0 +20,1 @@
    +tail
    diff --git a/bin b/bin
    Binary files a/bin and b/bin differ
    diff --git a/m b/m
    old mode 100644
    new mode 100755

    """

    func files() throws -> [FileDiff] { try DiffStreamParser.parse(Array(Self.patch.utf8)).files }

    @Test func unifiedRows() throws {
        let rows = DisplayRowBuilder().rows(for: try files())
        let r = { (h: Int, l: Int) in DisplayRow.unified(LineRef(file: 0, hunk: h, line: l)) }
        #expect(rows == [
            .fileHeader(file: 0),
            .expander(file: 0, gap: LineGap(beforeHunk: 0, old: 1..<3, new: 1..<3)),
            .hunkHeader(file: 0, hunk: 0), r(0, 0), r(0, 1), r(0, 2), r(0, 3), r(0, 4), r(0, 5),
            .expander(file: 0, gap: LineGap(beforeHunk: 1, old: 8..<21, new: 7..<20)),
            .hunkHeader(file: 0, hunk: 1), r(1, 0),
            .fileHeader(file: 1), .placeholder(file: 1, reason: .binary),
            .fileHeader(file: 2), .placeholder(file: 2, reason: .noContentChange),
        ])
    }

    @Test func splitPairsDeletionsWithAdditions() throws {
        let rows = DisplayRowBuilder(layout: .split).rows(for: try files())
        let ref = { (l: Int) in LineRef(file: 0, hunk: 0, line: l) }
        let hunk0 = Array(rows.drop { $0 != .hunkHeader(file: 0, hunk: 0) }.dropFirst().prefix(5))
        #expect(hunk0 == [
            .split(file: 0, left: ref(0), right: ref(0)),
            .split(file: 0, left: ref(1), right: ref(3)),
            .split(file: 0, left: ref(2), right: nil),
            .split(file: 0, left: ref(4), right: ref(4)),
            .split(file: 0, left: ref(5), right: ref(5)),
        ])
    }

    @Test func collapsedViewedAndTooLarge() throws {
        let f = try files()
        #expect(DisplayRowBuilder(collapsed: [0]).rows(for: f).prefix(2) ==
                [.fileHeader(file: 0), .placeholder(file: 0, reason: .collapsed)])
        #expect(DisplayRowBuilder(viewed: [0]).rows(for: f)[1] == .placeholder(file: 0, reason: .viewed))
        #expect(DisplayRowBuilder(maxLinesPerFile: 3).rows(for: f)[1] == .placeholder(file: 0, reason: .tooLarge(lines: 7)))
        #expect(DisplayRowBuilder(maxLinesPerFile: 3, forceShow: [0]).rows(for: f)[1].reuseKind == "expander")
    }

    @Test func threadsFollowTheirLine() throws {
        let threads: [ThreadAnchor: [ThreadID]] = [
            ThreadAnchor(file: 0, side: .new, line: 3): [7],   // context line "x"
            ThreadAnchor(file: 0, side: .old, line: 5): [8],   // deleted "y2"
        ]
        let rows = DisplayRowBuilder(threads: threads).rows(for: try files())
        let i7 = try #require(rows.firstIndex(of: .thread(7)))
        let i8 = try #require(rows.firstIndex(of: .thread(8)))
        #expect(rows[i7 - 1] == .unified(LineRef(file: 0, hunk: 0, line: 0)))
        #expect(rows[i8 - 1] == .unified(LineRef(file: 0, hunk: 0, line: 2)))
        let split = DisplayRowBuilder(layout: .split, threads: threads).rows(for: try files())
        #expect(split.filter { if case .thread = $0 { true } else { false } }.count == 2)
    }

    @Test func tenThousandRowsAreCheap() throws {
        var text = "diff --git a/big b/big\n--- a/big\n+++ b/big\n@@ -1,5000 +1,5000 @@\n"
        for i in 0..<5000 { text += "-old \(i)\n+new \(i)\n" }
        let f = try DiffStreamParser.parse(Array(text.utf8)).files
        let clock = ContinuousClock()
        var rows: [DisplayRow] = []
        let t = clock.measure { rows = DisplayRowBuilder().rows(for: f) }
        #expect(rows.count == 10_002)
        // M1-05 target is < 5 ms in release builds; tests run in debug, so allow headroom.
        #expect(t < .milliseconds(100))
    }
}
