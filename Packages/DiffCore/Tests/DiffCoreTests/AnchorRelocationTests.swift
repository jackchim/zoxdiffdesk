import Testing
@testable import DiffCore

/// M2-04: comments in range and working-tree reviews find their line again after the file
/// changes, or are marked outdated (design plan §5.6).
struct AnchorRelocationTests {
    /// SplitMix64, so every run makes the same edits.
    struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ range: ClosedRange<Int>) -> Int {
            range.lowerBound + Int(next() % UInt64(range.count))
        }
    }

    /// Code-like lines: mostly distinct, with closing braces and blank lines repeating.
    static func source(_ n: Int) -> [String] {
        (1...n).map { i in
            switch i % 9 {
            case 0: return "}"
            case 4: return ""
            default: return "    let value\(i) = compute(\(i % 13), \"\(i * 7)\")"
            }
        }
    }

    static func slices(_ lines: [String]) -> [ArraySlice<UInt8>] { lines.map { ArraySlice($0.utf8) } }

    @Test func unchangedMovedAndOutdated() {
        var lines = Self.source(40)
        let hash = AnchorFingerprint.hash(lines: Self.slices(lines), line: 20)
        #expect(AnchorFingerprint.relocate(hash: hash, line: 20, in: Self.slices(lines)) == .unchanged(20))
        lines.insert(contentsOf: ["// a", "// b"], at: 2)
        #expect(AnchorFingerprint.relocate(hash: hash, line: 20, in: Self.slices(lines)) == .moved(22))
        lines[21] = "    let changed = 0"
        #expect(AnchorFingerprint.relocate(hash: hash, line: 20, in: Self.slices(lines)) == .outdated)
    }

    @Test func whitespaceOnlyChangesKeepTheAnchor() {
        let lines = Self.source(30)
        let hash = AnchorFingerprint.hash(lines: Self.slices(lines), line: 10)
        let reindented = lines.map { "\t" + $0 + "  \r" }
        #expect(AnchorFingerprint.relocate(hash: hash, line: 10, in: Self.slices(reindented)) == .unchanged(10))
    }

    @Test func nearestMatchWinsAmongDuplicates() {
        let block = ["a", "b", "c", "TARGET", "d", "e", "f"]
        let lines = block + Array(repeating: "x", count: 10) + block + Array(repeating: "y", count: 10) + block
        let hash = AnchorFingerprint.hash(lines: Self.slices(block), line: 4)
        // Stored at line 22: the middle copy (line 21) is nearer than the first (4) or last (38).
        #expect(AnchorFingerprint.relocate(hash: hash, line: 22, in: Self.slices(lines)) == .moved(21))
    }

    /// The plan's acceptance test: after random edits, at least 95% of comments end up right.
    /// Right means: on the same line content when its ±3 window survived, or outdated when the
    /// window was edited. Moving to a wrong line counts as a failure.
    @Test func randomEditsRelocateAtLeast95Percent() {
        var rng = Random(state: 0x5EED)
        var right = 0
        let trials = 1000
        for _ in 0..<trials {
            let original = Self.source(rng.int(60...300))
            let anchor = rng.int(1...original.count)
            let hash = AnchorFingerprint.hash(lines: Self.slices(original), line: anchor)
            // Track each line's origin so the anchor's true new position is known.
            var lines = original.indices.map { (text: original[$0], origin: Optional($0 + 1)) }
            for _ in 0..<rng.int(1...6) {
                let at = rng.int(0...lines.count - 1)
                switch rng.int(0...2) {
                case 0:
                    let new = (0..<rng.int(1...4)).map { k in (text: "    inserted(\(rng.int(0...999)), \(k))", origin: Int?.none) }
                    lines.insert(contentsOf: new, at: at)
                case 1:
                    lines.removeSubrange(at..<min(lines.count, at + rng.int(1...3)))
                default:
                    lines[at] = (text: "    edited(\(rng.int(0...999)))", origin: nil)
                }
                if lines.isEmpty { lines = [(text: "", origin: nil)] }
            }
            let newIndex = lines.firstIndex { $0.origin == anchor }.map { $0 + 1 }
            let windowIntact: Bool = {
                guard let i = newIndex else { return false }
                for d in -AnchorFingerprint.radius...AnchorFingerprint.radius {
                    let o = anchor + d, n = i + d
                    let oldText = o >= 1 && o <= original.count ? original[o - 1] : nil
                    let newText = n >= 1 && n <= lines.count ? lines[n - 1].text : nil
                    if oldText != newText { return false }
                }
                return true
            }()
            switch AnchorFingerprint.relocate(hash: hash, line: anchor, in: Self.slices(lines.map(\.text))) {
            case .unchanged(let n), .moved(let n):
                if windowIntact ? n == newIndex : lines[n - 1].text == original[anchor - 1] { right += 1 }
            case .outdated:
                if !windowIntact { right += 1 }
            }
        }
        let rate = Double(right) / Double(trials)
        print("M2-04 relocation: \(right)/\(trials) right (\(Int(rate * 100))%)")
        #expect(rate >= 0.95)
    }
}
