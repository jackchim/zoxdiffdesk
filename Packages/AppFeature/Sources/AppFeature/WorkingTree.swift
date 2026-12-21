import DiffCore
import DiffUI
import Foundation
import GitKit
import Observation
import SwiftUI

/// Uncommitted changes (US-11, M2-10): what is staged, what is not, and untracked files, with
/// per-file staging. The diff of the selected file is shown with the same table as a commit.
///
/// Staging goes through `StagingBackend` (M2-05), which writes only what was shown here. A file
/// that changed in the meantime is not written; the view reloads and says so.
@MainActor @Observable
public final class WorkingTreeReview: DiffTableSource {
    /// The three groups of the view, in the order they are listed.
    public enum Group: String, CaseIterable, Sendable {
        /// In the index, compared with HEAD (`git diff-index --cached HEAD`).
        case staged
        /// Tracked files whose working-tree content differs from the index (`git diff-files`).
        case unstaged
        /// Files git does not track yet, without ignored ones.
        case untracked
    }

    /// One file of a group. A type change (a file replaced by a symbolic link) comes from git as
    /// two diffs of the same path; they stay together and are staged together.
    public struct Entry: Identifiable, Equatable, Sendable {
        public let group: Group
        public let diffs: [FileDiff]

        public var path: String {
            diffs.first?.raw?.newPath.description ?? diffs.first?.newPath?.description ?? "?"
        }
        public var id: String { group.rawValue + "\u{1F}" + path }
        /// The status letter shown beside the name.
        public var letter: Character {
            if group == .untracked { return "U" }
            if diffs.count > 1 { return "T" }
            return diffs.first?.raw?.status.letter ?? "M"
        }
        /// A merge conflict; resolving it is left to the user's own tools.
        public var isConflict: Bool { diffs.first?.raw?.status == .unmerged }
        public var additions: Int { diffs.reduce(0) { $0 + $1.additions } }
        public var deletions: Int { diffs.reduce(0) { $0 + $1.deletions } }
        public var isBinary: Bool { diffs.contains { $0.isBinary } }
    }

    public private(set) var staged: [Entry] = []
    public private(set) var unstaged: [Entry] = []
    public private(set) var untracked: [Entry] = []
    public private(set) var loading = true
    /// Why the changes could not be read.
    public private(set) var problem: Problem?
    /// Why the last staging or unstaging did not happen; nothing was written.
    public private(set) var actionProblem: Problem?
    /// Entries being staged or unstaged right now.
    public private(set) var busy: Set<Entry.ID> = []
    /// Whether this repository can be staged from the app (the git backend supports it).
    public let canStage: Bool
    /// The entry whose diff is shown.
    public var selection: Entry.ID? { didSet { if selection != oldValue { showSelection() } } }
    /// Unified or split, as in the commit view.
    public var layout: DisplayRowBuilder.Layout { didSet { if layout != oldValue { rebuild() } } }

    /// The diff of the selected entry.
    public private(set) var files: [FileDiff] = []
    public private(set) var rows: [DisplayRow] = []
    /// Changes whenever rows change.
    public private(set) var version = 0
    /// Changes whenever any file's decorations change.
    public private(set) var decorationsTick = 0
    /// How many times git was asked for the changes; tests count reloads with it.
    public private(set) var loads = 0

    private let repo: OpenedRepository
    private let options: DiffOptions
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var collapsed: Set<Int> = []
    @ObservationIgnored private var forceShow: Set<Int> = []
    /// LFS pointers and gitlinks the user asked to see as text (1.1-01, 1.1-02).
    @ObservationIgnored private var pointerText: Set<Int> = []
    /// Submodule histories read for the shown files' gitlinks (1.1-02).
    @ObservationIgnored private var submoduleLogs: [Int: SubmoduleLog] = [:]
    /// Bumped each time the selection's files are shown, so a late submodule read is dropped.
    @ObservationIgnored private var selectionToken = 0
    @ObservationIgnored private var emphasis: [Int: [Int: [Int: [Range<Int>]]]] = [:]
    @ObservationIgnored private var decoVersions: [Int: Int] = [:]
    @ObservationIgnored private var encodings: [Int: DetectedEncoding] = [:]
    @ObservationIgnored private var encodingChoices: [String: String] = [:]
    @ObservationIgnored private var newSides: [Int: [ArraySlice<UInt8>]] = [:]
    private let decoding = TextDecoding(preferredLanguage: Locale.preferredLanguages.first ?? "en")

    init(repo: OpenedRepository, layout: DisplayRowBuilder.Layout, settings: AppSettings = AppSettings()) {
        self.repo = repo
        self.layout = layout
        var o = settings.diffOptions
        // Staging compares the whole file with what was shown, so every file is read in full.
        o.deferLargeBodies = false
        options = o
        canStage = repo.backend is any StagingBackend
    }

    /// Every entry, in list order.
    public var entries: [Entry] { staged + unstaged + untracked }

    public func entries(in group: Group) -> [Entry] {
        switch group {
        case .staged: staged
        case .unstaged: unstaged
        case .untracked: untracked
        }
    }

    public func entry(_ id: Entry.ID?) -> Entry? { entries.first { $0.id == id } }

    // MARK: Loading

    /// Reads the three groups again. The selection stays on its file when the file is still
    /// listed in the same group; otherwise the first entry is selected.
    public func reload() async {
        generation += 1
        let gen = generation
        loads += 1
        let backend = repo.backend
        let options = options
        do {
            var stagedFiles: [FileDiff] = [], unstagedFiles: [FileDiff] = [], untrackedFiles: [FileDiff] = []
            for try await f in backend.worktreeDiff(staged: true, options: options) { stagedFiles.append(f) }
            for try await f in backend.worktreeDiff(staged: false, options: options) { unstagedFiles.append(f) }
            if let ext = backend as? any ExtendedGitBackend {
                let paths = try await ext.untrackedFiles()
                if !paths.isEmpty {
                    for try await f in ext.untrackedDiff(paths, options: options) { untrackedFiles.append(f) }
                }
            }
            guard gen == generation else { return }
            let previous = entry(selection)
            staged = Self.group(stagedFiles, .staged)
            unstaged = Self.group(unstagedFiles, .unstaged)
            untracked = Self.group(untrackedFiles, .untracked)
            problem = nil
            loading = false
            if let id = selection, let now = entry(id) {
                if now != previous { showSelection() }
            } else {
                selection = entries.first?.id
                if selection == nil { showSelection() }
            }
        } catch {
            guard gen == generation else { return }
            problem = ProblemGuide.problem(for: error, url: repo.url)
            loading = false
        }
    }

    /// Diffs of one path next to each other become one entry.
    static func group(_ files: [FileDiff], _ group: Group) -> [Entry] {
        var out: [Entry] = []
        for f in files {
            let e = Entry(group: group, diffs: [f])
            if let last = out.last, last.path == e.path {
                out[out.count - 1] = Entry(group: group, diffs: last.diffs + [f])
            } else {
                out.append(e)
            }
        }
        return out
    }

    // MARK: Staging (M2-05)

    /// Stages an unstaged or untracked entry, or unstages a staged one, exactly as shown.
    public func toggleStaged(_ id: Entry.ID) async {
        guard canStage, let e = entry(id), let shown = e.diffs.first, !busy.contains(id),
              let backend = repo.backend as? any StagingBackend else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        actionProblem = nil
        do {
            switch e.group {
            case .staged: try await backend.unstage(shown)
            case .unstaged: try await backend.stage(shown, from: .unstaged)
            case .untracked: try await backend.stage(shown, from: .untracked)
            }
            // The selection follows the file to its new group.
            let target: Group = e.group == .staged ? .unstaged : .staged
            await reload()
            let moved = entries(in: target).first { $0.path == e.path }
                ?? (e.group == .staged ? untracked.first { $0.path == e.path } : nil)
            if let moved { selection = moved.id }
        } catch {
            let info = try? await repo.backend.repositoryInfo()
            actionProblem = ProblemGuide.problem(for: error, url: repo.url, gitDir: info?.gitDir)
            await reload()
        }
    }

    public func dismissActionProblem() { actionProblem = nil }

    // MARK: The diff of the selection

    private func showSelection() {
        let e = entry(selection)
        files = e?.diffs ?? []
        collapsed = []; forceShow = []; emphasis = [:]; newSides = [:]; pointerText = []; submoduleLogs = [:]
        encodings = [:]
        for i in files.indices {
            encodings[i] = detectEncoding(i)
            if !files[i].isBinary, !DiffDefaults.isLarge(files[i]) { emphasis[i] = CommitReview.wordEmphasis(files[i]) }
            decoVersions[i, default: 0] += 1
        }
        decorationsTick += 1
        rebuild()
        selectionToken += 1
        let token = selectionToken, shownFiles = files, backend = repo.backend
        guard shownFiles.contains(where: { $0.submoduleChange != nil }) else { return }
        Task {
            let logs = await CommitReview.submoduleLogs(for: shownFiles, backend: backend)
            guard token == selectionToken, !logs.isEmpty else { return }
            submoduleLogs = logs
            rebuild()
        }
    }

    private func rebuild() {
        let shown = Set(files.indices.filter { !DiffDefaults.isLarge(files[$0]) || forceShow.contains($0) })
        rows = DisplayRowBuilder(layout: layout, collapsed: collapsed, viewed: [], maxLinesPerFile: 0,
                                 forceShow: shown, threads: [:], submoduleLogs: submoduleLogs,
                                 pointerText: pointerText).rows(for: files)
        version += 1
    }

    private func detectEncoding(_ f: Int) -> DetectedEncoding {
        var sample: [UInt8] = []
        lines: for h in files[f].hunks {
            for l in h.lines {
                sample += files[f].text(of: l); sample.append(0x0A)
                if sample.count > 65_536 { break lines }
            }
        }
        let override = encodingChoices[path(f)].flatMap { TextDecoding.choice(id: $0)?.encoding }
        return decoding.detect(sample, override: override)
    }

    private func path(_ f: Int) -> String {
        files[f].raw?.newPath.description ?? files[f].newPath?.description ?? "?"
    }

    /// The new side of a staged file is its index blob. Unstaged and untracked files are read
    /// by git through filters, so their working-tree bytes may differ from what the diff shows;
    /// their context is not expanded.
    private func newSide(_ f: Int) async -> [ArraySlice<UInt8>]? {
        if let s = newSides[f] { return s }
        guard let e = entry(selection), e.group == .staged, let raw = files[f].raw,
              let oid = ObjectID(hex: raw.newOID), !oid.isZero,
              let data = try? await repo.backend.blob(oid) else { return nil }
        let lines = ContextExpansion.lines(of: Array(data))
        newSides[f] = lines
        return lines
    }

    // MARK: DiffTableSource

    public var diffFiles: [FileDiff] { files }
    public var diffRows: [DisplayRow] { rows }

    public func decorations(for ref: LineRef) -> LineDecorations {
        var d = LineDecorations()
        d.emphasis = emphasis[ref.file]?[ref.hunk]?[ref.line] ?? []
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
        var mode: String?
        if let r = raw, r.oldMode != r.newMode, r.oldMode != "000000", r.newMode != "000000" {
            mode = "\(r.oldMode) → \(r.newMode)"
        }
        let enc = encoding(file: file)
        let name = TextDecoding.choices.first { $0.encoding == enc.encoding }?.id ?? "\(enc.encoding)"
        let letter: Character? = entry(selection)?.group == .untracked ? "A" : raw?.status.letter
        return FileHeaderInfo(path: path(file), oldPath: two ? raw?.oldPath.description : nil, status: letter,
                              similarity: raw?.status.score, additions: f.additions, deletions: f.deletions,
                              isBinary: f.isBinary, modeChange: mode, viewed: false,
                              collapsed: collapsed.contains(file), encodingName: name,
                              encodingChoice: encodingChoices[path(file)], encodingUnknown: enc.isUnknown)
    }

    /// Uncommitted changes take no comments, so there are no threads to show.
    public func threadView(_ id: ThreadID) -> AnyView { AnyView(EmptyView()) }
    public func threadVersion(_ id: ThreadID) -> Int { 0 }

    public func perform(_ action: DiffAction) {
        Task { await self.handle(action) }
    }

    public func didScroll(topRow: Int) {}

    /// Carries out a user action; tests call this directly and await it. Comments and viewed
    /// marks belong to commits and ranges, so they do nothing here.
    public func handle(_ action: DiffAction) async {
        switch action {
        case .expand(let f, let gap, let direction):
            guard f < files.count, let side = await newSide(f) else { return }
            files[f] = ContextExpansion.expand(files[f], gap: gap, direction: direction, newSide: side)
            emphasis[f] = CommitReview.wordEmphasis(files[f])
            decoVersions[f, default: 0] += 1
            decorationsTick += 1
            rebuild()
        case .toggleCollapsed(let f), .peek(let f):
            if collapsed.contains(f) { collapsed.remove(f) } else { collapsed.insert(f) }
            rebuild()
        case .showLarge(let f):
            forceShow.insert(f)
            if f < files.count { emphasis[f] = CommitReview.wordEmphasis(files[f]) }
            decoVersions[f, default: 0] += 1
            decorationsTick += 1
            rebuild()
        case .setEncoding(let f, let id):
            guard f < files.count else { return }
            encodingChoices[path(f)] = id
            encodings[f] = detectEncoding(f)
            decoVersions[f, default: 0] += 1
            decorationsTick += 1
            rebuild()
        case .showPointerText(let f):
            pointerText.insert(f)
            rebuild()
        case .toggleViewed, .comment, .compareImages:
            break
        }
    }
}
