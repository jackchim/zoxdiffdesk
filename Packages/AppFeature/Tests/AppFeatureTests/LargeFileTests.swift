import DiffCore
import Foundation
import GitKit
@testable import AppFeature
import Testing
import TestSupport

/// M2-06 and US-17: a commit with a 50 MB text file, a PNG, lock files and generated files.
/// Acceptance: it opens without stalling the window and uses less than 400 MB; the big file
/// and the PNG show cards, generated files are folded, and "load diff" shows the big file.
///
/// Peak memory is read from `getrusage`, so this suite runs in a process of its own in CI
/// (`ZDD_TIMINGS=alone` leaves it out of the parallel run).
@MainActor
@Suite(.serialized, .disabled(if: ProcessInfo.processInfo.environment["ZDD_TIMINGS"] == "alone",
                              "run by itself in a later CI step"))
struct LargeFileTests {
    /// The highest resident memory of this process so far, in MB (macOS reports bytes).
    static func peakMB() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_maxrss) / 1_048_576
    }

    static func ms(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test func fiftyMegabyteCommitOpensWithCards() async throws {
        let repo = try TestRepo()
        try repo.write("README.md", "start\n"); try repo.commit("Start")

        // Written 1 MB at a time, so the test itself does not raise the peak it measures.
        let line = Array("0123456789 abcdefghijklmnopqrstuvwxyz 0123456789\n".utf8)   // 50 bytes
        let block = Data((0..<20_971).flatMap { _ in line })                           // ~1 MB
        let bigURL = try repo.write("data/big.txt", data: Data())
        let handle = try FileHandle(forWritingTo: bigURL)
        for _ in 0..<50 { try handle.write(contentsOf: block) }
        try handle.write(contentsOf: Data((0..<(1_048_576 - 50 * 20_971)).flatMap { _ in line }))
        try handle.close()
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D])
        png.append(Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
        try repo.write("assets/logo.png", data: png)
        try repo.write(".gitattributes", "gen/** linguist-generated\nCargo.lock -linguist-generated\n")
        try repo.write("web/package-lock.json", "{\n  \"lockfileVersion\": 3\n}\n")
        try repo.write("gen/api.c", "int api(void) { return 1; }\n")
        try repo.write("Cargo.lock", "version = 3\n")
        try repo.write("src/main.c", "int main(void) { return 0; }\n")
        try repo.commit("Big drop")
        try repo.write("README.md", "later\n"); try repo.commit("Later")

        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let before = Self.peakMB()

        // A main-actor ticker measures the longest stall while the commit opens.
        let ticker = Task { @MainActor () -> Duration in
            let clock = ContinuousClock()
            var worst = Duration.zero
            while !Task.isCancelled {
                let t = clock.now
                try? await Task.sleep(for: .milliseconds(10))
                worst = max(worst, clock.now - t - .milliseconds(10))
            }
            return worst
        }
        let clock = ContinuousClock()
        let start = clock.now
        let review = try await launch.select("Big drop")
        let opened = Self.ms(clock.now - start)
        ticker.cancel()
        let stall = Self.ms(await ticker.value)
        let peak = Self.peakMB()
        print("M2-06 50 MB commit: opened in \(Int(opened)) ms, longest main-thread stall \(Int(stall)) ms, "
              + "peak memory \(Int(peak)) MB (\(Int(peak - before)) MB more than before opening; limit 400 MB)")

        func index(_ path: String) throws -> Int { try #require(review.fileIndex(path: path, side: .new)) }
        func reason(_ path: String) throws -> Placeholder? {
            let f = try index(path)
            for row in review.diffRows { if case .placeholder(f, let r) = row { return r } }
            return nil
        }
        #expect(try reason("data/big.txt") == .tooLarge(lines: 1_048_576))
        #expect(try reason("assets/logo.png") == .binary)
        #expect(try reason("web/package-lock.json") == .collapsed)
        #expect(try reason("gen/api.c") == .collapsed)
        #expect(try reason("Cargo.lock") == nil)
        #expect(try reason("src/main.c") == nil)
        #expect(review.header(file: try index("gen/api.c")).isGenerated)
        #expect(review.header(file: try index("web/package-lock.json")).isGenerated)
        #expect(!review.header(file: try index("Cargo.lock")).isGenerated)
        #expect(!review.header(file: try index("src/main.c")).isGenerated)

        #expect(peak < 400)
        #expect(stall < 1000)

        // "Load diff" shows every line.
        let loadStart = clock.now
        await review.handle(.showLarge(file: try index("data/big.txt")))
        print("M2-06 loading the 50 MB diff: \(Int(Self.ms(clock.now - loadStart))) ms, \(review.diffRows.count) rows, "
              + "peak memory \(Int(Self.peakMB())) MB")
        #expect(try reason("data/big.txt") == nil)
        #expect(review.diffRows.count > 1_048_576)
    }
}
