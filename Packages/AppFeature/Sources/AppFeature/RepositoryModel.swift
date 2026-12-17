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
    public var selection: String? { didSet { loadDiff() } }

    private var backend: CLIGitBackend?
    private var diffTask: Task<Void, Never>?

    public init() {}

    /// Opens a repository. Repositories that configure their own commands open in safe mode
    /// (design plan §9.2); the prompt to trust them is M1 work.
    public func open(_ url: URL) {
        self.url = url
        commits = []; files = []; errorMessage = nil
        Task {
            do {
                let git = try await GitLocator().locate()
                let base = ProcessRunner(git: git.url, repo: url)
                let report = try await RepositoryTrust.inspect(base)
                trust = report
                let b = CLIGitBackend(git: git, repo: url, configOverrides: report.overrides(for: .safe))
                backend = b
                commits = try await b.log(["HEAD"], paths: [], skip: 0, limit: 500)
                selection = commits.first?.oid.hex
            } catch {
                errorMessage = (error as? GitError)?.code ?? String(describing: error)
            }
        }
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
