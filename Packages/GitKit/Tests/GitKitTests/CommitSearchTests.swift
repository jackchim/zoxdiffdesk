import DiffCore
import Foundation
import GitKit
import Testing

/// M2-12: local commit search.
struct CommitSearchTests {
    static func commit(_ n: Int, subject: String, body: String = "", author: String = "Ann Lee",
                       email: String = "ann@example.com") -> Commit {
        let digits = String(n, radix: 16)
        let hex = String(repeating: "0", count: 40 - digits.count) + digits
        let oid = ObjectID(hex: hex)!
        let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(n))
        return Commit(oid: oid, parents: [], authorName: author, authorEmail: email, authorDate: date,
                      committerName: author, committerDate: date, subject: subject, body: body)
    }

    @Test func testFindsWordsInMessageAuthorAndObjectName() {
        let commits = [
            Self.commit(0xabc1, subject: "Fix the parser", body: "Handles CRLF."),
            Self.commit(0xabc2, subject: "Add export", author: "Bo Chen", email: "bo@example.org"),
            Self.commit(0xdef3, subject: "修复 导出 的问题", author: "李雷"),
        ]
        let search = CommitSearch(commits)
        #expect(search.matches(.init("parser")) == [0])
        #expect(search.matches(.init("PARSER crlf")) == [0])      // every word, any case
        #expect(search.matches(.init("parser export")) == [])
        #expect(search.matches(.init("bo@example")) == [1])
        #expect(search.matches(.init("chen")) == [1])
        #expect(search.matches(.init("导出")) == [2])
        #expect(search.matches(.init("李雷")) == [2])
        #expect(search.matches(.init("000def3")) == [2])           // object name
        #expect(search.matches(.init("ann")) == [0, 2])
        #expect(search.matches(.init("  ")) == [0, 1, 2])          // nothing typed lists everything
        #expect(search.matches(.init("zzz")) == [])
    }

    @Test func testAppendKeepsListOrder() {
        var search = CommitSearch([Self.commit(1, subject: "one")])
        search.append([Self.commit(2, subject: "two"), Self.commit(3, subject: "one more")])
        #expect(search.count == 3)
        #expect(search.matches(.init("one")) == [0, 2])
        search.removeAll()
        #expect(search.count == 0)
        #expect(search.matches(.init("one")) == [])
    }

    /// A word that only spans the end of one commit and the start of the next does not match.
    @Test func testWordsDoNotSpanCommits() {
        let search = CommitSearch([Self.commit(1, subject: "ab"), Self.commit(2, subject: "cd")])
        #expect(search.matches(.init("bc")) == [])
        #expect(search.matches(.init("cd")) == [1])
    }

    /// Plan target: filtering 100 000 commits takes under 100 ms. CI fails only past twice that.
    /// Beside the other suites it measured the runner's load (245 ms once on macOS 26), so CI
    /// runs it alone, as it does the other timing tests.
    @Test(.disabled(if: ProcessInfo.processInfo.environment["ZDD_TIMINGS"] == "alone", "run by itself in a later CI step"))
    func testHundredThousandCommitsFilterQuickly() {
        let commits = (0..<100_000).map {
            Self.commit($0, subject: "Change number \($0) in module \($0 % 97)",
                        body: "Longer description of change \($0).", author: $0 % 10 == 0 ? "Grace Hopper" : "Ann Lee")
        }
        let search = CommitSearch(commits)
        let clock = ContinuousClock()
        var hits: [Int] = []
        let elapsed = clock.measure { hits = search.matches(.init("grace module 42")) }
        print("M2-12: filtered 100 000 commits in \(elapsed)")
        let expected = commits.indices.filter { i in
            let c = commits[i]
            let key = [c.subject, c.body, c.authorName, c.authorEmail, c.oid.hex].joined(separator: "\n").lowercased()
            return ["grace", "module", "42"].allSatisfy { key.contains($0) }
        }
        #expect(hits == expected)
        #expect(!hits.isEmpty)
        #expect(elapsed < .milliseconds(200))
    }
}
