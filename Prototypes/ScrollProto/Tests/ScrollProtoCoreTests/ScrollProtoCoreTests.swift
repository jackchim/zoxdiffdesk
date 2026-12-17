import Testing
@testable import ScrollProtoCore

struct SelectionTests {
    let rows: [ProtoRow] = [
        ProtoRow(kind: .hunk, oldNumber: nil, newNumber: nil, left: "@@ -1 +1 @@", right: nil),
        ProtoRow(kind: .context, oldNumber: 1, newNumber: 1, left: "alpha", right: "alpha"),
        ProtoRow(kind: .change, oldNumber: 2, newNumber: 2, left: "beta old", right: "beta new"),
        ProtoRow(kind: .deletion, oldNumber: 3, newNumber: nil, left: "gamma", right: nil),
        ProtoRow(kind: .addition, oldNumber: nil, newNumber: 3, left: nil, right: "delta 中文"),
        ProtoRow(kind: .context, oldNumber: 4, newNumber: 4, left: "omega", right: "omega"),
    ]

    @Test func leftSideCopiesOldTextOnly() {
        var s = SelectionModel(side: .left, at: TextPoint(row: 0, column: 0))
        s.extend(to: TextPoint(row: 5, column: 5))
        #expect(s.copiedText(rows: rows) == "alpha\nbeta old\ngamma\nomega")
    }

    @Test func rightSideCopiesNewTextOnly() {
        var s = SelectionModel(side: .right, at: TextPoint(row: 5, column: 2))   // dragged upwards
        s.extend(to: TextPoint(row: 2, column: 5))
        #expect(s.copiedText(rows: rows) == "new\ndelta 中文\nom")
    }

    @Test func endingAtColumnZeroKeepsNewline() {
        var s = SelectionModel(side: .left, at: TextPoint(row: 1, column: 0))
        s.extend(to: TextPoint(row: 2, column: 0))
        #expect(s.copiedText(rows: rows) == "alpha\n")
    }

    @Test func spansForDrawing() {
        var s = SelectionModel(side: .right, at: TextPoint(row: 1, column: 2))
        s.extend(to: TextPoint(row: 4, column: 3))
        #expect(s.span(inRow: 1, rows: rows) == 2..<5)
        #expect(s.span(inRow: 3, rows: rows) == nil)       // no right text
        #expect(s.span(inRow: 4, rows: rows) == 0..<3)
        #expect(s.span(inRow: 5, rows: rows) == nil)
        #expect(SelectionModel(side: .left, at: TextPoint(row: 1, column: 1)).copiedText(rows: rows).isEmpty)
    }
}

struct SyntheticTests {
    @Test func deterministicAndConsistent() {
        let a = SyntheticDiff.rows(count: 100_000), b = SyntheticDiff.rows(count: 100_000)
        #expect(a.count == 100_000 && a == b)
        var old = 0
        for r in a where r.oldNumber != nil {
            #expect(r.oldNumber == old + 1 || old == 0)
            old = r.oldNumber ?? old
        }
    }
}

struct FrameStatsTests {
    @Test func percentilesAndHitches() {
        var f = FrameStats(targetFPS: 60)
        for ms in [1.0, 2, 3, 4, 5, 6, 7, 8, 9, 30] { f.record(milliseconds: ms) }
        #expect(f.hitches == 1)
        #expect(f.percentile(50) == 5)
        #expect(f.percentile(100) == 30)
        #expect(abs(f.onBudgetRatio - 0.9) < 1e-9)
    }
}
