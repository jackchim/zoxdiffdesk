import AppKit
import DiffCore
import DiffUI
import Foundation
import GitKit
@testable import AppFeature
import SwiftUI
import Testing
import TestSupport

/// First-screen timings (M1-11, M1-12). The plan's budgets (300 ms and 500 ms) are for the
/// benchmark Mac; CI runners are shared and slower, so these tests print the measurement and
/// fail only far above the budget. The release numbers come from the benchmark machine.
///
/// Timings taken while other suites run in parallel measure the runner's load, not the app
/// (one run gave a 1650 ms median beside 233 ms alone), so CI's main test step sets
/// `ZDD_TIMINGS=alone` to leave them out and a later step runs this suite by itself.
@MainActor
@Suite(.serialized, .disabled(if: ProcessInfo.processInfo.environment["ZDD_TIMINGS"] == "alone",
                              "run by itself in a later CI step"))
struct FirstScreenTests {
    /// Draws the diff in an offscreen window and returns the table inside it.
    static func render(_ review: CommitReview) throws -> NSTableView {
        let host = NSHostingView(rootView: DiffTableView(source: review, version: review.version,
                                                         decorationsVersion: review.decorationsTick))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.display()
        guard let table = Self.find(NSTableView.self, in: host) else { throw TestFailure("no table") }
        table.layoutSubtreeIfNeeded()
        table.display()
        return table
    }

    static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let v = view as? T { return v }
        for s in view.subviews { if let v = find(type, in: s) { return v } }
        return nil
    }

    static func ms(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test func m1_11_fiveThousandLineCommitFirstScreen() async throws {
        let repo = try TestRepo()
        try repo.write("Sources/Small.swift", HighlightFixture.swift(lines: 20)); try repo.commit("Small start")
        try repo.write("Sources/Big.swift", HighlightFixture.swift(lines: 5000)); try repo.commit("Big change")
        try repo.write("README.md", "hi\n"); try repo.commit("Later")
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let big = try #require(launch.model.commits.first { $0.subject == "Big change" })

        var times: [Double] = []
        var table: NSTableView?
        for _ in 0..<3 {
            launch.model.selection = launch.model.commits.first?.oid
            let clock = ContinuousClock()
            let start = clock.now
            launch.model.selection = big.oid
            let review = try #require(launch.model.review)
            await review.loaded()
            table = try Self.render(review)
            times.append(Self.ms(clock.now - start))
            #expect(review.files.first.map { $0.additions + $0.deletions } ?? 0 >= 5000)
            #expect(table?.numberOfRows == review.rows.count)
        }
        let median = times.sorted()[1]
        print("M1-11 first screen of a 5000-line commit: \(times.map { String(format: "%.0f", $0) }) ms, median \(String(format: "%.0f", median)) ms (budget 300 ms on the benchmark Mac)")
        #expect(median < 1500)
    }

    @Test func m1_12_hundredThousandCommitsFirstScreen() async throws {
        let repo = try TestRepo()
        let count = 100_000
        var stream = ""
        stream.reserveCapacity(count * 160)
        for i in 1...count {
            let msg = "Commit \(i)\n"
            let content = "value \(i)\n"
            stream += "commit refs/heads/main\nmark :\(i)\ncommitter ZDD Test <test@example.invalid> \(1_600_000_000 + i) +0000\n"
            stream += "data \(msg.utf8.count)\n\(msg)"
            stream += "M 100644 inline f\(i % 50).txt\ndata \(content.utf8.count)\n\(content)\n"
        }
        let file = repo.url.deletingLastPathComponent().appendingPathComponent("import.fi")
        try Data(stream.utf8).write(to: file)
        let r = try BlockingProcess.run("/bin/sh", ["-c", "\"$0\" -C \"$1\" fast-import --quiet < \"$2\" && \"$0\" -C \"$1\" reset -q --hard main",
                                                    repo.git, repo.url.path, file.path],
                                        environment: ProcessInfo.processInfo.environment)
        #expect(r.status == 0, "\(String(decoding: r.stderr, as: UTF8.self))")

        // `git log --topo-order` must walk the whole history before it prints the first commit
        // unless the repository has a commit-graph file (git gc writes one in most clones), so
        // the first screen is measured both ways and git's own share is printed.
        let clock = ContinuousClock()
        var launch = try Launch(env: try AppEnvironment())
        for graph in [false, true] {
            if graph {
                _ = try repo.run(["commit-graph", "write", "--reachable"])
                launch = try Launch(env: try AppEnvironment())
            }
            let logStart = clock.now
            _ = try repo.run(["log", "-z", "--format=%H", "--topo-order", "--max-count=\(RepositoryModel.pageSize)", "HEAD", "--"])
            let gitMS = Self.ms(clock.now - logStart)

            let start = clock.now
            let review = try await launch.open(repo.url)
            let table = try FirstScreenTests.render(review)
            let elapsed = Self.ms(clock.now - start)
            let label = graph ? "with commit-graph" : "without commit-graph"
            print("M1-12 first screen of a \(count)-commit repository \(label): \(String(format: "%.0f", elapsed)) ms, "
                  + "git log by itself \(String(format: "%.0f", gitMS)) ms (budget 500 ms on the benchmark Mac)")
            #expect(launch.model.commits.count == RepositoryModel.pageSize)
            #expect(launch.model.commits.first?.subject == "Commit \(count)")
            #expect(table.numberOfRows == review.rows.count)
            #expect(elapsed < 3000)
        }

        await launch.model.loadMore()
        #expect(launch.model.commits.count == 2 * RepositoryModel.pageSize)
        #expect(launch.model.commits.last?.subject == "Commit \(count - 2 * RepositoryModel.pageSize + 1)")
    }
}

/// Swift source for timing tests.
enum HighlightFixture {
    static func swift(lines: Int) -> String {
        var out = ""
        for i in 0..<lines {
            switch i % 5 {
            case 0: out += "func f\(i)(_ x: Int) -> Int {\n"
            case 1: out += "    let y = x * \(i) // value\n"
            case 2: out += "    if y > \(i) { return y - 1 }\n"
            case 3: out += "    return \"text \(i)\".count + y\n"
            default: out += "}\n"
            }
        }
        return out
    }
}
