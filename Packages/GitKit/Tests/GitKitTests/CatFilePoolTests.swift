import Foundation
import Testing
@testable import GitKit
import TestSupport

/// M1-06: the `cat-file --batch` pool returns exactly what `git cat-file blob` returns.
@Suite(.timeLimit(.minutes(3)))
struct CatFilePoolTests {
    static func blobs(_ b: CLIGitBackend) async throws -> [ObjectID] {
        let out = try await b.runner.run(["rev-list", "--objects", "--all", "--filter=object:type=blob"])
        // The filter drops trees but still lists commits, which have no path after the oid.
        return String(decoding: out, as: UTF8.self).split(separator: "\n")
            .filter { $0.contains(" ") }
            .compactMap { ObjectID(hex: $0.prefix(while: { $0 != " " })) }
    }

    @Test func matchesCatFileBlob() async throws {
        let repo = try TestRepo()
        try repo.write("empty", "")
        try repo.write("bin", data: Data((0..<4096).map { UInt8($0 % 256) }))
        try repo.write("big.txt", lines: 1...50_000)          // > one 64 KiB pipe read
        try repo.write("no-newline", "tail")
        try repo.write("utf8/中文.md", "# 标题\n")
        try repo.commit("blobs")
        let plain = try await backend(repo)
        let pooled = CLIGitBackend(runner: plain.runner, blobPool: CatFilePool(runner: plain.runner, size: 2))
        let oids = try await Self.blobs(plain)
        #expect(oids.count == 5)
        for oid in oids {
            #expect(try await pooled.blob(oid) == plain.blob(oid), "\(oid)")
        }
    }

    @Test func missingAndNonBlobObjects() async throws {
        let repo = try TestRepo()
        try repo.write("a", "a\n"); try repo.commit("a")
        let b = try await backend(repo)
        let pool = CatFilePool(runner: b.runner, size: 1)
        let missing = try #require(ObjectID(hex: String(repeating: "ab", count: 20)))
        await #expect(throws: GitError.self) { try await pool.blob(missing) }
        do { _ = try await pool.blob(missing) } catch GitError.missingObject {} catch { Issue.record("\(error)") }
        // A commit is not a blob; the process stays usable afterwards.
        let head = try await b.resolve("HEAD")
        await #expect(throws: GitError.self) { try await pool.blob(head) }
        let a = try #require(try await Self.blobs(b).first)
        #expect(try await pool.blob(a) == Data("a\n".utf8))
        #expect(pool.liveCount == 1)
    }

    @Test func concurrentReadsAndRecovery() async throws {
        let repo = try TestRepo()
        for i in 0..<50 { try repo.write("f\(i).txt", "file \(i)\n") }
        try repo.commit("files")
        let b = try await backend(repo)
        let pool = CatFilePool(runner: b.runner, size: 3)
        let oids = try await Self.blobs(b)
        try await withThrowingTaskGroup(of: Void.self) { g in
            for oid in oids {
                g.addTask {
                    let d = try await pool.blob(oid)
                    #expect(String(decoding: d, as: UTF8.self).hasPrefix("file "))
                }
            }
            try await g.waitForAll()
        }
        // A closed pool refuses reads; a new pool starts fresh processes.
        pool.close()
        await #expect(throws: GitError.self) { try await pool.blob(oids[0]) }
        let fresh = CatFilePool(runner: b.runner, size: 1)
        #expect(try await fresh.blob(oids[0]).count > 0)
    }

    /// Acceptance: 10,000 consecutive reads average under 0.5 ms each. CI machines are noisy, so
    /// the test fails only above 2 ms and prints the measured average for the report.
    @Test func tenThousandReads() async throws {
        let repo = try TestRepo()
        for i in 0..<200 { try repo.write("src/f\(i).swift", lines: 1...((i % 40) + 1)) }
        try repo.commit("many")
        let b = try await backend(repo)
        let pool = CatFilePool(runner: b.runner, size: 1)
        let oids = try await Self.blobs(b)
        _ = try await pool.blob(oids[0])   // start the process outside the timing
        let clock = ContinuousClock()
        var bytes = 0
        let elapsed = try await clock.measure {
            for i in 0..<10_000 { bytes += try await pool.blob(oids[i % oids.count]).count }
        }
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        let avg = ms / 10_000
        print("CATFILE-BENCH reads=10000 total_ms=\(Int(ms)) avg_ms=\(String(format: "%.4f", avg)) bytes=\(bytes)")
        #expect(avg < 2.0)
    }
}
