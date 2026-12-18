import Foundation

/// Opening a repository (M1-25, design plan §9.2): checks ownership and repository-local
/// commands before any git call that could run them, then builds the backend for the mode the
/// user chose.
///
/// The UI calls `open` once with no decision. If the repository configures its own commands
/// (filters, diff drivers, fsmonitor, `diff.external`), the answer is `.needsTrustDecision` with
/// the list; the UI shows it, defaulting to safe mode, and calls `open` again with the choice.
/// A repository owned by another user answers `.dubiousOwnership`; the UI can offer to trust
/// it for this session only, which adds a command-line `safe.directory` (never global config).
public struct RepositoryOpener: Sendable {
    public enum Decision: String, Sendable, Hashable {
        /// Neutralise every repository-local filter; nothing from the repository runs.
        case safeMode
        /// Run the repository's clean/smudge/process filters. Diff drivers, textconv,
        /// `diff.external`, fsmonitor and hooks stay disabled in every mode.
        case trustFilters
    }

    public struct Opened: Sendable {
        public var backend: CLIGitBackend
        public var info: RepositoryInfo
        public var identity: RepositoryIdentity
        public var trust: RepositoryTrust.Report
        public var mode: RepositoryTrust.Mode
        /// True when the repository was opened with a session-only `safe.directory`.
        public var trustedOwnerForSession: Bool
    }

    public enum Outcome: Sendable {
        case opened(Opened)
        case needsTrustDecision(RepositoryTrust.Report)
        /// git refuses the repository because another user owns it.
        case dubiousOwnership(path: String?)
    }

    public var git: GitExecutable
    public var blobPoolSize: Int

    public init(git: GitExecutable, blobPoolSize: Int = 2) {
        self.git = git
        self.blobPoolSize = blobPoolSize
    }

    /// - Parameters:
    ///   - decision: the user's answer to `.needsTrustDecision`; ignored for repositories that
    ///     configure no commands.
    ///   - trustOwnerForSession: the user's answer to `.dubiousOwnership`.
    public func open(_ url: URL, decision: Decision? = nil, trustOwnerForSession: Bool = false) async throws -> Outcome {
        var overrides = trustOwnerForSession ? RepositoryTrust.safeDirectoryOverride(url) : []
        let probe = CLIGitBackend(runner: ProcessRunner(git: git.url, repo: url, configOverrides: overrides))
        let info: RepositoryInfo
        do {
            info = try await probe.repositoryInfo()
        } catch GitError.dubiousOwnership(let path) {
            return .dubiousOwnership(path: path)
        }
        // From here on, work from the top level so a subfolder opens the whole repository.
        if trustOwnerForSession { overrides = RepositoryTrust.safeDirectoryOverride(info.topLevel) }
        let top = ProcessRunner(git: git.url, repo: info.topLevel, configOverrides: overrides)
        let report = try await RepositoryTrust.inspect(top)

        let mode: RepositoryTrust.Mode
        if !report.needsDecision {
            mode = .normal
        } else {
            switch decision {
            case nil: return .needsTrustDecision(report)
            case .safeMode?: mode = .safe
            case .trustFilters?: mode = .trusted
            }
        }
        let runner = ProcessRunner(git: git.url, repo: info.topLevel, configOverrides: overrides + report.overrides(for: mode))
        let backend = CLIGitBackend(runner: runner,
                                    blobPool: blobPoolSize > 0 ? CatFilePool(runner: runner, size: blobPoolSize) : nil)
        let identity = try await RepositoryIdentity.compute(backend)
        return .opened(Opened(backend: backend, info: info, identity: identity, trust: report, mode: mode,
                              trustedOwnerForSession: trustOwnerForSession))
    }
}
