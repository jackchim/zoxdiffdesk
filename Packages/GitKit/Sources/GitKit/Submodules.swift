import DiffCore
import Foundation

/// Reading a submodule's own history for the change summary (1.1-02, US-19). A separate
/// protocol, so contract C1 and the M2 extensions stay as they are.
public protocol SubmoduleGitBackend: GitBackend {
    /// The commits between two recorded commits of the submodule at `path`, read from its
    /// checkout: those only `new` reaches (added) and those only `old` reaches (removed, a
    /// rewind), newest first, at most `limit` in all.
    func submoduleLog(path: GitPath, from old: ObjectID, to new: ObjectID, limit: Int) async throws -> SubmoduleLog
}

extension CLIGitBackend: SubmoduleGitBackend {
    public func submoduleLog(path: GitPath, from old: ObjectID, to new: ObjectID, limit: Int = 50) async throws -> SubmoduleLog {
        guard let sub = submoduleRunner(path),
              try await sub.runStatus(["rev-parse", "--git-dir"]).status == 0 else { return .notCheckedOut }
        // `cat-file -e` reads the object store only; `protocol.allow=never` keeps a partial clone
        // from fetching what is missing.
        for oid in [old, new] {
            do {
                let r = try await sub.runStatus(["cat-file", "-e", oid.hex + "^{commit}"])
                guard r.status == 0 else { return .missingCommits }
            } catch GitError.missingObject {
                return .missingCommits
            }
        }
        // `--no-show-signature`: a `log.showSignature` setting would start gpg.
        let out = try await sub.run(["log", "-z", "--left-right", "--no-show-signature", "--no-color",
                                     "--format=%m%H%x1f%s", "-n", String(limit + 1),
                                     "\(old.hex)...\(new.hex)", "--"])
        var added: [SubmoduleCommit] = [], removed: [SubmoduleCommit] = []
        var count = 0
        for record in out.split(separator: 0) {
            count += 1
            guard count <= limit, let marker = record.first,
                  let sep = record.firstIndex(of: 0x1F) else { continue }
            let hex = record[record.index(after: record.startIndex)..<sep]
            guard let oid = ObjectID(hex: String(decoding: hex, as: UTF8.self)) else { continue }
            let commit = SubmoduleCommit(oid: oid, subject: String(decoding: record[(sep + 1)...], as: UTF8.self))
            if marker == UInt8(ascii: ">") { added.append(commit) } else { removed.append(commit) }
        }
        return .commits(added: added, removed: removed, truncated: count > limit)
    }

    /// A runner for the submodule checked out at `path` under this repository's top level, or
    /// nil when there is no such checkout. git looks for a repository upwards from where it
    /// starts, so an empty submodule directory would read the superproject: the directory must
    /// hold its own `.git`. The path must stay inside the top level and may not pass through a
    /// symbolic link.
    func submoduleRunner(_ path: GitPath) -> ProcessRunner? {
        guard let rel = path.utf8String, !rel.isEmpty, !rel.hasPrefix("/") else { return nil }
        let parts = rel.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let fm = FileManager.default
        var dir = runner.repo
        for part in parts {
            dir.appendPathComponent(String(part))
            guard let type = try? fm.attributesOfItem(atPath: dir.path)[.type] as? FileAttributeType,
                  type == .typeDirectory else { return nil }
        }
        guard (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(".git").path)) != nil else { return nil }
        return ProcessRunner(git: runner.git, repo: dir, configOverrides: runner.configOverrides,
                             idleTimeout: runner.idleTimeout)
    }
}
