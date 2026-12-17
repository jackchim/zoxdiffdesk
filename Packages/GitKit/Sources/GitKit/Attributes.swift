import DiffCore
import Foundation

extension CLIGitBackend {
    /// The `working-tree-encoding` attribute for each path (M1-27, design plan §6.2 item 3).
    /// Paths without the attribute are left out.
    ///
    /// Attributes are read from `commit`'s own `.gitattributes` (`--source`, git 2.40+); with
    /// an older git they come from the working tree and index, which is the closest it offers.
    /// `check-attr` runs no filters or drivers, so it is safe in safe mode.
    public func workingTreeEncodings(paths: [String], at commit: ObjectID?) async throws -> [String: String] {
        guard !paths.isEmpty else { return [:] }
        let tail = ["working-tree-encoding", "--"] + paths
        var out: Data?
        if let commit {
            let r = try await runner.runStatus(["check-attr", "-z", "--source=\(commit.hex)"] + tail)
            if r.status == 0 { out = r.stdout }
        }
        if out == nil { out = try await runner.run(["check-attr", "-z"] + tail) }
        return Self.parseCheckAttr(out ?? Data())
    }

    /// Parses `git check-attr -z` output: `path NUL attribute NUL value NUL`, repeated.
    /// `unspecified`, `unset` and `set` carry no encoding name and are dropped.
    static func parseCheckAttr(_ data: Data) -> [String: String] {
        let fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var result: [String: String] = [:]
        var i = 0
        while i + 2 < fields.count {
            let value = fields[i + 2]
            if !["unspecified", "unset", "set", ""].contains(value) { result[fields[i]] = value }
            i += 3
        }
        return result
    }
}
