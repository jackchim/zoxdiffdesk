import Foundation
import Testing
@testable import DiffCore

/// M2-20, the short version that runs with every test run: damaged copies of the golden
/// patches never crash the parser, parse the same in any chunking, and what parses
/// re-serialises stably. The long libFuzzer run is ci/fuzz.sh.
struct MutatedPatchTests {
    /// SplitMix64, so every run makes the same damage.
    struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ upper: Int) -> Int { upper <= 0 ? 0 : Int(next() % UInt64(upper)) }
    }

    enum Outcome: Equatable {
        case parsed(DiffResult)
        case failed(String)
    }

    static func parse(_ bytes: [UInt8], chunk: Int?) -> Outcome {
        do {
            guard let chunk else { return .parsed(try DiffStreamParser.parse(bytes)) }
            var p = DiffStreamParser()
            var files: [FileDiff] = []
            var i = 0
            while i < bytes.count {
                let end = min(bytes.count, i + chunk)
                files += try p.feed(bytes[i..<end])
                i = end
            }
            files += try p.finish()
            return .parsed(DiffResult(rawEntries: p.rawEntries, files: files))
        } catch {
            return .failed("\(error)")
        }
    }

    static func damage(_ bytes: [UInt8], _ r: inout Random) -> [UInt8] {
        var b = bytes
        for _ in 0..<(1 + r.int(4)) {
            let i = r.int(b.count + 1)
            switch r.int(6) {
            case 0 where i < b.count: b[i] = UInt8(truncatingIfNeeded: r.next())
            case 1 where i < b.count: b.remove(at: i)
            case 2: b.insert([0x00, 0x0A, 0x2B, 0x2D, 0x20, 0x40, 0x5C][r.int(7)], at: i)
            case 3: b.removeSubrange(i..<b.count)
            case 4 where i < b.count:
                // Repeat a slice, as a duplicated line or header would.
                let end = min(b.count, i + 1 + r.int(80))
                b.insert(contentsOf: b[i..<end], at: i)
            default:
                // Change a digit, which is what hunk headers and modes are made of.
                if let d = b.indices.dropFirst(i).first(where: { (0x30...0x39).contains(b[$0]) }) {
                    b[d] = 0x30 + UInt8(r.int(10))
                }
            }
        }
        return b
    }

    /// Found by the fuzzer (M2-20): a hunk header with a 30-digit line count overflowed.
    @Test func hugeHunkNumbersAreRejected() {
        let zero = String(repeating: "0", count: 40)
        let text = ":100644 100644 \(zero) \(zero) M\0f\0diff --git a/f b/f\nindex 0000000..0000000 100644\n"
            + "--- a/f\n+++ b/f\n@@ -1 +1\(String(repeating: "2", count: 30)) @@\n+x\n"
        #expect(throws: DiffParseError.self) { _ = try DiffStreamParser.parse(Array(text.utf8)) }
        let limit = "@@ -1 +1,2147483647 @@"
        #expect(throws: Never.self) { _ = try DiffStreamParser.parseHunkHeader(Array(limit.utf8)[...], base: 0) }
        #expect(throws: DiffParseError.self) { _ = try DiffStreamParser.parseHunkHeader(Array("@@ -1 +1,2147483648 @@".utf8)[...], base: 0) }
    }

    /// Found by the fuzzer (M2-20): a status field of non-ASCII bytes was accepted and came out
    /// of the serialiser as different bytes.
    @Test func nonASCIIRawRecordsAreRejected() {
        func record(status: [UInt8]) -> [UInt8] {
            let zero: [UInt8] = Array(String(repeating: "0", count: 40).utf8)
            var out: [UInt8] = Array(":100644 100644 ".utf8)
            out += zero
            out.append(0x20)
            out += zero
            out.append(0x20)
            out += status
            out += [0, 0x66, 0, 0]   // NUL, path "f", NUL, end of the summary
            return out
        }
        #expect(throws: DiffParseError.self) { _ = try DiffStreamParser.parse(record(status: [0xC5, 0x4D, 0xFF])) }
        #expect(throws: DiffParseError.self) { _ = try DiffStreamParser.parse(record(status: Array("m".utf8))) }
        #expect(throws: DiffParseError.self) { _ = try DiffStreamParser.parse(record(status: Array("R1x".utf8))) }
        #expect(throws: Never.self) { _ = try DiffStreamParser.parse(record(status: Array("A".utf8))) }
    }

    @Test func damagedPatchesAreHandled() throws {
        let patches = try GoldenTests.cases().map { name in
            Array(try Data(contentsOf: GoldenTests.dir.appendingPathComponent("\(name).zdiff")))
        }
        #expect(!patches.isEmpty)
        var r = Random(state: 0x5A44_4420_4D32_2D32)
        var parsed = 0, failed = 0
        for _ in 0..<3000 {
            let input = Self.damage(patches[r.int(patches.count)], &r)
            let whole = Self.parse(input, chunk: nil)
            let chunk = 1 + r.int(64)
            #expect(Self.parse(input, chunk: chunk) == whole, "chunk size \(chunk)")
            guard case .parsed(let result) = whole else { failed += 1; continue }
            parsed += 1
            let once = DiffSerializer.serialize(result)
            guard case .parsed(let again) = Self.parse(once, chunk: nil) else {
                Issue.record("serialised output does not parse")
                continue
            }
            #expect(DiffSerializer.serialize(again) == once)
            for file in result.files {
                for hunk in file.hunks {
                    _ = SplitAligner.rows(hunk)
                    _ = WordDiff.emphasis(for: hunk, in: file)
                }
            }
        }
        print("M2-20 damaged patches: \(parsed) parsed, \(failed) rejected with an error")
    }
}
