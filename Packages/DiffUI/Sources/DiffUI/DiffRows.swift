import DiffCore

/// One visual row of the unified diff table (design plan §6.2: the table shows rows, not files).
public enum DiffRow: Hashable, Sendable {
    case fileHeader(file: Int)
    case hunkHeader(file: Int, hunk: Int)
    case line(file: Int, hunk: Int, line: Int)
    /// Binary files and pure mode changes show one explanatory row.
    case note(file: Int)
}

/// Flattens a diff into rows. Collapsed files contribute only their header.
public struct DiffRowBuilder: Sendable {
    public init() {}

    public func rows(for files: [FileDiff], collapsed: Set<Int> = []) -> [DiffRow] {
        var out: [DiffRow] = []
        out.reserveCapacity(files.reduce(0) { $0 + 1 + $1.hunks.reduce(0) { $0 + 1 + $1.lines.count } })
        for (f, file) in files.enumerated() {
            out.append(.fileHeader(file: f))
            if collapsed.contains(f) { continue }
            if file.hunks.isEmpty { out.append(.note(file: f)); continue }
            for (h, hunk) in file.hunks.enumerated() {
                out.append(.hunkHeader(file: f, hunk: h))
                for l in hunk.lines.indices { out.append(.line(file: f, hunk: h, line: l)) }
            }
        }
        return out
    }
}
