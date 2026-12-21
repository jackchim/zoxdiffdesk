import Diagnostics
import DiffCore
import Foundation
import GitKit
import Observation
import RepoWatch
import ReviewStore

/// State for one window: the open repository, its history and the commit under review
/// (design plan §7.1). Everything the views show comes from here, so tests drive it directly.
@MainActor @Observable
public final class RepositoryModel {
    /// A question for the user before the repository can open (M1-25).
    public enum Prompt: Equatable {
        /// The repository configures commands of its own; safe mode is the default answer.
        case trust(RepositoryTrust.Report)
        /// Another user owns the repository; it can be trusted for this session only.
        case ownership(path: String?)
    }

    /// Commits shown per page of history.
    public static let pageSize = 500

    public private(set) var url: URL?
    public private(set) var repository: OpenedRepository?
    public private(set) var opening = false
    public private(set) var prompt: Prompt?
    /// Why the folder could not be opened or read.
    public internal(set) var errorMessage: String? {
        didSet { if errorMessage != nil { AppLog.error(.ui, code: "ui.alert", "alert: \(errorTitle ?? "")") } }
    }
    /// The error alert's title when it is not about opening a repository.
    public internal(set) var errorTitle: String?
    /// The failure behind the error alert, with what the user can do about it (M2-23). Nil when
    /// the alert only shows a message.
    public internal(set) var problem: Problem?
    /// What "Try Again" does for `problem`.
    /// Parsed diffs of commits seen recently, so going back to one does not ask git (M3-10).
    let diffCache = ParsedDiffCache()
    @ObservationIgnored private var retryAction: (@MainActor () async -> Void)?
    /// The git setup guide is up (git missing or too old, §4.8).
    public var gitSetupShown = false
    /// Commits at the edge of a shallow clone; git lists them without parents (§4.8).
    public private(set) var shallowBoundary: Set<ObjectID> = []
    /// Why the review database is open read-only; nil when it is writable.
    public internal(set) var databaseCondition: DatabaseCondition?
    /// A note for the user after an action that has no other visible result, like an import.
    public private(set) var notice: String?
    /// The title of the notice alert.
    public private(set) var noticeTitle: String?
    public private(set) var recents: RecentRepositories
    public private(set) var refs: [Ref] = []
    /// What the history shows: a branch, a tag, a commit or a range such as `main..feature`.
    public private(set) var revision = "HEAD"
    public private(set) var commits: [Commit] = []
    public private(set) var hasMore = false
    public private(set) var loadingMore = false
    /// Review status of loaded commits that have one (US-09).
    public private(set) var statuses: [ObjectID: ReviewStatus] = [:]
    /// Only commits with this status are listed; nil lists all.
    public var statusFilter: ReviewStatus?
    /// Words that listed commits contain in their message, author or object name (M2-12).
    public var searchText = ""
    /// Only commits that touch this path are listed; empty lists all (M2-12).
    public private(set) var pathFilter = ""
    /// The loaded commits, indexed for `searchText`.
    private var searchIndex = CommitSearch()
    public var selection: ObjectID? { didSet { if selection != oldValue { select() } } }
    public private(set) var review: CommitReview?
    /// Uncommitted changes, shown instead of a commit (M2-10, US-11); nil while a commit or a
    /// range is shown.
    public private(set) var workingTree: WorkingTreeReview?
    /// Range review sessions of the open repository, most recently used first (M2-03).
    public private(set) var sessions: [ReviewSessionRecord] = []
    /// The session `review` shows; nil while a single commit is shown.
    public private(set) var activeSession: ReviewSessionRecord?
    /// True when the head branch of the active session moved since it was last opened. Viewed
    /// marks of files that changed no longer count (design plan §5.7).
    public private(set) var sessionHeadMoved = false
    /// The head branch of the open session moved while it was open (M2-09); reloading shows it.
    public private(set) var sessionHasNewCommits = false

    /// Unified or split, remembered across launches (US-04).
    public var layout: DisplayRowBuilder.Layout {
        didSet {
            defaults.set(layout == .split ? "split" : "unified", forKey: PreferenceKey.layout)
            review?.layout = layout
            workingTree?.layout = layout
        }
    }

    /// The diagnostic report on screen ("帮助 > 生成诊断包", M2-24).
    public var diagnosticReport: DiagnosticReportResult?
    /// The help page on screen (M3-17): Help > Getting Started or Keyboard Shortcuts.
    public var helpPage: HelpPage?
    /// Asked after a crash (M3-12); nil when nothing needs asking.
    public var crashPrompt: CrashPrompt?

    /// Whether the command palette (⇧⌘P) is up, and what it opens with (M2-14).
    public var paletteShown = false
    public private(set) var paletteQuery = ""

    // MARK: Settings (M2-16)

    /// The current settings.
    public var settings: AppSettings { AppSettings(defaults) }

    /// Shows the open commit or range again with changed diff settings.
    public func settingsChanged() async {
        if let session = activeSession { await open(session: session) } else if review != nil { select() }
    }

    /// Backups of the review database, newest first (§10b).
    /// Where review data and backups are kept, shown in Settings > Data.
    public var dataDirectory: URL { (paths ?? .standard).directory }

    public func backups() -> [BackupInfo] {
        guard let url = store?.url ?? paths?.reviewDatabase else { return [] }
        return ReviewStore.backups(for: url)
    }

    /// "设置 > 数据 > 从备份恢复": replaces the database with a backup, keeping the current one
    /// as `replaced-<time>.sqlite`, then opens the repository again.
    public func restore(_ backup: BackupInfo) async {
        // A damaged database may not have opened at all; its file is replaced just the same.
        guard let url = store?.url ?? paths?.reviewDatabase else { return }
        if let old = store {
            do {
                try await old.close()
            } catch {
                errorTitle = L("Can't restore the backup"); errorMessage = error.localizedDescription; return
            }
        }
        store = nil
        let source = backup.url
        do {
            let restored = try await Task.detached { try ReviewStore.restore(source, to: url).store }.value
            store = restored
            databaseCondition = nil
            noticeTitle = L("Backup restored")
            notice = L("Reviews were restored from %@.", source.lastPathComponent)
        } catch {
            let (reopened, condition) = Self.openStore(url)
            store = reopened; databaseCondition = condition
            errorTitle = L("Can't restore the backup"); errorMessage = error.localizedDescription
        }
        if let repo = repository { await open(repo.url) }
    }

    /// Deletes every comment, status and viewed mark of every repository (§9 privacy).
    public func deleteAllReviewData() async {
        guard let store else { return }
        do {
            for r in try await store.repositories() {
                if let id = r.id { try await store.deleteRepository(id) }
            }
            noticeTitle = L("Review data deleted")
            notice = L("All review data was deleted.")
        } catch {
            errorTitle = L("Can't delete review data"); errorMessage = error.localizedDescription
        }
        if let repo = repository { await open(repo.url) }
    }

    /// Opens the command palette; ⌘L opens it with ":" to go to a line.
    public func showPalette(query: String = "") {
        paletteQuery = query
        paletteShown = false
        paletteShown = true
    }

    /// The file tree beside the diff (⌥⌘B), remembered across launches.
    public var showFileTree: Bool { didSet { defaults.set(showFileTree, forKey: PreferenceKey.showFileTree) } }

    /// The single-key review shortcuts (1.1-05), saved whenever they change.
    public private(set) var keyBindings: KeyBindings

    /// Gives a command a new key. When another command has it, nothing changes and that
    /// command comes back.
    @discardableResult
    public func setKeyBinding(_ b: KeyBinding, for command: ReviewCommand) -> ReviewCommand? {
        let conflict = keyBindings.set(b, for: command)
        keyBindings.save(defaults)
        return conflict
    }

    /// Puts one command back on its default key; returns the command that has taken it, if any.
    @discardableResult
    public func resetKeyBinding(_ command: ReviewCommand) -> ReviewCommand? {
        let conflict = keyBindings.reset(command)
        keyBindings.save(defaults)
        return conflict
    }

    /// Puts every command back on its default key.
    public func resetAllKeyBindings() {
        keyBindings.resetAll()
        keyBindings.save(defaults)
    }

    /// Runs a review command, as its key, menu item or palette entry does.
    public func run(_ command: ReviewCommand) {
        let review = self.review
        switch command {
        case .nextCommit: moveSelection(by: 1)
        case .previousCommit: moveSelection(by: -1)
        case .nextFile: review?.moveFile(by: 1)
        case .previousFile: review?.moveFile(by: -1)
        case .nextHunk: review?.moveHunk(by: 1)
        case .previousHunk: review?.moveHunk(by: -1)
        case .toggleViewed: if let review { Task { await review.toggleViewedCurrent() } }
        case .toggleFold: if let review { Task { await review.toggleCollapsedCurrent() } }
        case .approve: if let review { Task { await review.setStatus(.approved) } }
        case .requestChanges: if let review { Task { await review.setStatus(.changesRequested) } }
        }
    }

    private let opener: RepositoryOpening
    private(set) var store: ReviewStore?
    let paths: AppPaths?
    let defaults: UserDefaults
    private var repoID: Int64?
    private var trustOwner = false
    private var generation = 0
    /// Whether opened repositories are watched for new commits (M2-09).
    private let watchesRepository: Bool
    private var watchTask: Task<Void, Never>?

    /// - Parameters:
    ///   - opener: opens a folder; tests pass one around `FakeGitBackend`.
    ///   - store: review data; nil keeps nothing (previews).
    ///   - paths: where the recent list is kept; nil keeps none.
    ///   - watch: reload history when the repository changes on disk (M2-09).
    public init(opener: @escaping RepositoryOpening = RepositoryOpeners.live, store: ReviewStore? = nil,
                paths: AppPaths? = nil, defaults: UserDefaults = .standard, watch: Bool = false) {
        self.opener = opener; self.store = store; self.paths = paths; self.defaults = defaults
        watchesRepository = watch
        recents = paths.map { RecentRepositories.load(from: $0.recentRepositories) } ?? RecentRepositories()
        layout = defaults.string(forKey: PreferenceKey.layout) == "split" ? .split : .unified
        showFileTree = defaults.object(forKey: PreferenceKey.showFileTree) as? Bool ?? true
        keyBindings = KeyBindings.load(defaults)
    }

    /// The model the app uses: review data and the recent list in Application Support.
    public static func live() -> RepositoryModel {
        let paths = AppPaths.standard
        try? FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true)
        configureLogging(paths: paths, defaults: .standard)
        // M3-10: drop caches when the system is short of memory.
        AppCaches.install()
        let (store, condition) = openStore(paths.reviewDatabase)
        // The day's backup (M2-25), in the background; reviews go on while it runs.
        AppSettings.migrate(.standard)
        // A database that fails quick_check, or a read-only one, is not copied over a good backup.
        if let store, condition == nil {
            Task.detached(priority: .background) {
                if (try? await store.quickCheck()) == true { _ = try? await store.dailyBackup() }
            }
        }
        let model = RepositoryModel(store: store, paths: paths, watch: true)
        model.databaseOpened(condition)
        return model
    }

    /// Opens the review database (§4.8 "数据库损坏", §10b): writable when `PRAGMA quick_check`
    /// passes and this build knows every migration in it, read-only otherwise, so nothing in it
    /// is changed before the user restores a backup or updates the app.
    static func openStore(_ url: URL) -> (ReviewStore?, DatabaseCondition?) {
        switch ReviewStore.inspect(url) {
        case .ok:
            if let s = try? ReviewStore(url: url) { return (s, nil) }
            return (try? ReviewStore(readOnly: url), .damaged)
        case .newer:
            return (try? ReviewStore(readOnly: url), .newer)
        case .damaged:
            return (try? ReviewStore(readOnly: url), .damaged)
        }
    }

    /// Tells the user when the database was opened read-only.
    func databaseOpened(_ condition: DatabaseCondition?) {
        databaseCondition = condition
        if let condition { report(ProblemGuide.problem(for: condition)) }
    }

    /// The name shown on comments.
    public var author: String {
        if let name = defaults.string(forKey: PreferenceKey.authorName), !name.isEmpty { return name }
        let full = NSFullUserName()
        return full.isEmpty ? NSUserName() : full
    }

    /// Commits after the status filter.
    public var visibleCommits: [Commit] {
        let query = CommitSearch.Query(searchText)
        var list = commits
        if !query.isEmpty, searchIndex.count == commits.count {
            list = searchIndex.matches(query).map { commits[$0] }
        }
        guard let f = statusFilter else { return list }
        return list.filter { (statuses[$0.oid] ?? .unreviewed) == f }
    }

    /// Lists only commits that touch `path` (a file or folder, relative to the top level).
    public func show(path: String) async {
        pathFilter = path.trimmingCharacters(in: .whitespaces)
        await loadCommits(reset: true)
    }

    private var pathspecs: [String] { pathFilter.isEmpty ? [] : [pathFilter] }

    public func status(of commit: Commit) -> ReviewStatus { statuses[commit.oid] ?? .unreviewed }

    // MARK: Opening (M1-10, M1-25)

    /// Reopens the repository that was open when the app quit (M1-10), or opens the one
    /// given with `-ZDDOpenRepository <path>` at launch.
    public func restoreLast() async {
        if let given = defaults.string(forKey: LaunchOption.openRepository), !given.isEmpty {
            await open(URL(fileURLWithPath: given, isDirectory: true))
            return
        }
        guard settings.restoreLastSession, let path = defaults.string(forKey: PreferenceKey.lastRepository) else { return }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else { return }
        await open(URL(fileURLWithPath: path, isDirectory: true))
    }

    /// Opens a folder (design plan §9.2). Repositories that configure their own commands, or
    /// that another user owns, ask first through `prompt`.
    public func open(_ url: URL, decision: RepositoryOpener.Decision? = nil, trustOwnerForSession: Bool = false) async {
        generation += 1
        let gen = generation
        self.url = url
        prompt = nil; dismissError(); opening = true
        trustOwner = trustOwnerForSession
        defer { if gen == generation { opening = false } }
        let retry: @MainActor () async -> Void = { [weak self] in
            await self?.open(url, decision: decision, trustOwnerForSession: trustOwnerForSession)
        }
        // §4.8: a folder that is gone or can't be read is explained before git is asked.
        if !FileManager.default.fileExists(atPath: url.path) {
            let identity = recents.items.first { $0.path == url.standardizedFileURL.path || $0.path == url.path }?.identity
            report(ProblemGuide.problem(for: RepositoryMissing(path: url.path, identity: identity), url: url))
            if repository == nil { self.url = nil }
            return
        }
        if let denied = AccessDenied.check(url) {
            report(ProblemGuide.problem(for: denied, url: url), retry: retry)
            if repository == nil { self.url = nil }
            return
        }
        do {
            let result = try await opener(url, decision, trustOwnerForSession)
            guard gen == generation else { return }
            switch result {
            case .needsTrustDecision(let report): prompt = .trust(report)
            case .dubiousOwnership(let path): prompt = .ownership(path: path)
            case .opened(let repo): await didOpen(repo, gen: gen)
            }
        } catch {
            guard gen == generation else { return }
            let p = ProblemGuide.problem(for: error, url: url)
            report(p, retry: retry)
            if p.isGitSetup { gitSetupShown = true }
            if repository == nil { self.url = nil }
        }
    }

    private func didOpen(_ repo: OpenedRepository, gen: Int) async {
        repository = repo
        url = repo.url
        commits = []; statuses = [:]; refs = []; review = nil; selection = nil; revision = "HEAD"
        searchIndex.removeAll(); searchText = ""; pathFilter = ""
        sessions = []; activeSession = nil; sessionHeadMoved = false; sessionHasNewCommits = false
        shallowBoundary = []; workingTree = nil
        watchTask?.cancel(); watchTask = nil
        if let store, await store.isReadOnly {
            // §10b: a read-only database still shows the reviews it has (M2-25).
            repoID = try? await store.existingRepository(identity: repo.identity)
        } else {
            repoID = try? await store?.repository(identity: repo.identity, displayName: repo.displayName, path: repo.url.path)
        }
        await reloadSessions()
        recents.opened(RecentRepositories.Item(identity: repo.identity, displayName: repo.displayName,
                                               path: repo.url.path, openedAt: Date()))
        if let paths { try? recents.save(to: paths.recentRepositories) }
        defaults.set(repo.url.path, forKey: PreferenceKey.lastRepository)
        refs = (try? await repo.backend.refs()) ?? []
        if let ext = repo.backend as? any ExtendedGitBackend {
            shallowBoundary = (try? await ext.shallowBoundary()) ?? []
        }
        guard gen == generation else { return }
        await loadCommits(reset: true)
        if watchesRepository, gen == generation { await startWatching(repo, gen: gen) }
    }

    // MARK: Auto refresh (M2-09)

    /// Watches the repository's git directory and reloads history when refs or HEAD move. The
    /// working tree is watched too while uncommitted changes are shown (§4.6).
    private func startWatching(_ repo: OpenedRepository, gen: Int) async {
        #if canImport(CoreServices)
        let worktree = workingTree != nil
        guard let info = try? await repo.backend.repositoryInfo(), gen == generation,
              worktree == (workingTree != nil) else { return }
        watchTask?.cancel()
        let watcher = RepoWatcher(layout: RepoLayout(topLevel: info.topLevel.path, gitDir: info.gitDir.path,
                                                     commonDir: info.commonDir.path), watchWorkingTree: worktree)
        watchTask = Task { [weak self] in
            for await batch in watcher.changes {
                guard let self, gen == self.generation else { break }
                await self.repositoryChanged(batch)
            }
            watcher.stop()
        }
        #endif
    }

    /// Reloads what a batch of changes affects (US-10): the history, keeping the selected commit
    /// and its review (with any comment being written) when that commit is still listed; the
    /// branch list; and, for an open range review, whether its head branch moved.
    public func repositoryChanged(_ changes: Set<RepoChange>) async {
        guard let repo = repository else { return }
        // §4.8 "仓库被移动或删除": close the window's repository, keep its reviews.
        if !FileManager.default.fileExists(atPath: repo.url.path) { closeMissingRepository(); return }
        if let wt = workingTree, !changes.isDisjoint(with: [.indexChanged, .worktreeChanged, .headMoved, .refsChanged]) {
            await wt.reload()
        }
        guard changes.contains(.refsChanged) || changes.contains(.headMoved) else { return }
        let gen = generation
        refs = (try? await repo.backend.refs()) ?? refs
        guard gen == generation else { return }
        await refreshHistory()
        guard gen == generation else { return }
        await reloadSessions()
        if let session = activeSession, let review, let backend = repo.backend as? any ExtendedGitBackend,
           let head = try? await backend.resolve(session.headRef), gen == generation {
            sessionHasNewCommits = head != review.commit.oid
        }
    }

    /// Reloads as many commits as are listed now, so the selection stays in the list.
    private func refreshHistory() async {
        guard let repo = repository else { return }
        let gen = generation
        do {
            let limit = max(Self.pageSize, commits.count)
            let page = try await repo.backend.log([revision], paths: pathspecs, skip: 0, limit: limit)
            guard gen == generation else { return }
            let known = statuses
            let listed = Set(page.map(\.oid))
            commits = page
            searchIndex = CommitSearch(page)
            statuses = known.filter { listed.contains($0.key) }
            hasMore = page.count == limit
            if activeSession == nil, workingTree == nil, selection.map({ !listed.contains($0) }) ?? true {
                selection = page.first?.oid
            }
            await loadStatuses(page.filter { known[$0.oid] == nil })
        } catch {
            // The next change or ⌘R tries again; a half-written ref is not worth an alert.
        }
    }

    /// Reopens the active range review at its head branch's newest commit.
    public func reloadSession() async {
        guard let session = activeSession else { return }
        await open(session: session)
    }

    /// The user's answer to `prompt.trust`.
    public func answerTrust(_ decision: RepositoryOpener.Decision) async {
        guard let url else { return }
        await open(url, decision: decision, trustOwnerForSession: trustOwner)
    }

    /// The user's answer to `prompt.ownership`.
    public func trustOwnerForThisSession() async {
        guard let url else { return }
        await open(url, trustOwnerForSession: true)
    }

    public func dismissPrompt() {
        prompt = nil
        if repository == nil { url = nil }
    }

    /// Takes a repository off the recent list.
    public func forget(_ item: RecentRepositories.Item) {
        recents.remove(identity: item.identity)
        if let paths { try? recents.save(to: paths.recentRepositories) }
    }

    public func dismissError() {
        errorMessage = nil; errorTitle = nil; problem = nil; retryAction = nil; gitSetupShown = false
    }

    // MARK: Problems (M2-23)

    /// Shows a problem in the error alert (or the git setup guide). `retry` is what "Try Again"
    /// does; the code goes to the log.
    func report(_ p: Problem, retry: (@MainActor () async -> Void)? = nil) {
        AppLog.error(.ui, code: p.code, "shown: \(p.title)")
        problem = p
        retryAction = p.actions.contains(.retry) || p.isGitSetup ? retry : nil
        errorTitle = p.title
        errorMessage = p.message
    }

    /// "Try Again" on the current problem.
    public func retry() async {
        let action = retryAction
        dismissError()
        await action?()
    }

    /// Settings > Git > git path, chosen from the git setup guide; opens the folder again.
    public func useGit(at url: URL) async {
        defaults.set(url.path, forKey: SettingsKey.gitPath)
        await retry()
    }

    /// The folder of a moved repository: opens it there. Its reviews follow it, because they
    /// are kept by repository identity, not by path.
    public func relocate(identity: String, to url: URL) async {
        dismissError()
        await open(url)
        if let repo = repository, repo.identity != identity {
            noticeTitle = L("A different repository")
            notice = L("This folder holds another repository, so it was opened as a new one. The moved one is still in the recent list.")
        }
    }

    /// Takes the recent-list entry of a problem away.
    public func forget(identity: String) {
        dismissError()
        recents.remove(identity: identity)
        if let paths { try? recents.save(to: paths.recentRepositories) }
    }

    /// Whether a recent repository's folder is still there; missing ones are shown greyed.
    public func isAvailable(_ item: RecentRepositories.Item) -> Bool {
        FileManager.default.fileExists(atPath: item.path)
    }

    /// The repository folder disappeared while open.
    func closeMissingRepository() {
        guard let repo = repository else { return }
        generation += 1
        watchTask?.cancel(); watchTask = nil
        repository = nil; url = nil
        commits = []; statuses = [:]; refs = []; searchIndex.removeAll(); hasMore = false
        sessions = []; activeSession = nil; shallowBoundary = []; workingTree = nil
        selection = nil; review = nil
        report(ProblemGuide.problem(for: RepositoryMissing(path: repo.url.path, identity: repo.identity), url: repo.url))
    }

    public func dismissNotice() { notice = nil; noticeTitle = nil }

    // MARK: History (M1-12)

    /// Shows a branch, tag, commit or range.
    public func show(revision: String) async {
        let r = revision.trimmingCharacters(in: .whitespaces)
        self.revision = r.isEmpty ? "HEAD" : r
        await loadCommits(reset: true)
    }

    /// The next page of history, when the list scrolls to its end.
    public func loadMore() async {
        guard hasMore, !loadingMore else { return }
        await loadCommits(reset: false)
    }

    private func loadCommits(reset: Bool) async {
        guard let repo = repository else { return }
        let gen = generation
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await repo.backend.log([revision], paths: pathspecs, skip: reset ? 0 : commits.count,
                                                  limit: Self.pageSize)
            guard gen == generation else { return }
            if reset {
                commits = page; statuses = [:]; searchIndex = CommitSearch(page)
            } else {
                commits += page; searchIndex.append(page)
            }
            hasMore = page.count == Self.pageSize
            if reset, selection == nil || !commits.contains(where: { $0.oid == selection }) { selection = commits.first?.oid }
            await loadStatuses(page)
        } catch {
            guard gen == generation else { return }
            if reset { commits = []; hasMore = false; searchIndex.removeAll() }
            let info = try? await repo.backend.repositoryInfo()
            report(ProblemGuide.problem(for: error, url: repo.url, gitDir: info?.gitDir),
                   retry: { [weak self] in await self?.loadCommits(reset: reset) })
        }
    }

    private func loadStatuses(_ page: [Commit]) async {
        guard let store, let repoID else { return }
        for c in page {
            if let s = try? await store.status(repo: repoID, commit: c.oid), s != .unreviewed { statuses[c.oid] = s }
        }
    }

    // MARK: Review

    private func select() {
        activeSession = nil; sessionHeadMoved = false; sessionHasNewCommits = false
        closeWorkingTree()
        guard let repo = repository, let oid = selection, let commit = commits.first(where: { $0.oid == oid }) else {
            review = nil; return
        }
        let r = CommitReview(commit: commit, repo: repo, store: store, repoID: repoID, layout: layout, author: author,
                             settings: settings, diffCache: diffCache, statusChanged: { [weak self] oid, s in self?.statuses[oid] = s })
        r.isShallowBoundary = shallowBoundary.contains(commit.oid)
        review = r
        r.start()
    }

    /// J and K: the next or previous commit in the list.
    public func moveSelection(by delta: Int) {
        let list = visibleCommits
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.oid == selection } ?? (delta > 0 ? -1 : list.count)
        selection = list[max(0, min(list.count - 1, i + delta))].oid
    }

    // MARK: Uncommitted changes (M2-10, US-11)

    /// Shows the working tree and the index in place of a commit, and watches the working tree
    /// while they are shown. Choosing a commit or a range review goes back.
    public func showWorkingTree() async {
        guard let repo = repository else { return }
        if let wt = workingTree { await wt.reload(); return }
        selection = nil
        review = nil; activeSession = nil; sessionHeadMoved = false; sessionHasNewCommits = false
        let wt = WorkingTreeReview(repo: repo, layout: layout, settings: settings)
        workingTree = wt
        rewatch()
        await wt.reload()
    }

    private func closeWorkingTree() {
        guard workingTree != nil else { return }
        workingTree = nil
        rewatch()
    }

    /// Starts watching again, with or without the working tree as `workingTree` needs.
    private func rewatch() {
        guard watchesRepository, let repo = repository else { return }
        let gen = generation
        Task { await self.startWatching(repo, gen: gen) }
    }

    // MARK: Review sessions (M2-03)

    /// Short names of branches and tags, for choosing what a range review compares.
    public var refNames: [String] {
        let prefixes = ["refs/heads/", "refs/remotes/", "refs/tags/"]
        var seen = Set<String>()
        return refs.compactMap { ref -> String? in
            guard !ref.name.hasSuffix("/HEAD"), let p = prefixes.first(where: { ref.name.hasPrefix($0) }) else { return nil }
            let name = String(ref.name.dropFirst(p.count))
            return seen.insert(name).inserted ? name : nil
        }
    }

    private func reloadSessions() async {
        guard let store, let repoID else { sessions = []; return }
        sessions = (try? await store.sessions(repo: repoID)) ?? []
    }

    /// Opens the range review `base...head` (design plan §7.2): the changes on `head` since it
    /// left `base`, which is what `git diff base...head` shows. The session is found by its ref
    /// names, so reopening it after the branch moved keeps its comments and viewed marks.
    public func openSession(base: String, head: String) async {
        let base = base.trimmingCharacters(in: .whitespaces), head = head.trimmingCharacters(in: .whitespaces)
        guard let repo = repository, !base.isEmpty, !head.isEmpty else { return }
        guard let store, let repoID else { errorTitle = L("Can't open this review"); errorMessage = L("Review sessions need the review database."); return }
        guard let backend = repo.backend as? any ExtendedGitBackend else {
            errorTitle = L("Can't open this review"); errorMessage = L("This repository can't compare branches."); return
        }
        let gen = generation
        do {
            let baseOid = try await backend.resolve(base)
            let headOid = try await backend.resolve(head)
            guard let mergeBase = try await backend.mergeBase(baseOid, headOid) else {
                guard gen == generation else { return }
                errorTitle = L("Can't open this review"); errorMessage = L("“%@” and “%@” share no history.", base, head); return
            }
            guard let headCommit = try await backend.log([headOid.hex], paths: [], skip: 0, limit: 1).first else {
                throw GitError.corrupt("no commit at \(headOid.hex)")
            }
            let found = try await store.session(repo: repoID, kind: .range, base: base, head: head)
            let moved = found.headOid != nil && found.headOid != headOid.hex
            try await store.recordOpened(base: mergeBase, head: headOid, session: found.id)
            guard gen == generation else { return }
            await reloadSessions()
            let record = sessions.first { $0.id == found.id } ?? found
            selection = nil
            closeWorkingTree()
            activeSession = record
            sessionHeadMoved = moved
            sessionHasNewCommits = false
            let r = CommitReview(session: record, head: headCommit, mergeBase: mergeBase, repo: repo, store: store,
                                 repoID: repoID, layout: layout, author: author, settings: settings, diffCache: diffCache)
            r.sessionStatusChanged = { [weak self] id, s in self?.sessionStatusDidChange(id, s) }
            review = r
            r.start()
        } catch {
            guard gen == generation else { return }
            var p = ProblemGuide.problem(for: error, url: repo.url)
            p.title = L("Can't open this review")
            report(p, retry: { [weak self] in await self?.openSession(base: base, head: head) })
        }
    }

    /// Opens a saved session again.
    public func open(session: ReviewSessionRecord) async {
        await openSession(base: session.baseRef, head: session.headRef)
    }

    /// Deletes a session with its comments and viewed marks.
    public func delete(session: ReviewSessionRecord) async {
        guard let store else { return }
        do { try await store.deleteSession(session.id) } catch {
            errorMessage = String(describing: error); return
        }
        if activeSession?.id == session.id {
            activeSession = nil; sessionHeadMoved = false; sessionHasNewCommits = false; review = nil
        }
        await reloadSessions()
    }

    private func sessionStatusDidChange(_ id: Int64, _ status: ReviewStatus) {
        if let i = sessions.firstIndex(where: { $0.id == id }) { sessions[i].status = status }
        if activeSession?.id == id { activeSession?.status = status }
    }

    // MARK: Export and import (M2-15)

    /// What a review is exported as.
    public enum ExportFormat: Sendable {
        /// For reading, grouped by file with the commented code (§7.6).
        case markdown
        /// For keeping or moving to another Mac; can be imported again.
        case json
    }

    /// The version written into JSON exports.
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// Shows a message in the error alert.
    public func show(error: any Error) {
        errorTitle = L("Can't export or import reviews")
        errorMessage = (error as? ReviewExport.ImportError)?.localizedMessage
            ?? (error as? NotesError).map(Self.message) ?? String(describing: error)
    }

    static func message(_ e: NotesError) -> String {
        switch e {
        case .noIdentity:
            L("git needs your name and email to write a note. Set them with git config user.name and git config user.email, then try again.")
        case .tooLarge(let bytes, let limit):
            L("The note on this commit is %@, more than the %@ ZoxDiffDesk reads.",
              ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file),
              ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .file))
        }
    }

    /// The commit or session on screen as a file, with a file name to suggest.
    public func exportCurrent(_ format: ExportFormat) async throws -> (data: Data, name: String) {
        guard let review, let store, let repoID else { throw ExportFailure.nothingToExport }
        let doc: ReviewExport
        let name: String
        if let s = review.session {
            doc = try await store.export(session: s.id, appVersion: Self.appVersion)
            name = "\(s.baseRef)...\(s.headRef)".replacingOccurrences(of: "/", with: "-")
        } else {
            doc = try await store.export(repo: repoID, commit: review.commit.oid, appVersion: Self.appVersion)
            name = String(review.commit.oid.hex.prefix(10))
        }
        switch format {
        case .json:
            return (try doc.jsonData(), "review-\(name).json")
        case .markdown:
            let snippets = await review.snippets(for: doc.reviews.flatMap(\.threads))
            let text = ReviewMarkdown.render(doc, template: markdownTemplate()) { _, t in snippets[SnippetKey(t)] }
            return (Data(text.utf8), "review-\(name).md")
        }
    }

    /// Every review of the open repository as JSON, for keeping or moving to another Mac.
    public func exportAll() async throws -> (data: Data, name: String) {
        guard let store, let repoID, let repo = repository else { throw ExportFailure.nothingToExport }
        let doc = try await store.exportAll(repo: repoID, appVersion: Self.appVersion)
        return (try doc.jsonData(), "reviews-\(repo.displayName).json")
    }

    /// Adds the reviews in a JSON export, then shows them (US-15).
    @discardableResult
    public func importReviews(from data: Data) async throws -> ImportSummary {
        try await importDocument(try ReviewExport.decode(data))
    }

    /// Adds the reviews of an export that has been read and checked, then shows them.
    @discardableResult
    func importDocument(_ doc: ReviewExport) async throws -> ImportSummary {
        guard let store else { throw ExportFailure.nothingToExport }
        let summary = try await store.importReviews(doc)
        noticeTitle = L("Import finished")
        notice = L("Imported %d reviews: %d comment threads with %d comments, and %d viewed files.",
                   summary.reviews, summary.threads, summary.comments, summary.viewed)
        guard repository != nil else { return summary }
        await reloadSessions()
        statuses = [:]
        await loadStatuses(commits)
        if let s = activeSession {
            await openSession(base: s.baseRef, head: s.headRef)
        } else {
            select()
        }
        return summary
    }

    // MARK: git notes (1.1-06, US-15b)

    /// The largest note that is read; a larger one is refused before it is loaded.
    public static let noteLimit = 8 << 20

    /// The backend, when the open commit's review can go to and from `git notes`: a single
    /// commit (not a range or the working tree) in a repository git can write notes in.
    var notesBackend: (any NotesGitBackend)? {
        guard let review, review.session == nil else { return nil }
        return repository?.backend as? any NotesGitBackend
    }

    /// True when the Review menu's git notes items can be used.
    public var canUseNotes: Bool { notesBackend != nil }

    /// Why a note could not be read.
    public enum NotesFailure: Error, CustomStringConvertible {
        /// The commit has no ZoxDiffDesk note.
        case noNote
        /// The note holds no review of this commit.
        case otherCommit

        public var description: String {
            switch self {
            case .noNote: L("This commit has no review note.")
            case .otherCommit: L("The note on this commit holds no review of it.")
            }
        }
    }

    /// Writes the open commit's review to `refs/notes/zoxdiffdesk` on that commit, in the JSON
    /// export format, replacing a note already there. Returns the number of threads written.
    @discardableResult
    public func exportToNotes() async throws -> Int {
        guard let review, let store, let repoID, let backend = notesBackend else { throw ExportFailure.nothingToExport }
        let doc = try await store.export(repo: repoID, commit: review.commit.oid, appVersion: Self.appVersion)
        try await backend.setNote(ref: CLIGitBackend.notesRef, on: review.commit.oid, data: try doc.jsonData())
        let threads = doc.reviews.reduce(0) { $0 + $1.threads.count }
        noticeTitle = L("Review saved to git notes")
        notice = L("Wrote %d comment threads to refs/notes/zoxdiffdesk. Notes are shared only when you push that ref.", threads)
        return threads
    }

    /// Reads the note on the open commit and adds its review. Only the review of this very
    /// commit is taken, and it goes to the open repository whatever the note names.
    @discardableResult
    public func importFromNotes() async throws -> ImportSummary {
        guard let review, let repository, let backend = notesBackend else { throw ExportFailure.nothingToExport }
        let commit = review.commit.oid
        guard let data = try await backend.note(ref: CLIGitBackend.notesRef, on: commit, limit: Self.noteLimit) else {
            throw NotesFailure.noNote
        }
        var doc = try ReviewExport.decode(data)
        doc.repository = ReviewExport.Repository(identity: repository.identity, displayName: repository.displayName)
        doc.reviews = doc.reviews.filter { $0.kind == .commit && $0.commit?.lowercased() == commit.hex }
        guard !doc.reviews.isEmpty else { throw NotesFailure.otherCommit }
        return try await importDocument(doc)
    }

    /// Why nothing could be exported.
    public enum ExportFailure: Error, CustomStringConvertible {
        case nothingToExport
        public var description: String { L("Open a commit or a review session first.") }
    }

    /// The Markdown wording in the app's language.
    /// The export template: the one set in Settings, or the built-in one in the app's language.
    func markdownTemplate() -> MarkdownTemplate {
        AppSettings.exportTemplate(defaults) ?? Self.defaultMarkdownTemplate()
    }

    /// Saves the Markdown export template; the built-in one is stored as nothing.
    public func setMarkdownTemplate(_ t: MarkdownTemplate) {
        AppSettings.setExportTemplate(t == Self.defaultMarkdownTemplate() ? nil : t, defaults)
    }

    static func defaultMarkdownTemplate() -> MarkdownTemplate {
        MarkdownTemplate(
            document: "# " + L("Code review: %@", "{{repository}}") + "\n\n" + L("Exported %@.", "{{date}}") + "\n",
            review: "## {{title}}\n\n**" + L("Status:") + "** {{status}} · **" + L("Files viewed:") + "** {{viewed}} · **"
                + L("Unresolved:") + "** " + L("%@ of %@", "{{unresolved}}", "{{threads}}") + "\n",
            file: "### `{{path}}`\n",
            thread: "**" + L("Line %@", "{{lines}}") + "** ({{side}}){{state}}\n\n{{snippet}}",
            comment: "> **{{author}}** · {{date}}\n>\n{{body}}\n",
            statusNames: Dictionary(uniqueKeysWithValues: ReviewStatus.allCases.map { ($0.rawValue, StatusBadge.title($0)) }),
            oldSide: L("old side"), newSide: L("new side"), resolved: " · " + L("Resolved"), open: "")
    }
}

/// A thread's place, for looking up its code when exporting.
struct SnippetKey: Hashable {
    var path: String, side: String, start: Int, end: Int
    init(_ t: ReviewExport.Thread) { path = t.path; side = t.side; start = t.lineStart; end = t.lineEnd }
}

extension ReviewExport.ImportError {
    /// The message in the app's language.
    var localizedMessage: String {
        switch self {
        case .unreadable: L("This file is not a ZoxDiffDesk review export, or it is damaged.")
        case .newerVersion(let found, let supported):
            L("This export uses format %d; this version of ZoxDiffDesk reads up to format %d. Update the app to import it.", found, supported)
        case .olderVersion(let found, _):
            L("This export uses format %d, which this version of ZoxDiffDesk no longer reads.", found)
        }
    }
}
