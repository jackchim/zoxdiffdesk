import Foundation
import Testing
@testable import DiffCore

/// Deterministic generator so property-test failures reproduce.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// M1-08: word-level diff.
@Suite struct WordDiffTests {
    func emph(_ a: String, _ b: String) -> ([String], [String]) {
        let o = Array(a.utf8), n = Array(b.utf8)
        let p = WordDiff.compare(o, n)
        return (p.old.map { String(decoding: o[$0], as: UTF8.self) }, p.new.map { String(decoding: n[$0], as: UTF8.self) })
    }

    @Test func examples() {
        #expect(emph("let x = 1;", "let x = 2;") == (["1"], ["2"]))
        #expect(emph("return foo(bar, baz)", "return foo(bar, qux, baz)") == ([], ["qux, "]))
        #expect(emph("same", "same") == ([], []))
        #expect(emph("你好世界和平", "你好地球和平") == (["世界"], ["地球"]))
        // Entirely different lines get no emphasis: the line colour says it all.
        #expect(emph("alpha beta gamma", "one two three") == ([], []))
        // Over the length limit.
        let long = String(repeating: "a ", count: 600)
        #expect(emph(long + "x", long + "y") == ([], []))
    }

    @Test func shortIslandsFoldIntoTheChange() {
        // " b " between two longer changes is folded, so one range per side.
        let (o, n) = emph("keep alpha b gamma keep keep keep keep", "keep xray b yolo keep keep keep keep")
        #expect(o == ["alpha b gamma"] && n == ["xray b yolo"])
        // A long unchanged stretch between two small changes stays unemphasised.
        let (o2, n2) = emph("set a then do the long middle part then b", "set c then do the long middle part then d")
        #expect(o2 == ["a", "b"] && n2 == ["c", "d"])
    }

    @Test func tokenizer() {
        let s = Array("foo_1  bar(é,中)\t".utf8)
        let t = WordDiff.tokenize(s).map { String(decoding: s[$0], as: UTF8.self) }
        #expect(t == ["foo_1", "  ", "bar", "(", "é", ",", "中", ")", "\t"])
        // Invalid UTF-8 never makes a token run past the end.
        #expect(WordDiff.tokenize([0xE4, 0xB8]).count == 2)
    }

    @Test func myersIsMinimal() {
        var rng = SplitMix64(seed: 1)
        for _ in 0..<400 {
            let a = (0..<Int.random(in: 0...12, using: &rng)).map { _ in Int.random(in: 0...3, using: &rng) }
            let b = (0..<Int.random(in: 0...12, using: &rng)).map { _ in Int.random(in: 0...3, using: &rng) }
            let ops = WordDiff.myers(a, b)!
            let edits = ops.reduce(0) { $0 + ($1.kind == .equal ? 0 : $1.a.count + $1.b.count) }
            #expect(edits == a.count + b.count - 2 * lcs(a, b), "\(a) \(b)")
            // Replaying the script rebuilds b from a.
            var out: [Int] = []
            for op in ops {
                switch op.kind {
                case .equal: #expect(Array(a[op.a]) == Array(b[op.b])); out += b[op.b]
                case .insert: out += b[op.b]
                case .delete: break
                }
            }
            #expect(out == b)
        }
    }

    func lcs(_ a: [Int], _ b: [Int]) -> Int {
        var dp = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        return dp[0][0]
    }

    /// For random edits of random lines: ranges are sorted, disjoint, in bounds and on character
    /// boundaries, and what is left unemphasised is the same text on both sides.
    @Test func properties() {
        var rng = SplitMix64(seed: 42)
        let vocab = ["let", "x", "=", "foo", "bar", "(", ")", ",", " ", "  ", "1", "2", "名前", "é", ";", "return"]
        var withEmphasis = 0
        for _ in 0..<2000 {
            let words = (0..<Int.random(in: 1...30, using: &rng)).map { _ in vocab.randomElement(using: &rng)! }
            var edited = words
            for _ in 0..<Int.random(in: 1...3, using: &rng) {
                let i = Int.random(in: 0..<max(edited.count, 1), using: &rng)
                switch Int.random(in: 0...2, using: &rng) {
                case 0 where !edited.isEmpty: edited.remove(at: min(i, edited.count - 1))
                case 1: edited.insert(vocab.randomElement(using: &rng)!, at: min(i, edited.count))
                default: if !edited.isEmpty { edited[min(i, edited.count - 1)] = vocab.randomElement(using: &rng)! }
                }
            }
            let o = Array(words.joined().utf8), n = Array(edited.joined().utf8)
            let p = WordDiff.compare(o, n)
            for (ranges, bytes) in [(p.old, o), (p.new, n)] {
                var last = -1
                for r in ranges {
                    #expect(r.lowerBound > last && r.upperBound <= bytes.count && !r.isEmpty)
                    #expect(r.lowerBound == bytes.count || (bytes[r.lowerBound] & 0xC0) != 0x80)
                    #expect(r.upperBound == bytes.count || (bytes[r.upperBound] & 0xC0) != 0x80)
                    last = r.upperBound
                }
            }
            if !p.old.isEmpty || !p.new.isEmpty {
                withEmphasis += 1
                #expect(outside(p.old, o) == outside(p.new, n), "\(words.joined()) → \(edited.joined())")
            }
        }
        #expect(withEmphasis > 200, "\(withEmphasis) of 2000 pairs had emphasis")
    }

    func outside(_ ranges: [Range<Int>], _ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [], pos = 0
        for r in ranges { out += bytes[pos..<r.lowerBound]; pos = r.upperBound }
        return out + bytes[pos...]
    }

    @Test func hunkPairing() throws {
        let text = """
        diff --git a/f b/f
        --- a/f
        +++ b/f
        @@ -1,3 +1,3 @@
         same
        -value = 10
        +value = 20
         end

        """
        let f = try #require(DiffStreamParser.parse(Array(text.utf8)).files.first)
        let e = WordDiff.emphasis(for: f.hunks[0], in: f)
        #expect(e.keys.sorted() == [1, 2])
        #expect(e[1] == [8..<10] && e[2] == [8..<10])
    }
}
