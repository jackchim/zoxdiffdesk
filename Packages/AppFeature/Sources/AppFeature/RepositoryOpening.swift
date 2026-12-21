import DiffCore
import Foundation
import GitKit
import ReviewStore

/// An open repository, as the window sees it. Tests build one around `FakeGitBackend`.
public struct OpenedRepository: Sendable {
    public var backend: any GitBackend
    /// Repository identity (design plan §5.3); review data is keyed by it.
    public var identity: String
    public var displayName: String
    /// The top level of the working tree.
    public var url: URL
    public var mode: RepositoryTrust.Mode
    public var trust: RepositoryTrust.Report?
    /// `working-tree-encoding` attributes for paths at a commit (M1-27); nil when unavailable.
    public var encodingAttributes: (@Sendable ([String], ObjectID?) async throws -> [String: String])?
    /// `linguist-generated` attributes for paths at a commit (M2-06); nil when unavailable.
    public var generatedAttributes: (@Sendable ([String], ObjectID?) async throws -> [String: Bool])?

    public init(backend: any GitBackend, identity: String, displayName: String, url: URL,
                mode: RepositoryTrust.Mode = .normal, trust: RepositoryTrust.Report? = nil,
                encodingAttributes: (@Sendable ([String], ObjectID?) async throws -> [String: String])? = nil,
                generatedAttributes: (@Sendable ([String], ObjectID?) async throws -> [String: Bool])? = nil) {
        self.backend = backend; self.identity = identity; self.displayName = displayName; self.url = url
        self.mode = mode; self.trust = trust; self.encodingAttributes = encodingAttributes
        self.generatedAttributes = generatedAttributes
    }
}

/// What opening a folder came to.
public enum OpenResult: Sendable {
    case opened(OpenedRepository)
    /// The repository configures commands of its own (M1-25).
    case needsTrustDecision(RepositoryTrust.Report)
    /// Another user owns the repository.
    case dubiousOwnership(path: String?)
}

/// Opens a folder: `(folder, trust decision, trust owner for this session)`.
public typealias RepositoryOpening = @Sendable (URL, RepositoryOpener.Decision?, Bool) async throws -> OpenResult

public enum RepositoryOpeners {
    /// The real opener: system git, trust inspection, identity (design plan §9.2).
    public static let live: RepositoryOpening = { url, decision, trustOwner in
        let opener = RepositoryOpener(git: try await GitLocator().locate(customPath: UserDefaults.standard.string(forKey: SettingsKey.gitPath)),
                                      blobPoolSize: 2)
        switch try await opener.open(url, decision: decision, trustOwnerForSession: trustOwner) {
        case .needsTrustDecision(let r): return .needsTrustDecision(r)
        case .dubiousOwnership(let p): return .dubiousOwnership(path: p)
        case .opened(let o):
            let backend = o.backend
            return .opened(OpenedRepository(
                backend: backend, identity: o.identity.value, displayName: o.info.topLevel.lastPathComponent,
                url: o.info.topLevel, mode: o.mode, trust: o.trust,
                encodingAttributes: { paths, commit in try await backend.workingTreeEncodings(paths: paths, at: commit) },
                generatedAttributes: { paths, commit in try await backend.generatedAttributes(paths: paths, at: commit) }))
        }
    }
}

/// Where the app keeps its own files.
public struct AppPaths: Sendable {
    public var directory: URL
    public var reviewDatabase: URL { directory.appendingPathComponent("review.sqlite") }
    public var recentRepositories: URL { directory.appendingPathComponent("recent.json") }

    public init(directory: URL) { self.directory = directory }

    /// ~/Library/Application Support/ZoxDiffDesk, or the folder given with
    /// `-ZDDDataDirectory <path>` at launch (the UI tests keep their data apart this way).
    public static var standard: AppPaths {
        if let custom = UserDefaults.standard.string(forKey: LaunchOption.dataDirectory), !custom.isEmpty {
            return AppPaths(directory: URL(fileURLWithPath: custom, isDirectory: true))
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return AppPaths(directory: base.appendingPathComponent("ZoxDiffDesk", isDirectory: true))
    }
}

/// Launch arguments read from the `UserDefaults` argument domain (`-Name value`). The UI tests
/// (M2-19) use them to open a fixture repository with data kept apart from the user's.
public enum LaunchOption {
    /// A folder opened at launch in place of the last repository.
    public static let openRepository = "ZDDOpenRepository"
    /// The folder that holds the review database, the recent list and logs.
    public static let dataDirectory = "ZDDDataDirectory"
}

/// Preferences kept in `UserDefaults` (design plan §7.9).
public enum PreferenceKey {
    /// "unified" or "split" (US-04: remembered).
    public static let layout = "diffLayout"
    public static let showFileTree = "showFileTree"
    /// Width of the file tree beside the diff, once the user dragged its divider.
    public static let fileTreeWidth = "fileTreeWidth"
    /// The same for the list of uncommitted files.
    public static let workingTreeListWidth = "workingTreeListWidth"
    /// Path of the repository open when the app quit, reopened at launch (M1-10).
    public static let lastRepository = "lastRepositoryPath"
    public static let fontSize = "diffFontSize"
    /// Settings > Appearance > Font: a monospaced font family; empty is SF Mono.
    public static let fontFamily = "diffFontFamily"
    /// Settings > Appearance > Word wrap; off by default.
    public static let wrapLines = "diffWrapLines"
    /// Name shown as the author of comments.
    public static let authorName = "reviewAuthorName"
}
