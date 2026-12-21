import Testing
@testable import DiffCore

/// M3-10: the byte-budgeted LRU cache behind parsed diffs and highlight results.
struct ByteBudgetCacheTests {
    @Test func evictsLeastRecentlyUsedByBytes() {
        var c = ByteBudgetCache<String, Int>(limit: 100)
        c.insert(1, for: "a", cost: 40)
        c.insert(2, for: "b", cost: 40)
        #expect(c.value(for: "a") == 1)          // "a" is now the most recent
        c.insert(3, for: "c", cost: 40)           // over budget: "b" goes
        #expect(c.contains("a") && !c.contains("b") && c.contains("c"))
        #expect(c.totalCost == 80)
    }

    @Test func replacingAKeyKeepsTheTotalRight() {
        var c = ByteBudgetCache<String, Int>(limit: 100)
        c.insert(1, for: "a", cost: 30)
        c.insert(2, for: "a", cost: 50)
        #expect(c.count == 1 && c.totalCost == 50 && c.value(for: "a") == 2)
        c.removeValue(for: "a")
        #expect(c.count == 0 && c.totalCost == 0)
    }

    @Test func entryLargerThanTheBudgetIsNotKept() {
        var c = ByteBudgetCache<String, Int>(limit: 100)
        c.insert(1, for: "a", cost: 60)
        c.insert(2, for: "huge", cost: 101)
        #expect(!c.contains("huge") && c.contains("a") && c.totalCost == 60)
    }

    @Test func countCapAndShrinkingTheBudget() {
        var c = ByteBudgetCache<Int, Int>(limit: 1_000, maxCount: 2)
        for i in 0..<5 { c.insert(i, for: i, cost: 1) }
        #expect(c.count == 2 && c.contains(3) && c.contains(4))
        c.limit = 1
        #expect(c.count == 1 && c.contains(4))
    }

    @Test func removeAllReportsTheBytesReleased() {
        var c = ByteBudgetCache<Int, Int>(limit: 1_000)
        for i in 0..<10 { c.insert(i, for: i, cost: 7) }
        #expect(c.removeAll() == 70)
        #expect(c.count == 0 && c.totalCost == 0 && c.value(for: 3) == nil)
        c.insert(1, for: 1, cost: 5)               // still usable after a purge
        #expect(c.value(for: 1) == 1)
    }

    @Test func parsedFileCostCoversItsBytesAndLines() throws {
        let patch = Array("""
        diff --git a/a.txt b/a.txt
        index 1111111..2222222 100644
        --- a/a.txt
        +++ b/a.txt
        @@ -1,2 +1,2 @@
        -one
        +uno
         two

        """.utf8)
        var parser = DiffStreamParser()
        var files = try parser.feed(patch)
        files += try parser.finish()
        let file = try #require(files.first)
        #expect(file.estimatedBytes > file.storage.count)
        #expect(file.estimatedBytes < file.storage.count + 4_096)
    }
}
