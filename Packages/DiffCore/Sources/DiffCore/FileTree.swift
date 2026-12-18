import Foundation

/// The changed-file tree beside the diff (design plan §7.2 area C, M1-13).
///
/// Directories come first, then files, each in byte order. A directory with a single child
/// directory and no files of its own is shown as one row (`Sources/App`), as GitHub does.
/// Counts match `git diff --numstat`: a type change, which git prints as two patch blocks for
/// one raw record, is one entry with the two blocks' counts added together.
public struct FileTree: Hashable, Sendable {
    /// One row of the tree.
    public struct Node: Hashable, Sendable, Identifiable {
        /// A directory row, or a file row that points at its first patch block.
        public enum Kind: Hashable, Sendable {
            case directory
            case file(index: Int)
        }
        /// Stable within one commit: `dir:<path>` or `file:<path>`.
        public var id: String
        /// The text of the row: one or more path components.
        public var name: String
        /// The full path (the new path for renames).
        public var path: String
        public var kind: Kind
        /// Status letter from `git diff --raw` (A, D, M, R, C, T …); nil for directories.
        public var status: Character?
        /// The path before a rename or copy, shown as `old → new`.
        public var oldPath: String?
        /// Line counts; for a directory, the sum over its files. Binary files count 0.
        public var additions: Int
        public var deletions: Int
        public var isBinary: Bool
        /// nil for files, so SwiftUI's `OutlineGroup` shows no disclosure triangle.
        public var children: [Node]?

        /// The patch block index for a file row.
        public var fileIndex: Int? {
            if case .file(let i) = kind { return i }
            return nil
        }
    }

    public var roots: [Node]
    /// Number of changed files (raw records), before filtering.
    public var fileCount: Int
    public var additions: Int
    public var deletions: Int

    /// Builds the tree. `filter` keeps files whose path contains it (case-insensitive), or,
    /// if it contains `*` or `?`, whose path matches it as a glob; `*` does not cross `/`
    /// unless the pattern has no `/`, in which case it is matched against the file name.
    public init(files: [FileDiff], filter: String = "") {
        let entries = Self.entries(files)
        fileCount = entries.count
        additions = entries.reduce(0) { $0 + $1.additions }
        deletions = entries.reduce(0) { $0 + $1.deletions }
        let pattern = filter.trimmingCharacters(in: .whitespaces)
        let kept = pattern.isEmpty ? entries : entries.filter { Self.matches($0.path, pattern) }
        roots = Self.build(kept, prefix: "")
    }

    /// Every file row in display order (depth first).
    public var leaves: [Node] {
        var out: [Node] = []
        func walk(_ n: [Node]) { for x in n { if let c = x.children { walk(c) } else { out.append(x) } } }
        walk(roots)
        return out
    }

    // MARK: - Building

    struct Entry {
        var path: String
        var oldPath: String?
        var index: Int
        var status: Character?
        var additions: Int
        var deletions: Int
        var isBinary: Bool
    }

    static func entries(_ files: [FileDiff]) -> [Entry] {
        struct Key: Hashable { let old: [UInt8]; let new: [UInt8] }
        var order: [Key] = []
        var byKey: [Key: Entry] = [:]
        for (i, f) in files.enumerated() {
            guard let raw = f.raw else { continue }
            let k = Key(old: raw.oldPath.bytes, new: raw.newPath.bytes)
            if var e = byKey[k] {
                e.additions += f.additions; e.deletions += f.deletions
                e.isBinary = e.isBinary || f.isBinary
                byKey[k] = e
            } else {
                order.append(k)
                byKey[k] = Entry(path: raw.newPath.description,
                                 oldPath: raw.status.hasTwoPaths ? raw.oldPath.description : nil,
                                 index: i, status: raw.status.letter,
                                 additions: f.additions, deletions: f.deletions, isBinary: f.isBinary)
            }
        }
        return order.compactMap { byKey[$0] }
    }

    static func build(_ entries: [Entry], prefix: String) -> [Node] {
        var dirs: [String: [Entry]] = [:]
        var files: [Entry] = []
        for e in entries {
            let rest = String(e.path.dropFirst(prefix.count))
            if let slash = rest.firstIndex(of: "/") {
                dirs[String(rest[..<slash]), default: []].append(e)
            } else {
                files.append(e)
            }
        }
        var out: [Node] = []
        for name in dirs.keys.sorted(by: { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }) {
            guard let inside = dirs[name] else { continue }
            var label = name
            var path = prefix + name + "/"
            var children = build(inside, prefix: path)
            // Fold chains of single directories into one row.
            while children.count == 1, let only = children.first, only.children != nil {
                label += "/" + only.name
                path = only.path + "/"
                children = only.children ?? []
            }
            let dirPath = String(path.dropLast())
            out.append(Node(id: "dir:" + dirPath, name: label, path: dirPath, kind: .directory, status: nil,
                            oldPath: nil, additions: children.reduce(0) { $0 + $1.additions },
                            deletions: children.reduce(0) { $0 + $1.deletions },
                            isBinary: false, children: children))
        }
        files.sort { Array($0.path.utf8).lexicographicallyPrecedes(Array($1.path.utf8)) }
        for e in files {
            out.append(Node(id: "file:" + e.path, name: String(e.path.dropFirst(prefix.count)), path: e.path,
                            kind: .file(index: e.index), status: e.status, oldPath: e.oldPath,
                            additions: e.additions, deletions: e.deletions, isBinary: e.isBinary, children: nil))
        }
        return out
    }

    // MARK: - Filtering

    static func matches(_ path: String, _ pattern: String) -> Bool {
        let p = pattern.lowercased(), s = path.lowercased()
        guard p.contains("*") || p.contains("?") else { return s.contains(p) }
        if p.contains("/") { return glob(Array(p.utf8), Array(s.utf8), crossSlash: false) }
        let name = s.split(separator: "/").last.map(String.init) ?? s
        return glob(Array(p.utf8), Array(name.utf8), crossSlash: false)
    }

    /// `*` matches any run (not `/` unless `crossSlash`), `**` any run including `/`, `?` one byte.
    static func glob(_ p: [UInt8], _ s: [UInt8], crossSlash: Bool) -> Bool {
        // memo[i][j]: does p[i...] match s[j...]?
        var memo = [[Bool?]](repeating: [Bool?](repeating: nil, count: s.count + 1), count: p.count + 1)
        func m(_ i: Int, _ j: Int) -> Bool {
            if let v = memo[i][j] { return v }
            let v: Bool
            if i == p.count {
                v = j == s.count
            } else if p[i] == UInt8(ascii: "*") {
                let double = i + 1 < p.count && p[i + 1] == UInt8(ascii: "*")
                let next = double ? i + 2 : i + 1
                let anySlash = double || crossSlash
                v = m(next, j) || (j < s.count && (anySlash || s[j] != UInt8(ascii: "/")) && m(i, j + 1))
            } else if j < s.count && (p[i] == UInt8(ascii: "?") ? s[j] != UInt8(ascii: "/") : p[i] == s[j]) {
                v = m(i + 1, j + 1)
            } else {
                v = false
            }
            memo[i][j] = v
            return v
        }
        return m(0, 0)
    }
}
