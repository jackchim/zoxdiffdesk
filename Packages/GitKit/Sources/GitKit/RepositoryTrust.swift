import Foundation

/// Repository trust (design plan §9.2).
///
/// A repository's own `.git/config` and `.gitattributes` can make even "read-only" git commands
/// run programs. Hooks, fsmonitor, external diff, textconv and network transport are disabled for
/// every repository by `ProcessRunner.globalArgs` and the diff arguments. Clean/smudge/process
/// filters are needed to diff the working tree correctly, so they are the one thing that depends
/// on the user's decision:
///
/// - no repository-local command-running config → open normally;
/// - otherwise list the entries and default to **safe mode**, which neutralises every
///   repository-local filter driver with empty `-c` overrides;
/// - "trust this repository" keeps the filters, but everything else stays disabled.
///
/// User-global config (for example Git LFS filters) is treated as the user's own choice.
public enum RepositoryTrust {
    public struct Entry: Hashable, Sendable {
        public var scope: String
        public var key: String
        public var value: String
    }

    public enum Mode: String, Sendable { case normal, safe, trusted }

    public struct Report: Hashable, Sendable {
        public var entries: [Entry]
        /// True when the user has to choose between safe mode and trusting the repository.
        public var needsDecision: Bool { !entries.isEmpty }
        /// Filter driver names defined in repository-local config.
        public var filterDrivers: [String] {
            var seen = Set<String>(), out: [String] = []
            for e in entries where e.key.hasPrefix("filter.") {
                let rest = e.key.dropFirst("filter.".count)
                guard let dot = rest.lastIndex(of: ".") else { continue }
                let d = String(rest[..<dot])
                if seen.insert(d).inserted { out.append(d) }
            }
            return out
        }

        /// `-c` overrides to pass to every git call for this repository.
        public func overrides(for mode: Mode) -> [String] {
            guard mode == .safe else { return [] }
            return filterDrivers.flatMap { d in
                ["clean=", "smudge=", "process=", "required=false"].flatMap { ["-c", "filter.\(d).\($0)"] }
            }
        }
    }

    /// Config keys that make git run a command.
    public static let commandKeyPattern =
        #"^(filter\..+\.(clean|smudge|process)|diff\..+\.(textconv|command)|diff\.external|core\.fsmonitor)$"#

    public static func inspect(_ runner: ProcessRunner) async throws -> Report {
        let r = try await runner.runStatus(["config", "-z", "--show-scope", "--get-regexp", commandKeyPattern])
        if r.status == 1 { return Report(entries: []) }           // nothing matched
        if r.status != 0 { throw GitError.classify(status: r.status, stderr: r.stderr, arguments: ["config"]) }
        return Report(entries: parse(r.stdout).filter { $0.scope == "local" || $0.scope == "worktree" })
    }

    /// Parses `git config -z --show-scope` output: `scope NUL key LF value NUL` (value optional).
    static func parse(_ data: Data) -> [Entry] {
        let tokens = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var out: [Entry] = []
        var i = 0
        while i + 1 < tokens.count {
            let scope = tokens[i], kv = tokens[i + 1]
            let parts = kv.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            out.append(Entry(scope: scope, key: String(parts[0]), value: parts.count > 1 ? String(parts[1]) : ""))
            i += 2
        }
        return out
    }

    /// "Trust only for this session" for a repository owned by another user: a command-line
    /// `safe.directory`, which git accepts as a protected scope. Global config is never written.
    public static func safeDirectoryOverride(_ repo: URL) -> [String] {
        ["-c", "safe.directory=\(repo.standardizedFileURL.path)"]
    }
}
