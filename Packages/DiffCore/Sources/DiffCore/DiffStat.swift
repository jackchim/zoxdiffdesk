import Foundation

/// One record of `git diff-tree --numstat -z` (design plan §6.2, M1-04 and M1-13).
///
/// Used two ways: the file tree's +/− counts must match `git diff --stat`, and the M1-04
/// comparison checks every parsed commit against git's own counts, which git computes without
/// going through our parser.
public struct DiffStat: Hashable, Sendable {
    public var oldPath: GitPath
    public var newPath: GitPath
    /// nil for binary files (git prints `-`).
    public var additions: Int?
    public var deletions: Int?
    public var isBinary: Bool { additions == nil }

    public init(oldPath: GitPath, newPath: GitPath, additions: Int?, deletions: Int?) {
        self.oldPath = oldPath; self.newPath = newPath
        self.additions = additions; self.deletions = deletions
    }

    public enum ParseError: Error, Equatable { case badRecord(String) }

    /// Parses `--numstat -z`: `add TAB del TAB path NUL`, or for renames and copies
    /// `add TAB del TAB NUL old NUL new NUL`.
    public static func parse(_ data: some Collection<UInt8>) throws -> [DiffStat] {
        let tokens = Array(data).split(separator: 0, omittingEmptySubsequences: false)
        var out: [DiffStat] = []
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            if t.isEmpty && i == tokens.count - 1 { break }           // trailing NUL
            let f = t.split(separator: 9, maxSplits: 2, omittingEmptySubsequences: false)
            guard f.count == 3 else { throw ParseError.badRecord(String(decoding: t, as: UTF8.self)) }
            func count(_ s: ArraySlice<UInt8>) throws -> Int? {
                if Array(s) == [UInt8(ascii: "-")] { return nil }
                guard let n = Int(String(decoding: s, as: UTF8.self)) else {
                    throw ParseError.badRecord(String(decoding: t, as: UTF8.self))
                }
                return n
            }
            let a = try count(f[0]), d = try count(f[1])
            if f[2].isEmpty {
                guard i + 2 < tokens.count else { throw ParseError.badRecord("rename without paths") }
                out.append(DiffStat(oldPath: GitPath(bytes: Array(tokens[i + 1])), newPath: GitPath(bytes: Array(tokens[i + 2])),
                                    additions: a, deletions: d))
                i += 3
            } else {
                let p = GitPath(bytes: Array(f[2]))
                out.append(DiffStat(oldPath: p, newPath: p, additions: a, deletions: d))
                i += 1
            }
        }
        return out
    }

    /// Per-file counts from a parsed diff, in the same shape. A type change is printed as two
    /// patch blocks for one raw record; their counts are added together, as `--numstat` does.
    public static func from(_ result: DiffResult) -> [DiffStat] {
        var order: [Key] = []
        var byKey: [Key: DiffStat] = [:]
        for f in result.files {
            guard let raw = f.raw else { continue }
            let k = Key(old: raw.oldPath, new: raw.newPath)
            var s = byKey[k] ?? DiffStat(oldPath: raw.oldPath, newPath: raw.newPath, additions: 0, deletions: 0)
            if f.isBinary {
                s.additions = nil; s.deletions = nil
            } else if s.additions != nil {
                s.additions! += f.additions; s.deletions! += f.deletions
            }
            if byKey[k] == nil { order.append(k) }
            byKey[k] = s
        }
        return order.map { byKey[$0]! }
    }

    /// Describes the first difference between the parser's view and git's counts, or nil.
    ///
    /// An exact rename or copy of a binary file is the one known difference: git prints `- -`
    /// for it, but the patch has no content and no "Binary files" line, so the parser counts
    /// `+0 −0`. Both say nothing changed inside the file, so that pair counts as agreement.
    public static func mismatch(parsed: [DiffStat], git: [DiffStat]) -> String? {
        guard parsed.count == git.count else { return "file count \(parsed.count) vs git \(git.count)" }
        for (p, g) in zip(parsed, git) where p != g && !exactBinaryRename(parsed: p, git: g) {
            func show(_ s: DiffStat) -> String {
                let paths = s.oldPath == s.newPath ? "\(s.newPath)" : "\(s.oldPath) → \(s.newPath)"
                return "\(paths) +\(s.additions.map(String.init) ?? "-") −\(s.deletions.map(String.init) ?? "-")"
            }
            return "numstat: parsed \(show(p)), git \(show(g))"
        }
        return nil
    }

    private static func exactBinaryRename(parsed p: DiffStat, git g: DiffStat) -> Bool {
        p.oldPath == g.oldPath && p.newPath == g.newPath && p.oldPath != p.newPath
            && p.additions == 0 && p.deletions == 0 && g.isBinary
    }

    private struct Key: Hashable { let old: GitPath; let new: GitPath }
}
