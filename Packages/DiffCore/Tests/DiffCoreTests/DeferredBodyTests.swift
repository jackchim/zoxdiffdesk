import Foundation
import Testing
@testable import DiffCore
import TestSupport

/// M2-06, design plan §6.2: past the size limit the parser keeps only hunk headers and counts,
/// and "load diff" parses the lines later to exactly what a full parse gives.
struct DeferredBodyTests {
    static let patch = """
    diff --git a/big.txt b/big.txt
    index 1111111..2222222 100644
    --- a/big.txt
    +++ b/big.txt
    @@ -1,3 +1,4 @@ section
     keep
    -old one
    +new one
    +new two
     keep too
    @@ -10,2 +11,2 @@
    -tail
    +tail changed
     last
    \\ No newline at end of file
    diff --git a/small.txt b/small.txt
    index 3333333..4444444 100644
    --- a/small.txt
    +++ b/small.txt
    @@ -1 +1 @@
    -a
    +b

    """

    static let limit = LargeFileLimit(changedLines: 3, patchBytes: 10_000)

    @Test func largeFileKeepsOnlyCounts() throws {
        var p = DiffStreamParser(deferringBodiesOver: Self.limit)
        var files = try p.feed(Array(Self.patch.utf8))
        files += try p.finish()
        let full = try DiffStreamParser.parse(Array(Self.patch.utf8)).files

        #expect(files.count == 2)
        let big = files[0]
        #expect(big.deferred == DeferredBody(additions: 3, deletions: 2, lineCount: 8))
        #expect(big.hunks.count == 2)
        #expect(big.hunks.allSatisfy { $0.lines.isEmpty })
        #expect(big.additions == full[0].additions && big.deletions == full[0].deletions)
        #expect(big.lineCount == full[0].lineCount)
        #expect(DiffDefaults.isLarge(big))
        #expect(files[1] == full[1])
        #expect(files[1].deferred == nil)

        #expect(try big.loadingDeferredLines() == full[0])
        #expect(try files[1].loadingDeferredLines() == files[1])
        #expect(DiffSerializer.serialize(DiffResult(files: files)) == DiffSerializer.serialize(DiffResult(files: full)))
    }

    @Test func deferredFileShowsTheLargeCardUntilLoaded() throws {
        var p = DiffStreamParser(deferringBodiesOver: Self.limit)
        var files = try p.feed(Array(Self.patch.utf8))
        files += try p.finish()
        let rows = DisplayRowBuilder(forceShow: [0, 1]).rows(for: files)
        #expect(rows.contains(.placeholder(file: 0, reason: .tooLarge(lines: 8))))
        files[0] = try files[0].loadingDeferredLines()
        let shown = DisplayRowBuilder(forceShow: [0, 1]).rows(for: files)
        #expect(!shown.contains { if case .placeholder(0, _) = $0 { true } else { false } })
    }

    @Test func truncatedLargeFileIsStillAnError() {
        let cut = Array(Self.patch.utf8.prefix(180))
        var p = DiffStreamParser(deferringBodiesOver: LargeFileLimit(changedLines: 1, patchBytes: 10_000))
        #expect(throws: DiffParseError.self) {
            _ = try p.feed(cut)
            _ = try p.finish()
        }
    }

    /// Every golden patch, deferred with a tiny limit, loads back to the full parse.
    @Test(arguments: GoldenTests.cases())
    func goldenPatchesLoadBack(_ name: String) throws {
        let bytes = Array(try Data(contentsOf: GoldenTests.dir.appendingPathComponent("\(name).zdiff")))
        let full = try DiffStreamParser.parse(bytes)
        var p = DiffStreamParser(deferringBodiesOver: LargeFileLimit(changedLines: 0, patchBytes: 0))
        var files = try p.feed(bytes)
        files += try p.finish()
        #expect(p.rawEntries == full.rawEntries)
        #expect(files.count == full.files.count)
        for (lazy, f) in zip(files, full.files) {
            #expect(lazy.additions == f.additions && lazy.deletions == f.deletions)
            #expect(try lazy.loadingDeferredLines() == f)
        }
    }
}
