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
        }
    }

    /// The diagnostic report on screen ("帮助 > 生成诊断包", M2-24).
    public var diagnosticReport: DiagnosticReportResult?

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
    public func backups() -> [BackupInfo] {
        guard let url = store?.url else { return [] }
        return ReviewStore.backups(for: url)
    }

    /// "设置 > 数据 > 从备份恢复": replaces the database with a backup, keeping the current one
    /// as `replaced-<time>.sqlite`, then opens the repository again.
    public func restore(_ backup: BackupInfo) async {
        guard let old = store, let url = old.url else { return }
        do {
            try await old.close()
        } catch {
            errorTitle = L("Can't restore the backup"); errorMessage = error.localizedDescription; return
        }
        store = nil
        let source = backup.url
        do {
            let restored = try await Task.detached { try ReviewStore.restore(source, to: url).store }.value
            store = restored
            noticeTitle = L("Backup restored")
            notice = L("Reviews were restored from %@.", source.lastPathComponent)
        } catch {
            store = try? ReviewStore(url: url)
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
    }

    /// The model the app uses: review data and the recent list in Application Support.
    public static func live() -> RepositoryModel {
        let paths = AppPaths.standard
        try? FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true)
        configureLogging(paths: paths, defaults: .standard)
        let store = try? ReviewStore(url: paths.reviewDatabase)
        // The day's backup (M2-25), in the background; reviews go on while it runs.
        AppSettings.migrate(.standard)
        // A database that fails quick_check is not copied over a good backup.
        if let store {
            Task.detached(priority: .background) {
                if (try? await store.quickCheck()) == true { _ = try? await store.dailyBackup() }
            }
        }
        return RepositoryModel(store: store, paths: paths, watch: true)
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

    /// Reopens the repository that was open when the app quit (M1-10).
    public func restoreLast() async {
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
        prompt = nil; errorMessage = nil; opening = true
        trustOwner = trustOwnerForSession
        defer { if gen == generation { opening = false } }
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
            errorMessage = Self.message(for: error, url: url)
            if repository == nil { self.url = nil }
        }
    }

    private func didOpen(_ repo: OpenedRepository, gen: Int) async {
        repository = repo
        url = repo.url
        commits = []; statuses = [:]; refs = []; review = nil; selection = nil; revision = "HEAD"
        searchIndex.removeAll(); searchText = ""; pathFilter = ""
        sessions = []; activeSession = nil; sessionHeadMoved = false; sessionHasNewCommits = false
        watchTask?.cancel(); watchTask = nil
        repoID = try? await store?.repository(identity: repo.identity, displayName: repo.displayName, path: repo.url.path)
        await reloadSessions()
        recents.opened(RecentRepositories.Item(identity: repo.identity, displayName: repo.displayName,
                                               path: repo.url.path, openedAt: Date()))
        if let paths { try? recents.save(to: paths.recentRepositories) }
        defaults.set(repo.url.path, forKey: PreferenceKey.lastRepository)
        refs = (try? await repo.backend.refs()) ?? []
        guard gen == generation else { return }
        await loadCommits(reset: true)
        if watchesRepository, gen == generation { await startWatching(repo, gen: gen) }
    }

    // MARK: Auto refresh (M2-09)

    /// Watches the repository's git directory and reloads history when refs or HEAD move.
    private func startWatching(_ repo: OpenedRepository, gen: Int) async {
        #if canImport(CoreServices)
        guard let info = try? await repo.backend.repositoryInfo(), gen == generation else { return }
        let watcher = RepoWatcher(layout: RepoLayout(topLevel: info.topLevel.path, gitDir: info.gitDir.path,
                                                     commonDir: info.commonDir.path), watchWorkingTree: false)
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
        guard let repo = repository, changes.contains(.refsChanged) || changes.contains(.headMoved) else { return }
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
            if activeSession == nil, selection.map({ !listed.contains($0) }) ?? true {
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

    public func dismissError() { errorMessage = nil; errorTitle = nil }

    public func dismissNotice() { notice = nil; noticeTitle = nil }

    static func message(for error: any Error, url: URL) -> String {
        switch error as? GitError {
        case .notARepository?: L("“%@” is not a git repository.", url.lastPathComponent)
        case .notFound?: L("git was not found. Install the Xcode command line tools and try again.")
        case .versionTooOld(let found, let required)?: L("git %@ is too old; ZoxDiffDesk needs %@ or later.", "\(found)", "\(required)")
        case let e?: e.description
        case nil: String(describing: error)
        }
    }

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
            errorMessage = Self.message(for: error, url: repo.url)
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
        guard let repo = repository, let oid = selection, let commit = commits.first(where: { $0.oid == oid }) else {
            review = nil; return
        }
        let r = CommitReview(commit: commit, repo: repo, store: store, repoID: repoID, layout: layout, author: author,
                             settings: settings, statusChanged: { [weak self] oid, s in self?.statuses[oid] = s })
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
            activeSession = record
            sessionHeadMoved = moved
            sessionHasNewCommits = false
            let r = CommitReview(session: record, head: headCommit, mergeBase: mergeBase, repo: repo, store: store,
                                 repoID: repoID, layout: layout, author: author, settings: settings)
            r.sessionStatusChanged = { [weak self] id, s in self?.sessionStatusDidChange(id, s) }
            review = r
            r.start()
        } catch {
            guard gen == generation else { return }
            errorTitle = L("Can't open this review")
            errorMessage = Self.message(for: error, url: repo.url)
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
        errorMessage = (error as? ReviewExport.ImportError)?.localizedMessage ?? String(describing: error)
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
        guard let store else { throw ExportFailure.nothingToExport }
        let summary = try await store.importReviews(try ReviewExport.decode(data))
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
