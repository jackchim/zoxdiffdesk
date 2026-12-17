import Foundation
import Testing
@testable import DiffCore
import TestSupport

/// M0-03: every golden patch parses to the snapshot written by the independent Python reader,
/// for any chunking of the input, and re-serializes to git's exact bytes.
struct GoldenTests {
    static let dir = TestRepo.packageRoot().appendingPathComponent("Tests/Fixtures/golden")

    static func cases() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".zdiff") }.map { String($0.dropLast(6)) }.sorted()
    }

    func load(_ name: String) throws -> ([UInt8], DiffSnapshot) {
        let patch = try Data(contentsOf: Self.dir.appendingPathComponent("\(name).zdiff"))
        let json = try Data(contentsOf: Self.dir.appendingPathComponent("\(name).json"))
        return (Array(patch), try JSONDecoder().decode(DiffSnapshot.self, from: json))
    }

    @Test func corpusHasAtLeastTwentyCases() {
        #expect(Self.cases().count >= 20)
    }

    @Test(arguments: cases())
    func matchesReferenceSnapshot(_ name: String) throws {
        let (bytes, expected) = try load(name)
        let result = try DiffStreamParser.parse(bytes)
        #expect(DiffSnapshot(result) == expected)
    }

    @Test(arguments: cases())
    func chunkingDoesNotMatter(_ name: String) throws {
        let (bytes, expected) = try load(name)
        for size in [1, 2, 7, 64] {
            var p = DiffStreamParser()
            var files: [FileDiff] = []
            var i = 0
            while i < bytes.count {
                files += try p.feed(bytes[i..<min(i + size, bytes.count)])
                i += size
            }
            files += try p.finish()
            #expect(DiffSnapshot(DiffResult(rawEntries: p.rawEntries, files: files)) == expected, "chunk size \(size)")
        }
    }

    @Test(arguments: cases())
    func roundTripsToGitBytes(_ name: String) throws {
        let (bytes, _) = try load(name)
        let result = try DiffStreamParser.parse(bytes)
        #expect(DiffSerializer.serialize(result) == bytes)
    }
}
