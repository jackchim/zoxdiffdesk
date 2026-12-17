/// One row of the prototype's split diff.
public struct ProtoRow: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case hunk, context, deletion, addition, change }
    public var kind: Kind
    public var oldNumber: Int?
    public var newNumber: Int?
    /// Text on the old (left) side, `nil` when the row has no left line.
    public var left: String?
    /// Text on the new (right) side, `nil` when the row has no right line.
    public var right: String?
}

/// Deterministic synthetic diff: realistic line lengths, tabs, CJK text and long lines,
/// so the benchmark exercises the same text paths as real code.
public enum SyntheticDiff {
    public static func rows(count: Int, seed: UInt64 = 42) -> [ProtoRow] {
        var rng = SplitMix(seed)
        var out: [ProtoRow] = []
        out.reserveCapacity(count)
        var old = 1, new = 1
        let words = ["let", "value", "return", "func", "guard", "self", "async", "await", "解析", "差异",
                     "count", "index", "if", "else", "for", "in", "try", "throw", "数据", "struct"]
        func line() -> String {
            let indent = String(repeating: "\t", count: Int(rng.next() % 4))
            let n = rng.next() % 50 == 0 ? 60 : Int(rng.next() % 12) + 1
            return indent + (0..<n).map { _ in words[Int(rng.next() % UInt64(words.count))] }.joined(separator: " ")
        }
        while out.count < count {
            out.append(ProtoRow(kind: .hunk, oldNumber: nil, newNumber: nil,
                                left: "@@ -\(old) +\(new) @@ func example\(out.count)()", right: nil))
            for _ in 0..<Int(rng.next() % 30 + 5) where out.count < count {
                switch rng.next() % 10 {
                case 0, 1:
                    out.append(ProtoRow(kind: .change, oldNumber: old, newNumber: new, left: line(), right: line()))
                    old += 1; new += 1
                case 2: out.append(ProtoRow(kind: .deletion, oldNumber: old, newNumber: nil, left: line(), right: nil)); old += 1
                case 3: out.append(ProtoRow(kind: .addition, oldNumber: nil, newNumber: new, left: nil, right: line())); new += 1
                default:
                    let t = line()
                    out.append(ProtoRow(kind: .context, oldNumber: old, newNumber: new, left: t, right: t))
                    old += 1; new += 1
                }
            }
        }
        return out
    }
}

/// Small, fast, deterministic PRNG.
public struct SplitMix: Sendable {
    var state: UInt64
    public init(_ seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
