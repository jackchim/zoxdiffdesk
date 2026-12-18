import DiffCore
import Foundation
import GitKit

// zdd-bench repo — DiffCore and GitKit timings on one benchmark repository (M2-07, M2-26).
//
//   zdd-bench repo --repo <path> --name <label> [--runs 10] [--json <file>] [--worktree]
//
// Design plan §8 "重复与统计": each metric is measured once to warm up, then `runs` times.
// Runs taken while the machine is not thermally nominal are dropped. The report gives the
// median, p95 and coefficient of variation; a metric whose CV is above 5% is measured again
// once, and is marked unstable if it still is. Whether a median regressed is decided later
// by ci/bench-gate.py against earlier reports.
//
// Metrics:
//   log_first_page  the first 200 commits of HEAD (the commit list's first page)
//   log_all         up to 10,000 commits of HEAD
//   diff_20         the 20 newest commits: streamed diff, then unified and split rows
//
// A metric whose work depends on which commits it reads (diff_20) carries a workload
// fingerprint of those commits, so the gate compares it only with runs that read the same
// commits; a change to the commit list's order then starts a new baseline instead of
// reading as a regression.
//   worktree        unstaged changes of the working tree (only with --worktree)

struct RepoMetric: Codable {
    var metric: String
    var medianMs: Double
    var p95Ms: Double
    var cv: Double
    var runs: Int
    var dropped: Int
    var unstable: Bool
    /// Fingerprint of the commits the metric read, when that can differ between runs.
    var workload: String? = nil
}

struct RepoReport: Codable {
    var name: String
    var date: String
    var host: String
    var os: String
    var git: String
    var commitsMeasured: Int
    var metrics: [RepoMetric]
}

enum RepoBench {
    static func usage() -> Never {
        FileHandle.standardError.write(Data("usage: zdd-bench repo --repo <path> --name <label> [--runs N] [--json FILE] [--worktree]\n".utf8))
        exit(2)
    }

    static func run(_ arguments: ArraySlice<String>) async -> Bool {
        var args = arguments
        var repo: String?, name: String?, runs = 10, jsonPath: String?, worktree = false
        while let a = args.popFirst() {
            switch a {
            case "--repo": repo = args.popFirst()
            case "--name": name = args.popFirst()
            case "--runs": runs = max(3, args.popFirst().flatMap(Int.init) ?? runs)
            case "--json": jsonPath = args.popFirst()
            case "--worktree": worktree = true
            default: usage()
            }
        }
        guard let repo, let name else { usage() }
        do {
            let git = try await GitLocator().locate()
            let backend = CLIGitBackend(git: git, repo: URL(fileURLWithPath: repo))
            var options = DiffOptions()
            options.deferLargeBodies = true
            let recent = try await backend.log(["HEAD"], paths: [], skip: 0, limit: 20)

            var metrics: [RepoMetric] = []
            metrics.append(try await measure("log_first_page", runs: runs) {
                _ = try await backend.log(["HEAD"], paths: [], skip: 0, limit: 200)
            })
            metrics.append(try await measure("log_all", runs: runs) {
                _ = try await backend.log(["HEAD"], paths: [], skip: 0, limit: 10_000)
            })
            var diffs = try await measure("diff_20", runs: runs) {
                for c in recent {
                    var files: [FileDiff] = []
                    for try await f in backend.diff(from: c.parents.first, to: c.oid, options: options) { files.append(f) }
                    _ = DisplayRowBuilder(layout: .unified).rows(for: files)
                    _ = DisplayRowBuilder(layout: .split).rows(for: files)
                }
            }
            diffs.workload = fingerprint(recent.map(\.oid.hex))
            metrics.append(diffs)
            if worktree {
                metrics.append(try await measure("worktree", runs: runs) {
                    for try await _ in backend.worktreeDiff(staged: false, options: options) {}
                })
            }
            let report = RepoReport(name: name, date: ISO8601DateFormatter().string(from: Date()),
                                    host: hostDescription(), os: ProcessInfo.processInfo.operatingSystemVersionString,
                                    git: "\(git.version)", commitsMeasured: recent.count, metrics: metrics)
            for m in metrics {
                func f(_ x: Double, _ digits: Int = 2) -> String { String(format: "%.\(digits)f", x) }
                print("REPO-BENCH \(name) \(m.metric) median_ms=\(f(m.medianMs)) p95_ms=\(f(m.p95Ms)) "
                    + "cv=\(f(m.cv, 3)) runs=\(m.runs) dropped=\(m.dropped)\(m.unstable ? " UNSTABLE" : "")"
                    + (m.workload.map { " workload=\($0)" } ?? ""))
            }
            if let jsonPath {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.keyEncodingStrategy = .convertToSnakeCase
                try encoder.encode(report).write(to: URL(fileURLWithPath: jsonPath))
            }
            return !recent.isEmpty
        } catch {
            FileHandle.standardError.write(Data("zdd-bench repo \(name): \(error)\n".utf8))
            return false
        }
    }

    /// One warm-up, then `runs` timed runs; measured again once if the CV is above 5%.
    static func measure(_ metric: String, runs: Int, _ body: () async throws -> Void) async throws -> RepoMetric {
        var result = try await sample(metric, runs: runs, body)
        if result.cv > 0.05 {
            let again = try await sample(metric, runs: runs, body)
            result = again
            result.unstable = again.cv > 0.05
        }
        return result
    }

    static func sample(_ metric: String, runs: Int, _ body: () async throws -> Void) async throws -> RepoMetric {
        try await body()
        let clock = ContinuousClock()
        var times: [Double] = []
        var dropped = 0
        for _ in 0..<runs {
            let start = clock.now
            try await body()
            let elapsed = clock.now - start
            if thermallyNominal() {
                let c = elapsed.components
                times.append(Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15)
            } else {
                dropped += 1
            }
        }
        guard !times.isEmpty else {
            return RepoMetric(metric: metric, medianMs: 0, p95Ms: 0, cv: 1, runs: 0, dropped: dropped, unstable: true)
        }
        let sorted = times.sorted()
        let median = sorted.count % 2 == 1 ? sorted[sorted.count / 2]
            : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        let p95 = sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.95).rounded(.up)) - 1)]
        let mean = times.reduce(0, +) / Double(times.count)
        let variance = times.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(times.count)
        let cv = mean > 0 ? variance.squareRoot() / mean : 0
        return RepoMetric(metric: metric, medianMs: median, p95Ms: p95, cv: cv, runs: times.count,
                          dropped: dropped, unstable: false)
    }

    /// FNV-1a 64-bit hash of `ids` in order, as 16 hex digits: stable across runs and machines,
    /// and enough to tell two commit lists apart.
    static func fingerprint(_ ids: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in ids.joined(separator: "\n").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// Runs on a hot Mac are dropped (design plan §8 "环境要求"); Linux has no such state.
    static func thermallyNominal() -> Bool {
        #if os(macOS)
        return ProcessInfo.processInfo.thermalState == .nominal
        #else
        return true
        #endif
    }

    /// The machine model and core count, so reports from different machines aren't mixed up.
    static func hostDescription() -> String {
        var model = "unknown"
        #if os(macOS)
        var size = 0
        if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 {
                model = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        #endif
        return "\(model), \(ProcessInfo.processInfo.activeProcessorCount) cores, "
            + "\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB"
    }
}
