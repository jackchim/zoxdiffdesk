import DiffCore
import DiffUI
import Foundation
import GitKit
import Observation
import SwiftUI

/// A merge commit compared with all of its parents at once (1.1-03, design plan §6.1): only the
/// hunks where the result matches none of the parents, which is where a conflict was resolved
/// or the merge changed something of its own.
///
/// It is read-only. Comments and viewed marks stay with the first-parent diff, whose lines they
/// are anchored to; this view has no line a comment could be anchored to on both sides.
@MainActor @Observable
public final class CombinedReview: DiffTableSource {
    public let commit: Commit
    public private(set) var files: [FileDiff] = []
    public private(set) var loading = true
    /// Why the combined diff could not be read.
    public private(set) var problem: Problem?
    public private(set) var rows: [DisplayRow] = []
    /// Bumped whenever `rows` or `files` change, so the table reloads.
    public private(set) var version = 0

    @ObservationIgnored private let repo: OpenedRepository
    @ObservationIgnored private let options: DiffOptions
    @ObservationIgnored private var collapsed: Set<Int> = []
    @ObservationIgnored private var forceShow: Set<Int> = []
    @ObservationIgnored private var encodings: [Int: DetectedEncoding] = [:]
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    private let decoding = TextDecoding(preferredLanguage: Locale.preferredLanguages.first ?? "en")

    init(commit: Commit, repo: OpenedRepository, options: DiffOptions) {
        self.commit = commit; self.repo = repo; self.options = options
    }

    /// Whether a commit can be shown this way: a merge, read through a backend that can produce
    /// a combined diff, with no more parents than the parser reads.
    nonisolated static func isAvailable(for commit: Commit, backend: any GitBackend) -> Bool {
        commit.parents.count >= 2 && commit.parents.count <= CombinedDiffParser.maxParents
            && backend is any CombinedGitBackend
    }

    /// Starts loading, once.
    public func start() {
        if loadTask == nil { loadTask = Task { await self.load() } }
    }

    /// Waits until the combined diff is loaded.
    public func loaded() async {
        start()
        await loadTask?.value
    }

    private func load() async {
        loading = true
        do {
            guard let backend = repo.backend as? any CombinedGitBackend else {
                throw GitError.corrupt("combined diff not available")
            }
            files = try await backend.combinedDiff(of: commit.oid, options: options)
            for i in files.indices { encodings[i] = detectEncoding(i) }
            rebuild()
        } catch {
            problem = ProblemGuide.problem(for: error, url: repo.url)
        }
        loading = false
    }

    private func rebuild() {
        // Every file shows its lines: a combined diff has no pointer summary to fall back to, and
        // hidden lines between hunks are not offered because they need not match every parent.
        let all = Set(files.indices)
        rows = DisplayRowBuilder(layout: .unified, collapsed: collapsed, forceShow: forceShow, pointerText: all)
            .rows(for: files)
            .filter { if case .expander = $0 { false } else { true } }
        version += 1
    }

    private func path(_ f: Int) -> String { files[f].raw?.newPath.description ?? "?" }

    private func detectEncoding(_ f: Int) -> DetectedEncoding {
        var sample: [UInt8] = []
        let file = files[f]
        lines: for h in file.hunks {
            for l in h.lines {
                sample += file.text(of: l); sample.append(0x0A)
                if sample.count > 65_536 { break lines }
            }
        }
        return decoding.detect(sample, attribute: nil, override: nil)
    }

    // MARK: DiffTableSource

    public var diffFiles: [FileDiff] { files }
    public var diffRows: [DisplayRow] { rows }
    public func decorations(for ref: LineRef) -> LineDecorations { .none }
    public func decorationsVersion(file: Int) -> Int { 0 }

    public func encoding(file: Int) -> DetectedEncoding {
        encodings[file] ?? DetectedEncoding(encoding: .utf8, source: .utf8)
    }

    public func header(file: Int) -> FileHeaderInfo {
        let f = files[file]
        let enc = encoding(file: file)
        let name = TextDecoding.choices.first { $0.encoding == enc.encoding }?.id ?? "\(enc.encoding)"
        var mode: String?
        if let r = f.raw, !r.oldMode.isEmpty, r.oldMode != r.newMode, r.oldMode != "000000", r.newMode != "000000" {
            mode = "\(r.oldMode) → \(r.newMode)"
        }
        return FileHeaderInfo(path: path(file), status: f.raw?.status.letter, additions: f.additions,
                              deletions: f.deletions, isBinary: f.isBinary, modeChange: mode,
                              collapsed: collapsed.contains(file), encodingName: name,
                              encodingUnknown: enc.isUnknown)
    }

    /// No comments here, so there are no threads to show.
    public func threadView(_ id: ThreadID) -> AnyView { AnyView(EmptyView()) }
    public func threadVersion(_ id: ThreadID) -> Int { 0 }

    public func perform(_ action: DiffAction) { handle(action) }
    public func didScroll(topRow: Int) {}

    /// Carries out a user action. Comments, viewed marks, encodings and context expansion
    /// belong to the first-parent diff, so they do nothing here.
    public func handle(_ action: DiffAction) {
        switch action {
        case .toggleCollapsed(let f), .peek(let f):
            if collapsed.contains(f) { collapsed.remove(f) } else { collapsed.insert(f) }
            rebuild()
        case .showLarge(let f):
            forceShow.insert(f)
            rebuild()
        case .expand, .toggleViewed, .comment, .setEncoding, .showPointerText, .compareImages:
            break
        }
    }
}
