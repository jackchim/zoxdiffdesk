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
        return Self.parseCheckAttr(try await checkAttr("working-tree-encoding", paths: paths, at: commit))
    }

    /// The `linguist-generated` attribute for each path (M2-06, design plan §7.3): true when
    /// set, false when unset (`-linguist-generated`, which overrides the built-in list of lock
    /// files). Paths without the attribute are left out. Read like `workingTreeEncodings`.
    public func generatedAttributes(paths: [String], at commit: ObjectID?) async throws -> [String: Bool] {
        guard !paths.isEmpty else { return [:] }
        return Self.parseBooleanAttr(try await checkAttr("linguist-generated", paths: paths, at: commit))
    }

    private func checkAttr(_ attribute: String, paths: [String], at commit: ObjectID?) async throws -> Data {
        let tail = [attribute, "--"] + paths
        if let commit {
            let r = try await runner.runStatus(["check-attr", "-z", "--source=\(commit.hex)"] + tail)
            if r.status == 0 { return r.stdout }
        }
        return try await runner.run(["check-attr", "-z"] + tail)
    }

    /// Parses `git check-attr -z` output for a true/false attribute: `set` and `true` are
    /// true, `unset` and `false` are false, anything else (`unspecified`) is left out.
    static func parseBooleanAttr(_ data: Data) -> [String: Bool] {
        let fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var result: [String: Bool] = [:]
        var i = 0
        while i + 2 < fields.count {
            switch fields[i + 2] {
            case "set", "true": result[fields[i]] = true
            case "unset", "false": result[fields[i]] = false
            default: break
            }
            i += 3
        }
        return result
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
