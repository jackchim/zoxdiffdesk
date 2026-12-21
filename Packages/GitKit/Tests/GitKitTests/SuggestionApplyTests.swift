import DiffCore
import Foundation
import Testing
import TestSupport

/// 1.1-04 (US-18): every suggestion patch is one that `git apply` takes, and applying it gives
/// the file with the commented lines replaced.
@Suite(.timeLimit(.minutes(2)))
struct SuggestionApplyTests {
    struct Case: CustomStringConvertible {
        var file: String
        var range: ClosedRange<Int>
        var lines: [String]
        var expected: String
        var description: String { "\(file.debugDescription) \(range) \(lines)" }
    }

    static let cases: [Case] = [
        Case(file: "1\n2\n3\n4\n5\n6\n7\n8\n9\n", range: 4...5, lines: ["four", "five", "extra"],
             expected: "1\n2\n3\nfour\nfive\nextra\n6\n7\n8\n9\n"),
        Case(file: "a\nb\nc", range: 3...3, lines: ["C"], expected: "a\nb\nC"),
        Case(file: "a\nb\nc", range: 1...1, lines: ["A"], expected: "A\nb\nc"),
        Case(file: "a\nb\nc", range: 2...3, lines: [], expected: "a\n"),
        Case(file: "a\r\nb\r\nc\r\n", range: 2...2, lines: ["x", "y"], expected: "a\r\nx\r\ny\r\nc\r\n"),
        Case(file: "only\n", range: 1...1, lines: [], expected: ""),
        Case(file: "x\n\n\ny\n", range: 2...3, lines: ["mid"], expected: "x\nmid\ny\n"),
    ]

    @Test(arguments: cases)
    func gitApplyTakesThePatch(_ c: Case) throws {
        let repo = try TestRepo()
        let path = "dir/na me\tx.txt"
        try repo.write(path, c.file)
        try repo.commit("base")
        let patch = try #require(Suggestion.patch(path: GitPath(path), file: Array(c.file.utf8), range: c.range,
                                                  replacement: c.lines.map { Array($0.utf8) }))
        let patchFile = repo.url.deletingLastPathComponent().appendingPathComponent("s.patch")
        try Data(patch).write(to: patchFile)
        try repo.run(["apply", "--check", patchFile.path])
        try repo.run(["apply", patchFile.path])
        let after = try Data(contentsOf: repo.file(path))
        #expect(String(decoding: after, as: UTF8.self) == c.expected)
    }
}
