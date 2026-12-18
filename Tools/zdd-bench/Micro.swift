import DiffCore
import Foundation
import Highlight

// zdd-bench micro — release-build timings with targets from the M1 plan:
//   M1-05  building 10,000 display rows   < 5 ms  (CI fails above 10 ms)
//   M1-07  highlighting a 5,000-line file  < 80 ms  (cold, no cache; CI fails above 160 ms)
//   M1-08  word diff for 5,000 line pairs   (reported)
// Each figure is the median of 21 runs after one warm-up.
//
// Design plan §8: whether a target is met is judged on the two benchmark Macs, and CI only
// catches regressions. A shared CI runner swings by 50% between runs (highlighting has read
// 53 to 81 ms on the same code), so the step prints each target and whether it was met, and
// fails only above twice the target, which a real regression crosses.
enum Micro {
    static func median(_ body: () -> Void) -> Duration {
        body()
        var times: [Duration] = []
        let clock = ContinuousClock()
        for _ in 0..<21 { times.append(clock.measure(body)) }
        return times.sorted()[times.count / 2]
    }

    static func ms(_ d: Duration) -> String {
        let c = d.components
        return String(format: "%.3f", Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15)
    }

    static func run() async -> Bool {
        var text = "diff --git a/big b/big\n--- a/big\n+++ b/big\n@@ -1,5000 +1,5000 @@\n"
        for i in 0..<5000 { text += "-    let value\(i) = compute(alpha, beta, \(i))\n+    let value\(i) = compute(alpha, gamma, \(i + 1))\n" }
        guard let files = try? DiffStreamParser.parse(Array(text.utf8)).files else { print("MICRO parse failed"); return false }

        var rows: [DisplayRow] = []
        let unified = median { rows = DisplayRowBuilder(layout: .unified).rows(for: files) }
        let unifiedCount = rows.count
        let split = median { rows = DisplayRowBuilder(layout: .split).rows(for: files) }
        var emphasised = 0
        let words = median { emphasised = WordDiff.emphasis(for: files[0].hunks[0], in: files[0]).count }

        // Highlighting: a fresh actor's parser and query are warmed once, then every run
        // parses and queries the whole file again (no result cache key).
        let source = Array(HighlightSample.swift(lines: 5000).utf8)
        let highlighter = Highlighter()
        _ = try? await highlighter.highlight(source, grammar: "swift")
        var highlightTimes: [Duration] = []
        var highlightedLines = 0
        let clock = ContinuousClock()
        for _ in 0..<21 {
            let start = clock.now
            highlightedLines = (try? await highlighter.highlight(source, grammar: "swift"))?.lineCount ?? 0
            highlightTimes.append(clock.now - start)
        }
        let sorted = highlightTimes.sorted()
        let highlight = sorted[10]
        let p95 = sorted[19]
        let phases = await highlighter.lastPhases
        func met(_ d: Duration, _ target: Int) -> String { d < .milliseconds(target) ? "yes" : "no" }

        print("MICRO-BENCH rows_unified=\(unifiedCount) unified_ms=\(ms(unified)) split_ms=\(ms(split)) target_ms=5 target_met=\(met(max(unified, split), 5))")
        print("MICRO-BENCH word_pairs=5000 emphasised_lines=\(emphasised) word_ms=\(ms(words))")
        print("MICRO-BENCH highlight_lines=\(highlightedLines) bytes=\(source.count) highlight_ms=\(ms(highlight)) p95_ms=\(ms(p95)) target_ms=80 target_met=\(met(highlight, 80)) (last run: parse_ms=\(ms(phases.parse)) query_ms=\(ms(phases.query)) paint_ms=\(ms(phases.paint)) captures=\(phases.captures))")
        let ok = unified < .milliseconds(10) && split < .milliseconds(10) && emphasised == 10_000
            && highlight < .milliseconds(160) && highlightedLines >= 5000
        if !ok { print("MICRO-BENCH FAILED") }
        return ok
    }
}
