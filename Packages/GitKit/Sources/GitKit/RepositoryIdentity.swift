import Foundation

/// Repository identity (design plan §5.3, M1-09). Review data is keyed by identity, not path, so
/// a repository that is moved, re-cloned or opened through another worktree keeps its reviews.
public struct RepositoryIdentity: Hashable, Sendable, Codable {
    public enum Source: String, Hashable, Sendable, Codable {
        /// SHA-256 of the sorted root commit names: the normal case.
        case rootCommits
        /// Shallow clone: the real roots are unknown, so the identity hashes `remote.origin.url`
        /// and the UI says so.
        case remoteURL
        /// No commits yet, or shallow with no remote: the repository's common git directory.
        case path
    }

    /// 64 lowercase hex digits.
    public var value: String
    public var source: Source

    public init(value: String, source: Source) { self.value = value; self.source = source }

    /// Identity from root commit names (order does not matter).
    public static func fromRoots(_ roots: [ObjectID]) -> RepositoryIdentity {
        RepositoryIdentity(value: SHA256.hex(roots.map(\.hex).sorted().joined(separator: "\n")), source: .rootCommits)
    }

    public static func compute(_ backend: CLIGitBackend) async throws -> RepositoryIdentity {
        let info = try await backend.repositoryInfo()
        let runner = backend.runner
        if !info.isShallow {
            let r = try await runner.runStatus(["rev-list", "--max-parents=0", "HEAD", "--"])
            if r.status == 0 {
                let roots = String(decoding: r.stdout, as: UTF8.self).split(separator: "\n").compactMap { ObjectID(hex: $0) }
                if !roots.isEmpty { return fromRoots(roots) }
            }
        } else {
            let r = try await runner.runStatus(["config", "--get", "remote.origin.url"])
            let url = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if r.status == 0, !url.isEmpty {
                return RepositoryIdentity(value: SHA256.hex("remote:" + url), source: .remoteURL)
            }
        }
        return RepositoryIdentity(value: SHA256.hex("path:" + info.commonDir.standardizedFileURL.path), source: .path)
    }
}
