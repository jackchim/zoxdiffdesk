import DiffCore
import DiffUI
import Foundation
import GitKit
import Highlight
import Observation
import ReviewStore
import SwiftUI

/// Everything about the selected commit's diff: files, rows for the current layout, review
/// state (viewed files, status, comment threads) and progressive decorations (M1-11 to M1-18).
///
/// git is called once per commit, when the diff loads, and again only for blobs (highlighting
/// and expanding context). Layout, folding, viewed marks and comments only rebuild rows.
@MainActor @Observable
public final class CommitReview: DiffTableSource {
    /// A comment being written that is not saved yet; shown as a thread row with a negative id.
    public struct Draft: Hashable, Sendable {
        public var file: Int
        public var side: DiffSide
        public var lines: ClosedRange<Int>
        public var text = ""
    }

    /// The commit under review; for a session, the head commit.
    public let commit: Commit
    /// The diff's old side: the first parent, or for a session the merge base.
    public let parent: ObjectID?
    /// The range session this review shows (M2-03); nil for a single commit.
    public let session: ReviewSessionRecord?

    public private(set) var files: [FileDiff] = []
    public private(set) var loading = true
    public private(set) var errorMessage: String?
    /// Why the diff could not be read, with what to do (M2-23); set with `errorMessage`.
    public private(set) var problem: Problem?
    /// A file of this diff that git could not read; the others are shown (§4.8: a local failure
    /// does not spread).
    public struct UnreadableFile: Hashable, Sendable {
        public var path: String
        public var problem: Problem
    }
    public private(set) var unreadableFiles: [UnreadableFile] = []
    /// The commit is at the edge of a shallow clone: its parents are not here, so it is shown
    /// as a root commit (§4.8).
    public var isShallowBoundary = false
    /// Why the last change could not be saved (§4.8 "数据库忙或磁盘已满"). What was typed stays
    /// on screen and is saved again by itself.
    public private(set) var saveProblem: Problem?
    /// A write that failed and is tried again.
    enum PendingWrite: Hashable { case draft(ThreadID), reply(ThreadID), edit(Int64) }
    @ObservationIgnored private var pendingWrites: [PendingWrite] = []
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    /// How long to wait before saving again after the disk was full or the database busy.
    static var saveRetryInterval: Duration = .seconds(5)
    public var layout: DisplayRowBuilder.Layout { didSet { if layout != oldValue { rebuild() } } }
    /// File tree filter (substring or glob).
    public var filter = "" { didSet { tree = FileTree(files: files, filter: filter) } }
    /// The merge's combined diff (1.1-03), made the first time it is shown.
    public private(set) var combined: CombinedReview?
    /// Show the combined diff of a merge in place of the diff against its first parent.
    public var showCombined = false {
        didSet {
            guard showCombined, combined == nil, canShowCombined else { return }
            let c = CombinedReview(commit: commit, repo: repo, options: options)
            combined = c
            c.start()
        }
    }
    /// The image comparison sheet's contents (1.1-07), or nil when it is closed.
    public var imageComparison: ImageComparison?
    /// A single merge commit (not a range) whose combined diff can be read.
    public var canShowCombined: Bool {
        session == nil && CombinedReview.isAvailable(for: commit, backend: repo.backend)
    }
    public private(set) var tree = FileTree(files: [])
    public private(set) var rows: [DisplayRow] = []
    /// Bumped whenever rows or files change.
    public private(set) var version = 0
    /// Bumped whenever any file's decorations change.
    public private(set) var decorationsTick = 0
    public private(set) var scrollRequest: DiffScrollRequest?
    /// The file at the top of the diff.
    public private(set) var currentFile: Int?
    public private(set) var status: ReviewStatus = .unreviewed
    /// Viewed files: path → blob recorded when marked.
    public private(set) var viewed: [String: String?] = [:]
    public private(set) var threads: [ThreadRecord] = []
    public private(set) var comments: [ThreadID: [CommentRecord]] = [:]
    public var drafts: [ThreadID: Draft] = [:]
    /// A comment editor the user can open.
    enum CommentEditorID: Hashable { case draft(ThreadID), edit(Int64) }
    /// The editor just opened, until it has the keyboard. Cleared then, so that redrawing its
    /// row never takes the keyboard from somewhere else.
    private(set) var keyboardRequest: CommentEditorID?
    /// Reply text being typed under each thread (kept here so redrawn rows keep it).
    public var replies: [ThreadID: String] = [:]
    /// Comments being edited, with their new text.
    public var edits: [Int64: String] = [:]
    /// Resolved threads the user opened again to read.
    public private(set) var expandedResolved: Set<ThreadID> = []
    /// Number of times the diff itself was asked of git (M1-14 acceptance: switching views
    /// does not call git again).
    public private(set) var diffCalls = 0
    /// Find in diff (M2-13): whether the find bar is up, what it looks for and its hits.
    public private(set) var findBarShown = false
    /// Bumped each time ⌘F asks the find field for focus.
    public private(set) var findFocusToken = 0
    public private(set) var findQuery = ""
    public private(set) var findMatches: [FindMatch] = []
    /// The hit ⌘G last moved to.
    public private(set) var findIndex: Int?
    @ObservationIgnored private var foundByLine: [LineRef: [Range<Int>]] = [:]

    let repo: OpenedRepository
    private let store: ReviewStore?
    private let repoID: Int64?
    private let author: String
    /// What git is asked for (settings: context, whitespace, algorithm, renames).
    private let options: DiffOptions
    /// Moves the review status by itself as the state chart says (setting "自动状态").
    private let autoStatus: Bool
    /// Parsed diffs of commits seen recently (M3-10); nil reads git every time.
    private let diffCache: ParsedDiffCache?
    private let statusChanged: @MainActor (ObjectID, ReviewStatus) -> Void
    @ObservationIgnored private var collapsed: Set<Int> = []
    @ObservationIgnored private var peeked: Set<Int> = []
    @ObservationIgnored private var forceShow: Set<Int> = []
    /// LFS pointers and gitlinks the user asked to see as text (1.1-01, 1.1-02).
    @ObservationIgnored private var pointerText: Set<Int> = []
    /// Submodule histories read for this diff's gitlinks (1.1-02).
    @ObservationIgnored private var submoduleLogs: [Int: SubmoduleLog] = [:]
    /// Lock files and `linguist-generated` files, folded when the commit opens (M2-06).
    @ObservationIgnored private var generated: Set<Int> = []
    @ObservationIgnored private var topRow = 0
    @ObservationIgnored private var scrollToken = 0
    @ObservationIgnored private var nextDraft: ThreadID = -1
    @ObservationIgnored private var threadVersions: [ThreadID: Int] = [:]
    @ObservationIgnored private var syntax: [Int: (old: HighlightedText?, new: HighlightedText?)] = [:]
    @ObservationIgnored private var emphasis: [Int: [Int: [Int: [Range<Int>]]]] = [:]
    @ObservationIgnored private var decoVersions: [Int: Int] = [:]
    @ObservationIgnored private var encodings: [Int: DetectedEncoding] = [:]
    @ObservationIgnored private var encodingChoices: [String: String] = [:]
    @ObservationIgnored private var attributes: [String: String] = [:]
    @ObservationIgnored private var newSides: [Int: [ArraySlice<UInt8>]] = [:]
    @ObservationIgnored private var oldSides: [Int: [ArraySlice<UInt8>]] = [:]
    /// Session comments: the line each one is shown at now, after relocation (§5.6). A session
    /// thread missing here is outdated.
    @ObservationIgnored private var anchoredLines: [ThreadID: Int] = [:]
    /// Called after the status of a session changes.
    @ObservationIgnored var sessionStatusChanged: (@MainActor (Int64, ReviewStatus) -> Void)?
    @ObservationIgnored private var decorating: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    private let decoding = TextDecoding(preferredLanguage: Locale.preferredLanguages.first ?? "en")

    /// Shared across commits so a file seen twice is parsed once.
    nonisolated static let highlighter = Highlighter()

    init(commit: Commit, repo: OpenedRepository, store: ReviewStore?, repoID: Int64?, layout: DisplayRowBuilder.Layout,
         author: String, settings: AppSettings = AppSettings(), diffCache: ParsedDiffCache? = nil,
         statusChanged: @escaping @MainActor (ObjectID, ReviewStatus) -> Void) {
        self.commit = commit
        self.diffCache = diffCache
        options = settings.diffOptions; autoStatus = settings.autoStatus
        parent = commit.parents.first
        session = nil
        self.repo = repo; self.store = store; self.repoID = repoID; self.layout = layout
        self.author = author; self.statusChanged = statusChanged
    }

    /// A range session (M2-03): the diff from `mergeBase` to `head`, which is what
    /// `git diff base...head` shows.
    init(session: ReviewSessionRecord, head: Commit, mergeBase: ObjectID?, repo: OpenedRepository, store: ReviewStore?,
         repoID: Int64?, layout: DisplayRowBuilder.Layout, author: String, settings: AppSettings = AppSettings(),
         diffCache: ParsedDiffCache? = nil) {
        commit = head
        self.diffCache = diffCache
        options = settings.diffOptions; autoStatus = settings.autoStatus
        parent = mergeBase
        self.session = session
        self.repo = repo; self.store = store; self.repoID = repoID; self.layout = layout
        self.author = author; self.statusChanged = { _, _ in }
        status = session.status
    }

    // MARK: Loading

    /// Starts loading, once.
    public func start() {
        if loadTask == nil { loadTask = Task { await self.load() } }
    }

    /// Waits until the diff and the review state are loaded.
    public func loaded() async {
        start()
        await loadTask?.value
    }

    /// Loads the diff and the review state. Decorations follow in the background.
    private func load() async {
        loading = true
        do {
            var out: [FileDiff] = []
            // A commit's diff never changes: a commit seen recently comes from the cache (M3-10).
            let cacheKey = ParsedDiffCache.Key(repository: repo.identity, path: repo.url.path, parent: parent,
                                               commit: commit.oid, options: options)
            // Large files arrive with only their hunk headers; "load diff" parses them (§6.2).
            do {
                if let cached = diffCache?.files(for: cacheKey) {
                    out = cached
                } else {
                    diffCalls += 1
                    for try await f in repo.backend.diff(from: parent, to: commit.oid, options: options) {
                        out.append(f)
                    }
                    diffCache?.store(out, for: cacheKey)
                }
            } catch let e as GitError where e.isObjectLevel {
                // A missing or damaged object: read the files one by one so only its file fails.
                guard let ext = repo.backend as? any ExtendedGitBackend else { throw e }
                (out, unreadableFiles) = try await readFileByFile(ext)
            }
            files = out
            if let store, let repoID {
                if let session {
                    viewed = try await store.viewedFiles(session: session.id)
                } else {
                    status = try await store.status(repo: repoID, commit: commit.oid)
                    viewed = try await store.viewedFiles(repo: repoID, commit: commit.oid)
                }
                encodingChoices = try await store.encodings(repo: repoID)
                try await reloadThreads()
            }
            let textPaths = files.filter { !$0.isBinary }.compactMap { $0.raw?.newPath.utf8String }
            if let attrs = repo.encodingAttributes, !textPaths.isEmpty {
                attributes = (try? await attrs(textPaths, commit.oid)) ?? [:]
            }
            for i in files.indices { encodings[i] = detectEncoding(i) }
            await findGeneratedFiles()
            tree = FileTree(files: files, filter: filter)
            await revealThreadLines()
            rebuild()
            await readSubmoduleLogs()
        } catch {
            let p = ProblemGuide.problem(for: error, url: repo.url)
            problem = p
            errorMessage = p.message
        }
        loading = false
        startDecorating()
    }

    /// Reads the history between the two commits of each changed submodule (1.1-02) and shows
    /// it in the summary row. A submodule that cannot be read keeps its two-commit summary.
    private func readSubmoduleLogs() async {
        let logs = await Self.submoduleLogs(for: files, backend: repo.backend)
        guard !logs.isEmpty else { return }
        submoduleLogs = logs
        rebuild()
    }

    /// The submodule history for each gitlink in `files` whose commit moved, by file index.
    nonisolated static func submoduleLogs(for files: [FileDiff], backend: any GitBackend) async -> [Int: SubmoduleLog] {
        guard let sub = backend as? any SubmoduleGitBackend else { return [:] }
        var out: [Int: SubmoduleLog] = [:]
        for (i, file) in files.enumerated() {
            guard let change = file.submoduleChange, let old = change.old, let new = change.new, old != new,
                  let path = file.raw?.newPath else { continue }
            if let log = try? await sub.submoduleLog(path: path, from: old, to: new, limit: 50) { out[i] = log }
        }
        return out
    }

    /// The diff path by path, in batches; a batch that fails is read one path at a time.
    private func readFileByFile(_ ext: any ExtendedGitBackend) async throws -> ([FileDiff], [UnreadableFile]) {
        let paths = try await ext.changedPaths(from: parent, to: commit.oid)
        var out: [FileDiff] = [], bad: [UnreadableFile] = []
        func read(_ batch: [GitPath]) async throws -> [FileDiff] {
            var got: [FileDiff] = []
            for try await f in ext.diff(from: parent, to: commit.oid, options: options, paths: batch) { got.append(f) }
            return got
        }
        var start = 0
        while start < paths.count {
            let batch = Array(paths[start..<min(start + 50, paths.count)])
            start += batch.count
            do {
                out += try await read(batch)
            } catch let e as GitError where e.isObjectLevel {
                for p in batch {
                    do {
                        out += try await read([p])
                    } catch let e as GitError where e.isObjectLevel {
                        bad.append(UnreadableFile(path: p.description, problem: ProblemGuide.problem(for: e, url: repo.url)))
                    }
                }
            }
        }
        return (out, bad)
    }

    /// Folds lock files and `linguist-generated` files (design plan §7.3). The repository's
    /// attribute wins over the built-in list either way.
    private func findGeneratedFiles() async {
        let paths = files.compactMap { $0.raw?.newPath.utf8String }
        var attributes: [String: Bool] = [:]
        if let attrs = repo.generatedAttributes, !paths.isEmpty {
            attributes = (try? await attrs(paths, commit.oid)) ?? [:]
        }
        generated = Set(files.indices.filter { i in
            guard let p = files[i].raw?.newPath.utf8String else { return false }
            return DiffDefaults.isGenerated(path: p, attribute: attributes[p])
        })
        collapsed.formUnion(generated)
    }

    /// True when a file waits for "load diff" (design plan §6.2: over 5,000 changed lines or a
    /// 2 MB patch). Its rows, word highlights and syntax colours are made only once loaded.
    func isHeldBack(_ file: Int) -> Bool {
        DiffDefaults.isLarge(files[file]) && !forceShow.contains(file)
    }

    private func reloadThreads() async throws {
        guard let store, let repoID else { return }
        if let session {
            threads = try await store.threads(session: session.id)
        } else {
            threads = try await store.threads(repo: repoID, commit: commit.oid)
        }
        var c: [ThreadID: [CommentRecord]] = [:]
        for t in threads { if let id = t.id { c[id] = try await store.comments(thread: id) } }
        comments = c
        for id in c.keys { threadVersions[id, default: 0] += 1 }
        if session != nil { await relocateThreads() }
    }

    // MARK: Session comments (M2-03, M2-04)

    /// Finds where each session comment belongs in the files as they are now: at its stored
    /// line if the fingerprint still matches, else at the nearest line that matches; with no
    /// match, or when its file is no longer in the range, it is outdated (design plan §5.6).
    private func relocateThreads() async {
        var lines: [ThreadID: Int] = [:]
        for t in threads {
            guard let id = t.id, let f = fileIndex(path: t.path, side: t.side), files[f].deferred == nil,
                  let text = await sideLines(f, t.side) else { continue }
            switch AnchorFingerprint.relocate(hash: t.anchorHash, line: t.lineEnd, in: text) {
            case .unchanged(let n), .moved(let n): lines[id] = n
            case .outdated: break
            }
        }
        anchoredLines = lines
    }

    /// The line a thread is shown at, or nil when it is outdated.
    func anchorLine(_ t: ThreadRecord) -> Int? {
        guard session != nil else { return t.lineEnd }
        return t.id.flatMap { anchoredLines[$0] }
    }

    /// True for a session comment that no longer matches any line (shown only in the sidebar).
    public func isOutdated(_ id: ThreadID) -> Bool {
        guard session != nil, let t = thread(id) else { return false }
        return anchorLine(t) == nil
    }

    /// Unresolved threads with at least one comment, by path and line (M2-11 sidebar).
    public var unresolvedThreads: [ThreadRecord] {
        threads.filter { t in !t.resolved && (t.id.flatMap { comments[$0] }?.isEmpty == false) }
    }

    /// The first comment of a thread, for summaries.
    public func firstComment(_ id: ThreadID) -> CommentRecord? { comments[id]?.first }

    /// Shows a thread: unfolds its file if needed and scrolls to it.
    public func scroll(toThread id: ThreadID) {
        guard let t = thread(id), let f = fileIndex(path: t.path, side: t.side) else { return }
        if isViewed(f) { peeked.insert(f) } else { collapsed.remove(f) }
        rebuild()
        if let row = rows.firstIndex(of: .thread(id)) {
            scroll(toRow: row)
            currentFile = f
        } else {
            scroll(toFile: f)
        }
    }

    /// All lines of one side of a file: the new blob, or the old one.
    func sideLines(_ f: Int, _ side: DiffSide) async -> [ArraySlice<UInt8>]? {
        if side == .new { return await newSide(f) }
        if let s = oldSides[f] { return s }
        guard let raw = files[f].raw, let oid = ObjectID(hex: raw.oldOID), !oid.isZero,
              let data = try? await repo.backend.blob(oid) else { return nil }
        let lines = ContextExpansion.lines(of: Array(data))
        oldSides[f] = lines
        return lines
    }

    /// The commented lines of each thread that is in this diff, for the Markdown export. A
    /// session comment is quoted where it is now; an outdated one is left without code.
    func snippets(for threads: [ReviewExport.Thread]) async -> [SnippetKey: [String]] {
        var out: [SnippetKey: [String]] = [:]
        for t in threads {
            guard let side = DiffSide(rawValue: t.side), let f = fileIndex(path: t.path, side: side), !files[f].isBinary,
                  let text = await sideLines(f, side) else { continue }
            var end = t.lineEnd
            if session != nil {
                guard let stored = self.threads.first(where: { $0.path == t.path && $0.side == side && $0.lineEnd == t.lineEnd
                                                               && $0.anchorHash == t.anchorHash }),
                      let now = anchorLine(stored) else { continue }
                end = now
            }
            let start = max(1, end - (t.lineEnd - t.lineStart))
            guard end <= text.count else { continue }
            out[SnippetKey(t)] = text[(start - 1)..<end].map { decodeLine($0, file: f) }
        }
        return out
    }

    /// One line as text, in the file's encoding, without its line ending.
    func decodeLine(_ bytes: ArraySlice<UInt8>, file f: Int) -> String {
        var b = bytes
        while let last = b.last, last == 0x0A || last == 0x0D { b = b.dropLast() }
        let enc = encoding(file: f).encoding
        return enc == .utf8 ? String(decoding: b, as: UTF8.self) : (String(bytes: b, encoding: enc) ?? String(decoding: b, as: UTF8.self))
    }

    // MARK: Rows

    func path(_ file: Int) -> String {
        files[file].raw?.newPath.description ?? files[file].newPath?.description ?? "?"
    }

    /// True when the file is marked viewed and the mark still matches its blob.
    public func isViewed(_ file: Int) -> Bool {
        guard file < files.count, let entry = viewed[path(file)] else { return false }
        guard let blob = entry else { return true }
        return blob == files[file].raw?.newOID
    }

    /// Viewed files and the total, counted per raw record as in the file tree (US-08: "2/5").
    public var progress: (viewed: Int, total: Int) {
        let all = FileTree(files: files).leaves
        return (all.filter { $0.fileIndex.map(isViewed) ?? false }.count, all.count)
    }

    func anchorMap() -> [ThreadAnchor: [ThreadID]] {
        var out: [ThreadAnchor: [ThreadID]] = [:]
        for t in threads {
            guard let id = t.id, (comments[id]?.isEmpty == false), let f = fileIndex(path: t.path, side: t.side),
                  let line = anchorLine(t) else { continue }
            out[ThreadAnchor(file: f, side: t.side, line: line), default: []].append(id)
        }
        for (id, d) in drafts.sorted(by: { $0.key > $1.key }) {
            out[ThreadAnchor(file: d.file, side: d.side, line: d.lines.upperBound), default: []].append(id)
        }
        return out
    }

    func fileIndex(path: String, side: DiffSide) -> Int? {
        let match = files.indices.first { i in
            let raw = files[i].raw
            return (side == .old ? raw?.oldPath.description : raw?.newPath.description) == path
        }
        // Comments on the old side of a renamed file were saved under its new path before M2-03.
        if match == nil, side == .old { return files.indices.first { files[$0].raw?.newPath.description == path } }
        return match
    }

    func rebuild() {
        let viewedSet = Set(files.indices.filter { isViewed($0) && !peeked.contains($0) })
        // The builder holds back any file with lines that is not in `shown`, so the size rule
        // of §6.2 (lines or bytes) is decided here.
        let shown = Set(files.indices.filter { !isHeldBack($0) })
        rows = DisplayRowBuilder(layout: layout, collapsed: collapsed, viewed: viewedSet, maxLinesPerFile: 0,
                                 forceShow: shown, threads: anchorMap(), submoduleLogs: submoduleLogs,
                                 pointerText: pointerText).rows(for: files)
        version += 1
    }

    // MARK: DiffTableSource

    public var diffFiles: [FileDiff] { files }
    public var diffRows: [DisplayRow] { rows }

    public func decorations(for ref: LineRef) -> LineDecorations {
        guard ref.file < files.count else { return .none }
        let line = files[ref.file].hunks[ref.hunk].lines[ref.line]
        var d = LineDecorations()
        if let s = syntax[ref.file] { d.syntax = HighlightedText.spans(for: line, old: s.old, new: s.new) }
        d.emphasis = emphasis[ref.file]?[ref.hunk]?[ref.line] ?? []
        if let hits = foundByLine[ref] {
            d.found = hits
            if let i = findIndex, findMatches[i].line == ref { d.currentFound = findMatches[i].range }
        }
        return d
    }

    public func decorationsVersion(file: Int) -> Int { decoVersions[file] ?? 0 }

    public func encoding(file: Int) -> DetectedEncoding {
        encodings[file] ?? DetectedEncoding(encoding: .utf8, source: .utf8)
    }

    public func header(file: Int) -> FileHeaderInfo {
        let f = files[file]
        let raw = f.raw
        let two = raw?.status.hasTwoPaths ?? false
        let enc = encoding(file: file)
        var mode: String?
        if let r = raw, r.oldMode != r.newMode, r.oldMode != "000000", r.newMode != "000000" {
            mode = "\(r.oldMode) → \(r.newMode)"
        }
        let name = TextDecoding.choices.first { $0.encoding == enc.encoding }?.id ?? "\(enc.encoding)"
        return FileHeaderInfo(path: path(file), oldPath: two ? raw?.oldPath.description : nil,
                              status: raw?.status.letter, similarity: raw?.status.score,
                              additions: f.additions, deletions: f.deletions, isBinary: f.isBinary,
                              modeChange: mode, viewed: isViewed(file),
                              collapsed: collapsed.contains(file) || (isViewed(file) && !peeked.contains(file)),
                              encodingName: name, encodingChoice: encodingChoices[path(file)],
                              encodingUnknown: enc.isUnknown, isGenerated: generated.contains(file),
                              isImage: isImage(file: file))
    }

    public func threadView(_ id: ThreadID) -> AnyView {
        AnyView(ThreadView(review: self, id: id))
    }

    public func threadVersion(_ id: ThreadID) -> Int { threadVersions[id] ?? 0 }

    public func perform(_ action: DiffAction) {
        Task { await self.handle(action) }
    }

    public func didScroll(topRow: Int) {
        self.topRow = topRow
        if topRow < rows.count, let f = rows[topRow].file, f != currentFile { currentFile = f }
    }

    /// Carries out a user action; tests call this directly and await it.
    public func handle(_ action: DiffAction) async {
        switch action {
        case .expand(let f, let gap, let d): await expand(file: f, gap: gap, direction: d)
        case .toggleCollapsed(let f):
            if isViewed(f) { toggle(&peeked, f) } else { toggle(&collapsed, f) }
            rebuild()
        case .peek(let f): toggle(&peeked, f); rebuild()
        case .toggleViewed(let f): await setViewed(!isViewed(f), file: f)
        case .showLarge(let f): await showLarge(f)
        case .comment(let f, let side, let lines): startDraft(file: f, side: side, lines: lines)
        case .setEncoding(let f, let id): await setEncoding(id, file: f)
        case .showPointerText(let f): pointerText.insert(f); rebuild()
        case .compareImages(let f): await compareImages(file: f)
        }
    }

    /// "Load diff" on a large file: parses its deferred lines off the main thread, then shows it.
    private func showLarge(_ f: Int) async {
        guard files.indices.contains(f) else { return }
        if files[f].deferred != nil {
            let file = files[f]
            do {
                let loaded = try await Task.detached(priority: .userInitiated) { try file.loadingDeferredLines() }.value
                guard files.indices.contains(f), files[f].gitHeaderRange == file.gitHeaderRange,
                      files[f].raw == file.raw else { return }
                files[f] = loaded
            } catch {
                saveProblem = ProblemGuide.problem(for: error, url: repo.url)
                return
            }
        }
        forceShow.insert(f)
        rebuild()
        startDecorating()
    }

    private func toggle(_ s: inout Set<Int>, _ f: Int) {
        if s.contains(f) { s.remove(f) } else { s.insert(f) }
    }

    // MARK: Viewed and status (US-08, US-09)

    public func setViewed(_ on: Bool, file f: Int) async {
        guard f < files.count else { return }
        let p = path(f)
        let blob = files[f].raw.flatMap { ObjectID(hex: $0.newOID) }
        if let store {
            do {
                // A read-only database that has never seen this repository can't take it.
                guard let repoID else { throw StoreFailure.readOnly }
                if let session {
                    try await store.setViewed(on, session: session.id, path: p, blob: blob)
                } else {
                    try await store.setViewed(on, repo: repoID, commit: commit.oid, path: p, blob: blob)
                }
            } catch {
                saveFailed(error); return
            }
        }
        if on { viewed[p] = .some(blob?.hex) } else { viewed[p] = nil }
        peeked.remove(f)
        rebuild()
        if on, autoStatus, status == .unreviewed { await setStatus(.inProgress) }
        if on, let next = files.indices.first(where: { $0 > f && !isViewed($0) }) ?? files.indices.first(where: { !isViewed($0) }) {
            scroll(toFile: next)
        }
    }

    public func setStatus(_ s: ReviewStatus) async {
        if let store {
            do {
                // A read-only database that has never seen this repository can't take it.
                guard let repoID else { throw StoreFailure.readOnly }
                if let session { try await store.setStatus(s, session: session.id) } else {
                    try await store.setStatus(s, repo: repoID, commit: commit.oid)
                }
            } catch {
                saveFailed(error); return
            }
        }
        status = s
        if let session { sessionStatusChanged?(session.id, s) } else { statusChanged(commit.oid, s) }
    }

    // MARK: Navigation

    public func scroll(toFile f: Int) {
        guard let row = rows.firstIndex(of: .fileHeader(file: f)) else { return }
        scroll(toRow: row)
        currentFile = f
    }

    func scroll(toRow row: Int) {
        scrollToken += 1
        scrollRequest = DiffScrollRequest(row: row, token: scrollToken)
        topRow = row
    }

    /// ] and [ (next and previous file).
    public func moveFile(by delta: Int) {
        guard !files.isEmpty else { return }
        let f = max(0, min(files.count - 1, (currentFile ?? 0) + delta))
        scroll(toFile: f)
    }

    /// N and P (next and previous hunk).
    public func moveHunk(by delta: Int) {
        let headers = rows.indices.filter { if case .hunkHeader = rows[$0] { true } else { false } }
        let target = delta > 0 ? headers.first { $0 > topRow } : headers.last { $0 < topRow }
        if let t = target { scroll(toRow: t) }
    }

    /// ⌘L: scrolls the current file to a line of its new side, or the nearest shown line after it,
    /// unfolding the file first. Returns false when the file shows no such line.
    @discardableResult
    public func goTo(line n: Int) async -> Bool {
        guard !files.isEmpty else { return false }
        let f = currentFile ?? 0
        if files[f].deferred != nil || isHeldBack(f) { await showLarge(f) }
        if isViewed(f) { peeked.insert(f) } else { collapsed.remove(f) }
        rebuild()
        var best: (row: Int, number: Int)?
        for (i, row) in rows.enumerated() {
            let ref: LineRef?
            switch row {
            case .unified(let r): ref = r
            case .split(let file, _, let right): ref = file == f ? right : nil
            default: ref = nil
            }
            guard let ref, ref.file == f, let number = files[f].hunks[ref.hunk].lines[ref.line].newNumber,
                  number >= n, best.map({ number < $0.number }) ?? true else { continue }
            best = (i, number)
            if number == n { break }
        }
        guard let best else { return false }
        scroll(toRow: best.row)
        currentFile = f
        return true
    }

    /// V on the current file.
    public func toggleViewedCurrent() async {
        if let f = currentFile ?? (files.isEmpty ? nil : 0) { await setViewed(!isViewed(f), file: f) }
    }

    /// Space on the current file.
    public func toggleCollapsedCurrent() async {
        if let f = currentFile ?? (files.isEmpty ? nil : 0) { await handle(.toggleCollapsed(file: f)) }
    }

    // MARK: Context (US-06)

    func newSide(_ f: Int) async -> [ArraySlice<UInt8>]? {
        if let s = newSides[f] { return s }
        guard let raw = files[f].raw, let oid = ObjectID(hex: raw.newOID), !oid.isZero,
              let data = try? await repo.backend.blob(oid) else { return nil }
        let lines = ContextExpansion.lines(of: Array(data))
        newSides[f] = lines
        return lines
    }

    public func expand(file f: Int, gap: LineGap, direction: ContextExpansion.Direction) async {
        guard f < files.count, files[f].deferred == nil, let side = await newSide(f) else { return }
        files[f] = ContextExpansion.expand(files[f], gap: gap, direction: direction, newSide: side)
        emphasis[f] = Self.wordEmphasis(files[f])
        bumpDecorations(f)
        rebuild()
    }

    /// Comments saved on lines that were revealed by expanding need those lines shown again.
    private func revealThreadLines() async {
        for t in threads {
            guard let f = fileIndex(path: t.path, side: t.side), files[f].deferred == nil,
                  let line = anchorLine(t) else { continue }
            for _ in 0..<4 {
                let gaps = DisplayRowBuilder().gaps(in: files[f])
                guard let g = gaps.first(where: { (t.side == .old ? $0.old : $0.new).contains(line) }),
                      let side = await newSide(f) else { break }
                files[f] = ContextExpansion.expand(files[f], gap: g, direction: .all, newSide: side)
            }
        }
    }

    // MARK: Encodings (M1-27)

    func detectEncoding(_ f: Int) -> DetectedEncoding {
        let file = files[f]
        var sample: [UInt8] = []
        if file.deferred != nil, let first = file.hunks.first {
            // No lines yet: the patch text after the first "@@" is a good enough sample.
            sample = Array(file.storage[first.sectionRange.upperBound...].prefix(65_536))
        } else {
            lines: for h in file.hunks {
                for l in h.lines {
                    sample += file.text(of: l); sample.append(0x0A)
                    if sample.count > 65_536 { break lines }
                }
            }
        }
        let p = path(f)
        let override = encodingChoices[p].flatMap { TextDecoding.choice(id: $0)?.encoding }
        return decoding.detect(sample, attribute: attributes[p], override: override)
    }

    public func setEncoding(_ id: String?, file f: Int) async {
        let p = path(f)
        if let store, let repoID {
            do { try await store.setEncoding(id, repo: repoID, path: p) } catch {
                saveFailed(error); return
            }
        }
        encodingChoices[p] = id
        encodings[f] = detectEncoding(f)
        bumpDecorations(f)
        rebuild()
    }

    // MARK: Comments (US-07)

    func startDraft(file f: Int, side: DiffSide, lines: ClosedRange<Int>) {
        // One draft per line: a second click on the same line keeps the first.
        if let open = drafts.first(where: { $0.value.file == f && $0.value.side == side && $0.value.lines == lines }) {
            keyboardRequest = .draft(open.key)
            return
        }
        let id = nextDraft
        nextDraft -= 1
        drafts[id] = Draft(file: f, side: side, lines: lines)
        keyboardRequest = .draft(id)
        rebuild()
    }

    /// The editor has the keyboard now.
    func keyboardTaken(by editor: CommentEditorID) {
        if keyboardRequest == editor { keyboardRequest = nil }
    }

    public func cancelDraft(_ id: ThreadID) {
        drafts[id] = nil
        rebuild()
    }

    /// Saves a draft as a new thread.
    public func submitDraft(_ id: ThreadID) async {
        guard let d = drafts[id] else { return }
        let body = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        // Sessions relocate against whole files, so their fingerprint is taken from the file.
        var hash = AnchorFingerprint.hash(file: files[d.file], side: d.side, line: d.lines.upperBound)
        if session != nil, let text = await sideLines(d.file, d.side) {
            hash = AnchorFingerprint.hash(lines: text, line: d.lines.upperBound)
        }
        let p = d.side == .old ? (files[d.file].raw?.oldPath.description ?? path(d.file)) : path(d.file)
        let thread = NewThread(commit: commit.oid, path: p, side: d.side, lines: d.lines,
                               anchorHash: hash, body: body, author: author)
        if let store {
            do {
                // A read-only database that has never seen this repository can't take it.
                guard let repoID else { throw StoreFailure.readOnly }
                if let session {
                    _ = try await store.addThread(thread, repo: repoID, session: session.id, base: parent)
                } else {
                    _ = try await store.addThread(thread, repo: repoID)
                }
                try await reloadThreads()
            } catch {
                saveFailed(error, retry: .draft(id)); return
            }
        }
        drafts[id] = nil
        wrote(.draft(id))
        rebuild()
        if autoStatus, status == .unreviewed || status == .inProgress { await setStatus(.changesRequested) }
    }

    /// Adds a reply; false when it could not be saved.
    @discardableResult
    public func reply(_ thread: ThreadID, body: String) async -> Bool {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let store else { return false }
        return await change(retry: .reply(thread)) { try await store.addComment(thread: thread, body: text, author: self.author) }
    }

    /// Changes a comment's text; false when it could not be saved.
    @discardableResult
    public func edit(_ comment: Int64, body: String) async -> Bool {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let store else { return false }
        return await change(retry: .edit(comment)) { try await store.editComment(comment, body: text) }
    }

    public func delete(_ comment: Int64) async {
        guard let store else { return }
        await change { try await store.deleteComment(comment) }
    }

    public func setResolved(_ resolved: Bool, thread: ThreadID) async {
        guard let store else { return }
        await change { try await store.setResolved(resolved, thread: thread) }
        if autoStatus, resolved, status == .changesRequested, unresolvedThreads.isEmpty { await setStatus(.approved) }
    }

    @discardableResult
    private func change(retry: PendingWrite? = nil, _ body: () async throws -> Void) async -> Bool {
        defer { rebuild() }
        do {
            try await body()
            try await reloadThreads()
            if let retry { wrote(retry) }
            return true
        } catch {
            saveFailed(error, retry: retry)
            return false
        }
    }

    // MARK: Saving again (M2-23, §4.8 "数据库忙或磁盘已满")

    /// Shows why a change was not saved. A comment, reply or edit keeps its text and is saved
    /// again by itself when the disk was full or the database busy.
    private func saveFailed(_ error: any Error, retry: PendingWrite? = nil) {
        saveProblem = ProblemGuide.problem(for: error, url: repo.url)
        guard let retry else { return }
        if !pendingWrites.contains(retry) { pendingWrites.append(retry) }
        if let f = StoreFailure(error), f == .full || f == .busy { scheduleRetry() }
    }

    /// A change was saved: it no longer waits, and the problem goes when nothing else does.
    private func wrote(_ w: PendingWrite) {
        pendingWrites.removeAll { $0 == w }
        if pendingWrites.isEmpty { saveProblem = nil }
    }

    private func scheduleRetry() {
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.saveRetryInterval)
                guard let self, !Task.isCancelled else { return }
                await self.saveAgain()
                // Only a full disk or a busy database clears up by itself.
                let transient = [StoreFailure.full.code, StoreFailure.busy.code]
                if self.pendingWrites.isEmpty || !transient.contains(self.saveProblem?.code ?? "") {
                    self.retryTask = nil
                    return
                }
            }
        }
    }

    /// "Try Again", and the automatic retry: saves every change that is still waiting.
    public func saveAgain() async {
        for w in pendingWrites {
            switch w {
            case .draft(let id):
                if drafts[id] == nil { wrote(w) } else { await submitDraft(id) }
            case .reply(let id):
                if replies[id] == nil { wrote(w) } else { await sendReply(id) }
            case .edit(let id):
                guard let text = edits[id] else { wrote(w); continue }
                if await edit(id, body: text) { edits[id] = nil; touchComment(id) }
            }
        }
    }

    /// The thread of a comment needs measuring again after its editor closed.
    private func touchComment(_ id: Int64) {
        if let t = comments.first(where: { $0.value.contains { $0.id == id } })?.key { touch(t) }
    }

    public func thread(_ id: ThreadID) -> ThreadRecord? { threads.first { $0.id == id } }

    /// Starts or stops editing a comment.
    public func setEditing(_ comment: CommentRecord, _ on: Bool) {
        guard let id = comment.id else { return }
        edits[id] = on ? comment.bodyMd : nil
        if on { keyboardRequest = .edit(id) }
        touch(comment.threadId)
    }

    /// Shows or hides the comments of a resolved thread.
    public func toggleExpanded(_ id: ThreadID) {
        if expandedResolved.contains(id) { expandedResolved.remove(id) } else { expandedResolved.insert(id) }
        touch(id)
    }

    /// A thread's height may have changed: measure it again.
    private func touch(_ id: ThreadID) {
        threadVersions[id, default: 0] += 1
        rebuild()
    }

    /// Saves an edited comment.
    /// The editor stays open, with its text, until the change is saved.
    public func saveEdit(_ comment: CommentRecord) async {
        guard let id = comment.id, let text = edits[id] else { return }
        if await edit(id, body: text) {
            edits[id] = nil
            touch(comment.threadId)
        }
    }

    /// Sends the reply typed under a thread. The text stays until it is saved.
    public func sendReply(_ id: ThreadID) async {
        guard let text = replies[id] else { return }
        if await reply(id, body: text) { replies[id] = nil }
    }

    /// "src/a.swift, line 42" or "lines 40–42", old side marked.
    public func anchorLabel(path: String, side: DiffSide, lines: ClosedRange<Int>) -> String {
        let range = lines.count == 1 ? L("line %d", lines.lowerBound) : L("lines %d–%d", lines.lowerBound, lines.upperBound)
        return side == .old ? L("%@, %@ (old)", path, range) : "\(path), \(range)"
    }

    func draftLabel(_ d: Draft) -> String { anchorLabel(path: path(d.file), side: d.side, lines: d.lines) }

    // MARK: Find in diff (M2-13, US-13)

    /// ⌘F: shows the find bar and gives its field focus.
    public func showFindBar() {
        findBarShown = true
        findFocusToken += 1
    }

    /// Esc in the find bar: hides it and clears the hits.
    public func hideFindBar() {
        findBarShown = false
        clearFind()
    }

    /// Looks for `text` in every file of the diff, folded, viewed and held-back ones included,
    /// and shows the first hit, unfolding its file.
    public func find(_ text: String) async {
        findQuery = text
        guard !text.isEmpty else { clearFind(); return }
        let snapshot = files
        var queries: [Int: [UInt8]] = [:]
        for i in snapshot.indices where !snapshot[i].isBinary {
            let enc = encoding(file: i).encoding
            if let data = text.data(using: enc) { queries[i] = Array(data) }
        }
        let matches = await Task.detached(priority: .userInitiated) {
            var out: [FindMatch] = []
            for (i, file) in snapshot.enumerated() {
                guard let q = queries[i] else { continue }
                // A held-back file is searched without being shown; showing a hit loads it the same way.
                let parsed = file.deferred == nil ? file : ((try? file.loadingDeferredLines()) ?? file)
                out += DiffFind.matches(in: parsed, index: i, query: q)
            }
            return out
        }.value
        guard findQuery == text, files.count == snapshot.count else { return }
        let touched = Set(foundByLine.keys.map(\.file))
        findMatches = matches
        foundByLine = Dictionary(grouping: matches, by: \.line).mapValues { $0.map(\.range) }
        let from = currentFile ?? 0
        findIndex = matches.isEmpty ? nil : (matches.firstIndex { $0.line.file >= from } ?? 0)
        for f in touched.union(matches.map(\.line.file)) { bumpDecorations(f) }
        if let i = findIndex { await reveal(matches[i]) }
    }

    /// ⌘G and ⇧⌘G: the next or previous hit, wrapping around.
    public func findNext(by delta: Int = 1) async {
        guard !findMatches.isEmpty else { return }
        let old = findIndex
        let i = ((findIndex ?? -delta) + delta + findMatches.count) % findMatches.count
        findIndex = i
        if let old { bumpDecorations(findMatches[old].line.file) }
        bumpDecorations(findMatches[i].line.file)
        await reveal(findMatches[i])
    }

    private func clearFind() {
        let touched = Set(foundByLine.keys.map(\.file))
        findQuery = ""; findMatches = []; findIndex = nil; foundByLine = [:]
        for f in touched { bumpDecorations(f) }
    }

    /// Unfolds or loads the hit's file if needed and scrolls to its line.
    private func reveal(_ m: FindMatch) async {
        let f = m.line.file
        guard files.indices.contains(f) else { return }
        if files[f].deferred != nil || isHeldBack(f) { await showLarge(f) }
        if isViewed(f) { peeked.insert(f) } else { collapsed.remove(f) }
        rebuild()
        let row = rows.firstIndex { row in
            switch row {
            case .unified(let r): r == m.line
            case .split(_, let left, let right): left == m.line || right == m.line
            default: false
            }
        }
        if let row { scroll(toRow: row); currentFile = f }
    }

    // MARK: Decorations (M1-17: progressive, no flicker)

    private func bumpDecorations(_ f: Int) {
        decoVersions[f, default: 0] += 1
        decorationsTick += 1
    }

    nonisolated static func wordEmphasis(_ file: FileDiff) -> [Int: [Int: [Range<Int>]]] {
        var out: [Int: [Int: [Range<Int>]]] = [:]
        for (h, hunk) in file.hunks.enumerated() {
            let e = WordDiff.emphasis(for: hunk, in: file)
            if !e.isEmpty { out[h] = e }
        }
        return out
    }

    /// Word highlights for every file first (cheap), then syntax colours file by file, starting
    /// at the file in view. Each result redraws only that file's visible rows.
    private func startDecorating() {
        decorating?.cancel()
        let snapshot = files
        let heldBack = Set(files.indices.filter(isHeldBack))
        let backend = repo.backend
        let start = min(currentFile ?? 0, files.count)
        decorating = Task { [weak self] in
            let words = await Task.detached(priority: .userInitiated) {
                snapshot.indices.map { i in
                    snapshot[i].isBinary || heldBack.contains(i) ? [:] : CommitReview.wordEmphasis(snapshot[i])
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            for (i, e) in words.enumerated() where i < self.files.count && !e.isEmpty && self.files[i] == snapshot[i] {
                self.emphasis[i] = e
                self.decoVersions[i, default: 0] += 1
            }
            self.decorationsTick += 1

            let order = Array(snapshot.indices[start...]) + Array(snapshot.indices[..<start])
            for i in order {
                if Task.isCancelled { return }
                let f = snapshot[i]
                guard !f.isBinary, !heldBack.contains(i), self.syntax[i] == nil, let raw = f.raw, raw.newMode != "160000", raw.oldMode != "160000",
                      self.encoding(file: i).encoding == .utf8,
                      let grammar = Highlighter.grammar(forPath: raw.newPath.description) else { continue }
                async let old = Self.highlight(backend, raw.oldOID, grammar)
                async let new = Self.highlight(backend, raw.newOID, grammar)
                let pair = (await old, await new)
                if Task.isCancelled { return }
                if pair.0 == nil && pair.1 == nil { continue }
                self.syntax[i] = (pair.0, pair.1)
                self.bumpDecorations(i)
            }
        }
    }

    nonisolated static func highlight(_ backend: any GitBackend, _ oid: String, _ grammar: String) async -> HighlightedText? {
        guard let o = ObjectID(hex: oid), !o.isZero, let data = try? await backend.blob(o) else { return nil }
        return try? await highlighter.highlight(Array(data), grammar: grammar, cacheKey: oid)
    }
}
