import Foundation

/// Word-level emphasis inside changed lines (M1-08, design plan §6.4).
///
/// A deleted line and the added line it pairs with (the same pairing as split view) are split
/// into tokens, compared with Myers' algorithm, and the differing tokens are emphasised. A
/// semantic clean-up then folds short unchanged islands into the surrounding change, so the
/// result reads as whole edits instead of confetti. Lines longer than `maxCharacters`, or pairs
/// that are mostly different, get no emphasis: the line colour already says everything.
///
/// Ranges are UTF-8 byte offsets relative to the line text, like `HighlightSpan.range`.
public enum WordDiff {
    public static let maxCharacters = 1000
    /// When more than this share of either line is emphasised, show none.
    public static let maxChangedShare = 0.6
    /// Myers gives up beyond this many token edits; such pairs are not similar anyway.
    static let maxEdits = 256

    public struct Pair: Hashable, Sendable {
        public var old: [Range<Int>]
        public var new: [Range<Int>]
        public init(old: [Range<Int>], new: [Range<Int>]) { self.old = old; self.new = new }
        public static let none = Pair(old: [], new: [])
    }

    // MARK: - Pairing lines

    /// Emphasis for every changed line of a hunk that has a partner, keyed by line index.
    public static func emphasis(for hunk: Hunk, in file: FileDiff) -> [Int: [Range<Int>]] {
        var out: [Int: [Range<Int>]] = [:]
        var dels: [Int] = [], adds: [Int] = []
        func flush() {
            for (d, a) in zip(dels, adds) {
                let p = compare(Array(file.text(of: hunk.lines[d])), Array(file.text(of: hunk.lines[a])))
                if !p.old.isEmpty { out[d] = p.old }
                if !p.new.isEmpty { out[a] = p.new }
            }
            dels.removeAll(keepingCapacity: true); adds.removeAll(keepingCapacity: true)
        }
        for (i, line) in hunk.lines.enumerated() {
            switch line.kind {
            case .deletion: if !adds.isEmpty { flush() }; dels.append(i)
            case .addition: adds.append(i)
            case .context: flush()
            }
        }
        flush()
        return out
    }

    // MARK: - One pair

    public static func compare(_ old: [UInt8], _ new: [UInt8]) -> Pair {
        if old == new { return .none }
        if scalarCount(old) > maxCharacters || scalarCount(new) > maxCharacters { return .none }
        let a = tokenize(old), b = tokenize(new)
        var ids: [ArraySlice<UInt8>: Int] = [:]
        func id(_ t: Range<Int>, _ bytes: [UInt8]) -> Int {
            let key = bytes[t]
            if let v = ids[key] { return v }
            let v = ids.count; ids[key] = v; return v
        }
        let ai = a.map { id($0, old) }, bi = b.map { id($0, new) }
        guard var script = myers(ai, bi) else { return .none }
        script = cleanupSemantic(script, a: a, b: b)

        var oldRanges: [Range<Int>] = [], newRanges: [Range<Int>] = []
        for op in script {
            switch op.kind {
            case .equal: break
            case .delete: append(a[op.a.lowerBound].lowerBound..<a[op.a.upperBound - 1].upperBound, to: &oldRanges)
            case .insert: append(b[op.b.lowerBound].lowerBound..<b[op.b.upperBound - 1].upperBound, to: &newRanges)
            }
        }
        let oldShare = Double(oldRanges.reduce(0) { $0 + $1.count }) / Double(max(old.count, 1))
        let newShare = Double(newRanges.reduce(0) { $0 + $1.count }) / Double(max(new.count, 1))
        if oldShare > maxChangedShare || newShare > maxChangedShare { return .none }
        return Pair(old: oldRanges, new: newRanges)
    }

    private static func append(_ r: Range<Int>, to list: inout [Range<Int>]) {
        if let last = list.last, last.upperBound == r.lowerBound {
            list[list.count - 1] = last.lowerBound..<r.upperBound
        } else {
            list.append(r)
        }
    }

    static func scalarCount(_ bytes: [UInt8]) -> Int {
        bytes.reduce(0) { $0 + (($1 & 0xC0) == 0x80 ? 0 : 1) }
    }

    // MARK: - Tokens

    /// Words (ASCII letters, digits and `_`), runs of whitespace, and single characters
    /// otherwise. Each non-ASCII character is its own token, so CJK text diffs per character.
    /// Invalid UTF-8 bytes are single tokens. Token boundaries are always character boundaries.
    public static func tokenize(_ s: [UInt8]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        out.reserveCapacity(s.count / 3 + 1)
        var i = 0
        func isWord(_ c: UInt8) -> Bool {
            (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
        }
        func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0D }
        while i < s.count {
            let c = s[i]
            var j = i + 1
            if isWord(c) {
                while j < s.count, isWord(s[j]) { j += 1 }
            } else if isSpace(c) {
                while j < s.count, isSpace(s[j]) { j += 1 }
            } else if c >= 0xC0 {
                let len = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : 2
                var k = i + 1
                while k < s.count, k < i + len, (s[k] & 0xC0) == 0x80 { k += 1 }
                if k == i + len { j = k }
            }
            out.append(i..<j)
            i = j
        }
        return out
    }

    // MARK: - Myers

    struct Op: Hashable {
        enum Kind: Hashable { case equal, delete, insert }
        var kind: Kind
        /// Token index ranges in `a` and `b` (one of them empty for delete/insert).
        var a: Range<Int>
        var b: Range<Int>
    }

    /// Shortest edit script between two token-id sequences (Myers 1986), as runs.
    /// Returns nil when it needs more than `maxEdits` edits.
    static func myers(_ a: [Int], _ b: [Int]) -> [Op]? {
        // Strip the common prefix and suffix first; most pairs differ in one place.
        var pre = 0
        while pre < a.count, pre < b.count, a[pre] == b[pre] { pre += 1 }
        var suf = 0
        while suf < a.count - pre, suf < b.count - pre, a[a.count - 1 - suf] == b[b.count - 1 - suf] { suf += 1 }
        let n = a.count - pre - suf, m = b.count - pre - suf
        let maxD = min(n + m, maxEdits)
        if n + m > 0 && maxD == 0 { return nil }
        let offset = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        var trace: [[Int]] = []
        var found = n + m == 0
        var dFound = 0
        outer: for d in 0...maxD where !found {
            trace.append(v)
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n, y < m, a[pre + x] == b[pre + y] { x += 1; y += 1 }
                v[offset + k] = x
                if x >= n && y >= m { found = true; dFound = d; break outer }
                k += 2
            }
        }
        guard found else { return nil }

        // Walk the trace backwards into single steps, then merge into runs.
        var steps: [Op.Kind] = []
        var x = n, y = m
        if n + m > 0 {
            for d in stride(from: dFound, to: 0, by: -1) {
                let vd = trace[d]
                let k = x - y
                let prevK = (k == -d || (k != d && vd[offset + k - 1] < vd[offset + k + 1])) ? k + 1 : k - 1
                let prevX = vd[offset + prevK]
                let prevY = prevX - prevK
                while x > prevX && y > prevY { steps.append(.equal); x -= 1; y -= 1 }
                steps.append(x == prevX ? .insert : .delete)
                x = prevX; y = prevY
            }
            while x > 0 && y > 0 { steps.append(.equal); x -= 1; y -= 1 }
        }
        steps.reverse()

        var ops: [Op] = []
        var ia = 0, ib = 0
        func push(_ kind: Op.Kind, _ da: Int, _ db: Int) {
            if let last = ops.last, last.kind == kind {
                ops[ops.count - 1].a = last.a.lowerBound..<(ia + da)
                ops[ops.count - 1].b = last.b.lowerBound..<(ib + db)
            } else {
                ops.append(Op(kind: kind, a: ia..<(ia + da), b: ib..<(ib + db)))
            }
            ia += da; ib += db
        }
        if pre > 0 { push(.equal, pre, pre) }
        for s in steps {
            switch s {
            case .equal: push(.equal, 1, 1)
            case .delete: push(.delete, 1, 0)
            case .insert: push(.insert, 0, 1)
            }
        }
        if suf > 0 { push(.equal, suf, suf) }
        return ops
    }

    // MARK: - Semantic clean-up

    /// Folds an unchanged run into its neighbours when it is no longer (in bytes) than the
    /// change on each side of it, as diff-match-patch's `cleanupSemantic` does. Repeats until
    /// nothing changes.
    static func cleanupSemantic(_ input: [Op], a: [Range<Int>], b: [Range<Int>]) -> [Op] {
        func bytes(_ r: Range<Int>, _ t: [Range<Int>]) -> Int {
            r.isEmpty ? 0 : t[r.upperBound - 1].upperBound - t[r.lowerBound].lowerBound
        }
        var ops = input
        var changed = true
        while changed {
            changed = false
            // Group into [change block][equal][change block] and test each interior equality.
            var i = 1
            while i < ops.count - 1 {
                guard ops[i].kind == .equal else { i += 1; continue }
                var lo = i - 1, hi = i + 1
                guard ops[lo].kind != .equal, ops[hi].kind != .equal else { i += 1; continue }
                // As in diff-match-patch: compare with the larger of the deleted and inserted text.
                var delBefore = 0, insBefore = 0, delAfter = 0, insAfter = 0
                while lo >= 0, ops[lo].kind != .equal { delBefore += bytes(ops[lo].a, a); insBefore += bytes(ops[lo].b, b); lo -= 1 }
                while hi < ops.count, ops[hi].kind != .equal { delAfter += bytes(ops[hi].a, a); insAfter += bytes(ops[hi].b, b); hi += 1 }
                let len = bytes(ops[i].a, a)
                if len <= max(delBefore, insBefore) && len <= max(delAfter, insAfter) {
                    // Replace the equality with a delete + insert of the same tokens.
                    let eq = ops[i]
                    ops.replaceSubrange(i...i, with: [Op(kind: .delete, a: eq.a, b: eq.b.lowerBound..<eq.b.lowerBound),
                                                     Op(kind: .insert, a: eq.a.upperBound..<eq.a.upperBound, b: eq.b)])
                    ops = normalize(ops)
                    changed = true
                    break
                }
                i += 1
            }
        }
        return ops
    }

    /// Within each run of changes, put all deletes before all inserts and merge them.
    static func normalize(_ ops: [Op]) -> [Op] {
        var out: [Op] = []
        var i = 0
        while i < ops.count {
            if ops[i].kind == .equal { out.append(ops[i]); i += 1; continue }
            var aLo = Int.max, aHi = Int.min, bLo = Int.max, bHi = Int.min
            var hasDel = false, hasIns = false
            while i < ops.count, ops[i].kind != .equal {
                let o = ops[i]
                aLo = min(aLo, o.a.lowerBound); aHi = max(aHi, o.a.upperBound)
                bLo = min(bLo, o.b.lowerBound); bHi = max(bHi, o.b.upperBound)
                if o.kind == .delete { hasDel = true } else { hasIns = true }
                i += 1
            }
            if hasDel && aLo < aHi { out.append(Op(kind: .delete, a: aLo..<aHi, b: bLo..<bLo)) }
            if hasIns && bLo < bHi { out.append(Op(kind: .insert, a: aHi..<aHi, b: bLo..<bHi)) }
        }
        return out
    }
}
