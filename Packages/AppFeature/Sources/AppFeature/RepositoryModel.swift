import Foundation
import GitKit
import Observation

/// State for one open repository window: history on the left, the selected commit's diff on the right.
@MainActor @Observable
public final class RepositoryModel {
    public private(set) var url: URL?
    public private(set) var commits: [Commit] = []
    public private(set) var files: [FileDiff] = []
    public private(set) var errorMessage: String?
    public private(set) var trust: RepositoryTrust.Report?
    public private(set) var mode: RepositoryTrust.Mode?
    public private(set) var identity: RepositoryIdentity?
    /// A question for the user before the repository can open (M1-25).
    public private(set) var prompt: Prompt?
    public var selection: String? { didSet { loadDiff() } }

    public enum Prompt: Equatable {
        /// The repository configures commands of its own; safe mode is the default answer.
        case trust(RepositoryTrust.Report)
        /// Another user owns the repository; it can be trusted for this session only.
        case ownership(path: String?)
    }

    private var backend: CLIGitBackend?
    private var diffTask: Task<Void, Never>?
    private var trustOwner = false

    public init() {}

    /// Opens a repository (design plan §9.2). Repositories that configure their own commands,
    /// or that another user owns, ask first through `prompt`.
    public func open(_ url: URL, decision: RepositoryOpener.Decision? = nil, trustOwnerForSession: Bool = false) {
        self.url = url
        commits = []; files = []; errorMessage = nil; prompt = nil; mode = nil; backend = nil
        trustOwner = trustOwnerForSession
        Task {
            do {
                let opener = RepositoryOpener(git: try await GitLocator().locate())
                switch try await opener.open(url, decision: decision, trustOwnerForSession: trustOwnerForSession) {
                case .needsTrustDecision(let report):
                    trust = report
                    prompt = .trust(report)
                case .dubiousOwnership(let path):
                    prompt = .ownership(path: path)
                case .opened(let o):
                    trust = o.trust; mode = o.mode; identity = o.identity
                    backend = o.backend
                    commits = try await o.backend.log(["HEAD"], paths: [], skip: 0, limit: 500)
                    selection = commits.first?.oid.hex
                }
            } catch {
                errorMessage = (error as? GitError)?.code ?? String(describing: error)
            }
        }
    }

    /// The user's answer to `prompt.trust`.
    public func answerTrust(_ decision: RepositoryOpener.Decision) {
        guard let url else { return }
        open(url, decision: decision, trustOwnerForSession: trustOwner)
    }

    /// The user's answer to `prompt.ownership`.
    public func trustOwnerForThisSession() {
        guard let url else { return }
        open(url, trustOwnerForSession: true)
    }

    public func dismissPrompt() {
        prompt = nil
        url = nil
    }

    private func loadDiff() {
        diffTask?.cancel()
        guard let b = backend, let sel = selection, let commit = commits.first(where: { $0.oid.hex == sel }) else {
            files = []; return
        }
        diffTask = Task {
            do {
                var out: [FileDiff] = []
                for try await f in b.diff(from: commit.parents.first, to: commit.oid, options: DiffOptions()) {
                    out.append(f)
                }
                if !Task.isCancelled { files = out }
            } catch {
                if !Task.isCancelled { errorMessage = String(describing: error) }
            }
        }
    }
}
