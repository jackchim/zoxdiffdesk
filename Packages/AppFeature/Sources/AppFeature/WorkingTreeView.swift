import AppKit
import DiffCore
import DiffUI
import SwiftUI

/// Uncommitted changes (US-11): the staged, unstaged and untracked files with a button each to
/// stage or unstage them, beside the diff of the selected file.
struct WorkingTreeView: View {
    @Bindable var model: RepositoryModel
    @Bindable var review: WorkingTreeReview
    @AppStorage(PreferenceKey.fontSize) private var fontSize = 12.0
    @AppStorage(PreferenceKey.fontFamily) private var fontFamily = ""
    @AppStorage(PreferenceKey.wrapLines) private var wrapLines = false
    @AppStorage(SettingsKey.tabWidth) private var tabWidth = 4

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let p = review.actionProblem {
                StagingProblemBanner(review: review, problem: p)
                Divider()
            }
            if model.repository?.mode == .safe {
                Text(L("Safe mode: the repository's filters are not applied, so this may differ from git status."))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                Divider()
            }
            if let p = review.problem {
                ContentUnavailableView {
                    Label(p.title, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(p.message)
                } actions: {
                    Button(L("Try Again")) { Task { await review.reload() } }
                }
            } else if review.loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if review.entries.isEmpty {
                ContentUnavailableView(L("No uncommitted changes"), systemImage: "checkmark.circle",
                                       description: Text(L("The working tree and the index match HEAD.")))
            } else {
                HSplitView {
                    WorkingTreeList(review: review)
                        .frame(minWidth: 200, idealWidth: 280, maxWidth: 480)
                    if review.files.isEmpty {
                        ContentUnavailableView(L("No file selected"), systemImage: "doc")
                            .frame(minWidth: 400)
                    } else {
                        DiffTableView(source: review, version: review.version, decorationsVersion: review.decorationsTick,
                                      metrics: metrics)
                            .frame(minWidth: 400)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(L("Uncommitted Changes")).font(.title3.weight(.semibold))
            Spacer()
            Text(L("%d staged · %d unstaged · %d untracked", review.staged.count, review.unstaged.count,
                   review.untracked.count))
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button(L("Refresh"), systemImage: "arrow.clockwise") { Task { await review.reload() } }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(L("Read the working tree and the index again"))
        }
        .padding(12)
    }

    private var metrics: DiffMetrics {
        var m = DiffMetrics()
        m.fontSize = CGFloat(min(max(fontSize, 9), 24))
        m.tabWidth = min(max(tabWidth, 1), 16)
        m.fontFamily = fontFamily
        m.wrapLines = wrapLines
        return m
    }
}

/// The three groups; each row has its stage or unstage button.
struct WorkingTreeList: View {
    @Bindable var review: WorkingTreeReview

    var body: some View {
        List(selection: $review.selection) {
            ForEach(WorkingTreeReview.Group.allCases, id: \.self) { group in
                let entries = review.entries(in: group)
                if !entries.isEmpty {
                    Section(Self.title(group, count: entries.count)) {
                        ForEach(entries) { e in
                            WorkingTreeRow(review: review, entry: e).tag(e.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    static func title(_ group: WorkingTreeReview.Group, count: Int) -> String {
        switch group {
        case .staged: L("Staged (%d)", count)
        case .unstaged: L("Unstaged (%d)", count)
        case .untracked: L("Untracked (%d)", count)
        }
    }
}

struct WorkingTreeRow: View {
    let review: WorkingTreeReview
    let entry: WorkingTreeReview.Entry

    var body: some View {
        HStack(spacing: 5) {
            Text(String(entry.letter))
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(FileTreeRow.color(entry.group == .untracked ? "A" : entry.letter))
                .frame(width: 12)
            Text((entry.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if entry.isConflict {
                Text(L("Conflict")).font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .help(L("Resolve merge conflicts with your own tools; ZoxDiffDesk doesn't stage them."))
            } else if entry.isBinary {
                Text(L("bin")).foregroundStyle(.secondary).font(.callout)
            } else {
                Text("+\(entry.additions)").foregroundStyle(.green).font(.callout)
                Text("−\(entry.deletions)").foregroundStyle(.red).font(.callout)
            }
            if review.canStage && !entry.isConflict {
                if review.busy.contains(entry.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Button(entry.group == .staged ? L("Unstage") : L("Stage")) {
                        Task { await review.toggleStaged(entry.id) }
                    }
                    .controlSize(.small)
                    .help(entry.group == .staged ? L("Take this file out of the next commit")
                                                 : L("Put this file, as shown, into the next commit"))
                }
            }
        }
        .help(entry.path)
    }
}

/// Why a file was not staged; nothing was written.
struct StagingProblemBanner: View {
    let review: WorkingTreeReview
    let problem: Problem

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(problem.title).font(.callout.weight(.semibold))
                Text(problem.message).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let url = lockFile {
                Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .controlSize(.small)
            }
            Button(L("OK")) { review.dismissActionProblem() }.controlSize(.small)
        }
        .padding(8)
        .background(Color.orange.opacity(0.12))
    }

    /// The index lock, when another git process holds it.
    private var lockFile: URL? {
        for a in problem.actions { if case .showInFinder(let url) = a { return url } }
        return nil
    }
}
