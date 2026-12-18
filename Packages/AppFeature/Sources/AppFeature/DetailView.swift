import AppKit
import DiffCore
import DiffUI
import GitKit
import ReviewStore
import SwiftUI

/// The selected commit: its message, review status and progress, the file tree and the diff
/// (design plan §7.3 to §7.5).
struct DetailView: View {
    @Bindable var model: RepositoryModel
    @AppStorage(PreferenceKey.fontSize) private var fontSize = 12.0
    @AppStorage(PreferenceKey.fontFamily) private var fontFamily = ""
    @AppStorage(PreferenceKey.wrapLines) private var wrapLines = false
    @AppStorage(SettingsKey.tabWidth) private var tabWidth = 4

    var body: some View {
        if let workingTree = model.workingTree {
            WorkingTreeView(model: model, review: workingTree)
        } else if let review = model.review {
            VStack(spacing: 0) {
                if let session = review.session {
                    SessionHeader(review: review, session: session, headMoved: model.sessionHeadMoved,
                                  hasNewCommits: model.sessionHasNewCommits,
                                  reload: { Task { await model.reloadSession() } })
                } else {
                    CommitHeader(review: review)
                }
                Divider()
                if let saveProblem = review.saveProblem {
                    SaveProblemBanner(review: review, problem: saveProblem)
                    Divider()
                }
                if let message = review.errorMessage {
                    ContentUnavailableView {
                        Label(review.session == nil ? L("Can't show this commit") : L("Can't show this range"),
                              systemImage: "exclamationmark.triangle")
                    } description: {
                        Text((review.problem.map { $0.title + "\n" } ?? "") + message)
                    } actions: {
                        if let p = review.problem {
                            Button(L("Copy Details")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("\(p.code)\n\(p.details)", forType: .string)
                            }
                        }
                    }
                } else if review.showCombined, let combined = review.combined {
                    CombinedDiffBody(review: combined, metrics: metrics)
                } else if review.loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if review.files.isEmpty && review.unreadableFiles.isEmpty {
                    ContentUnavailableView(L("No changes"), systemImage: "doc",
                                           description: Text(review.session == nil ? L("This commit changes no files.")
                                                                                   : L("This range changes no files.")))
                } else {
                    if !review.unreadableFiles.isEmpty {
                        UnreadableFilesCard(files: review.unreadableFiles)
                        Divider()
                    }
                    if review.findBarShown {
                        FindBar(review: review)
                        Divider()
                    }
                    HSplitView {
                        if model.showFileTree {
                            FileTreeView(review: review)
                                .frame(minWidth: 180, idealWidth: 260, maxWidth: 480)
                        }
                        DiffTableView(source: review, version: review.version, decorationsVersion: review.decorationsTick,
                                      scrollRequest: review.scrollRequest, metrics: metrics)
                            .frame(minWidth: 400)
                    }
                    .sheet(item: Binding(get: { review.imageComparison }, set: { review.imageComparison = $0 })) { c in
                        ImageCompareView(comparison: c) { review.imageComparison = nil }
                    }
                }
            }
        } else {
            ContentUnavailableView(L("No commit selected"), systemImage: "text.magnifyingglass",
                                   description: Text(model.repository == nil ? L("Open a repository to start reviewing.") : L("Pick a commit from the list.")))
        }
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

/// Subject, author, hash, review status menu and the viewed count.
struct CommitHeader: View {
    let review: CommitReview

    var body: some View {
        let c = review.commit
        let progress = review.progress
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(c.subject).font(.title3.weight(.semibold)).lineLimit(2).textSelection(.enabled)
                    .accessibilityIdentifier("commitSubject")
                Spacer()
                Menu {
                    ForEach(ReviewStatus.allCases, id: \.self) { s in
                        Button(StatusBadge.title(s) + shortcut(s)) { Task { await review.setStatus(s) } }
                    }
                } label: {
                    StatusBadge(status: review.status)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("reviewStatus")
                .accessibilityValue(StatusBadge.title(review.status))
                .help(L("Review status (⌥A approve, ⌥R request changes)"))
            }
            HStack(spacing: 10) {
                Text(c.authorName).fontWeight(.medium)
                Text(c.authorDate, format: .dateTime.year().month().day().hour().minute())
                Button(String(c.oid.hex.prefix(10))) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(c.oid.hex, forType: .string)
                }
                .buttonStyle(.plain)
                .font(.caption.monospaced())
                .help(L("Copy the full hash"))
                if review.canShowCombined {
                    Picker(L("Compare with"), selection: Binding(get: { review.showCombined },
                                                                 set: { review.showCombined = $0 })) {
                        Text(L("First parent")).tag(false)
                        Text(L("All parents")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("mergeDiffMode")
                    .help(L("A merge can be compared with its first parent, or with all parents at once to see how conflicts were resolved"))
                } else if c.parents.count > 1 {
                    Text(L("Merge: diff against the first parent")).foregroundStyle(.orange)
                }
                if review.isShallowBoundary {
                    Text(L("Shallow clone: its parents aren't here, so it is shown as a root commit"))
                        .foregroundStyle(.orange)
                }
                Spacer()
                if progress.total > 0 {
                    Text(L("%d/%d viewed", progress.viewed, progress.total)).monospacedDigit()
                        .accessibilityIdentifier("viewedCount")
                    ProgressView(value: Double(progress.viewed), total: Double(progress.total)).frame(width: 80)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if !c.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ScrollView {
                    Text(c.body.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func shortcut(_ s: ReviewStatus) -> String {
        switch s {
        case .approved: "  ⌥A"
        case .changesRequested: "  ⌥R"
        default: ""
        }
    }
}

/// A range session (M2-03): what is compared, the commits it was opened at, status and progress.
struct SessionHeader: View {
    let review: CommitReview
    let session: ReviewSessionRecord
    let headMoved: Bool
    /// The head branch moved while the review was open (M2-09).
    let hasNewCommits: Bool
    let reload: () -> Void

    var body: some View {
        let progress = review.progress
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label(session.title, systemImage: "arrow.triangle.pull").font(.title3.weight(.semibold))
                    .textSelection(.enabled)
                Spacer()
                Menu {
                    ForEach(ReviewStatus.allCases, id: \.self) { s in
                        Button(StatusBadge.title(s)) { Task { await review.setStatus(s) } }
                    }
                } label: {
                    StatusBadge(status: review.status)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L("Review status (⌥A approve, ⌥R request changes)"))
            }
            HStack(spacing: 10) {
                Text(L("Changes on %@ since it left %@", session.headRef, session.baseRef))
                Text(L("head %@", String(review.commit.oid.hex.prefix(8)))).font(.caption.monospaced())
                if let base = review.parent {
                    Text(L("merge base %@", String(base.hex.prefix(8)))).font(.caption.monospaced())
                }
                Spacer()
                if progress.total > 0 {
                    Text(L("%d/%d viewed", progress.viewed, progress.total)).monospacedDigit()
                    ProgressView(value: Double(progress.viewed), total: Double(progress.total)).frame(width: 80)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            if headMoved {
                Label(L("%@ has new commits since you last opened this review. Files that changed are no longer marked viewed.",
                        session.headRef), systemImage: "arrow.clockwise")
                    .font(.callout).foregroundStyle(.orange)
            }
            if hasNewCommits {
                HStack(spacing: 8) {
                    Label(L("%@ has new commits.", session.headRef), systemImage: "arrow.triangle.2.circlepath")
                        .font(.callout).foregroundStyle(.orange)
                    Button(L("Show New Commits"), action: reload).controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Files of the commit as a tree (M1-13): status letter, +/− counts and a filter.
struct FileTreeView: View {
    @Bindable var review: CommitReview

    var body: some View {
        VStack(spacing: 0) {
            TextField(L("Filter files (*.swift, src/**)"), text: $review.filter)
                .textFieldStyle(.roundedBorder)
                .padding(8)
            HStack {
                Text(L("%d files", review.tree.fileCount))
                Spacer()
                Text("+\(review.tree.additions)").foregroundStyle(.green)
                Text("−\(review.tree.deletions)").foregroundStyle(.red)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
            Divider()
            List(review.tree.roots, children: \.children) { node in
                FileTreeRow(node: node, review: review)
            }
            .listStyle(.sidebar)
        }
    }
}

struct FileTreeRow: View {
    let node: FileTree.Node
    let review: CommitReview

    var body: some View {
        if let f = node.fileIndex {
            Button { review.scroll(toFile: f) } label: {
                HStack(spacing: 5) {
                    Text(node.status.map(String.init) ?? " ")
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(Self.color(node.status))
                        .frame(width: 12)
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                        .fontWeight(review.currentFile == f ? .semibold : .regular)
                    Spacer(minLength: 4)
                    if review.isViewed(f) {
                        Image(systemName: "checkmark").foregroundStyle(.secondary).help(L("Viewed")).accessibilityLabel(L("Viewed"))
                    }
                    if node.isBinary {
                        Text(L("bin")).foregroundStyle(.secondary)
                    } else {
                        Text("+\(node.additions)").foregroundStyle(.green)
                        Text("−\(node.deletions)").foregroundStyle(.red)
                    }
                }
                .font(.callout)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(node.oldPath.map { "\($0) → \(node.path)" } ?? node.path)
        } else {
            Label(node.name, systemImage: "folder").lineLimit(1)
        }
    }

    static func color(_ status: Character?) -> Color {
        switch status {
        case "A": .green
        case "D": .red
        case "R", "C": .blue
        case "M", "T": .orange
        default: .secondary
        }
    }
}

/// The bar ⌘F opens above the diff (M2-13): the query, where the current hit is in the list,
/// and buttons for ⌘G and ⇧⌘G. Esc closes it.
struct FindBar: View {
    let review: CommitReview
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(L("Find in this diff"), text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .frame(maxWidth: 320)
                .accessibilityIdentifier("findField")
                .onSubmit { Task { await review.findNext() } }
            Text(summary).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .accessibilityIdentifier("findSummary")
            Button { Task { await review.findNext(by: -1) } } label: { Image(systemName: "chevron.up") }
                .help(L("Previous Result"))
                .accessibilityLabel(L("Previous Result"))
                .disabled(review.findMatches.isEmpty)
            Button { Task { await review.findNext() } } label: { Image(systemName: "chevron.down") }
                .help(L("Next Result"))
                .accessibilityLabel(L("Next Result"))
                .disabled(review.findMatches.isEmpty)
            Spacer()
            Button(L("Done")) { review.hideFindBar() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .onAppear { text = review.findQuery }
        .focusOnAppear($focused)
        .onChange(of: review.findFocusToken) { _, _ in moveKeyboard(to: $focused) }
        .task(id: text) {
            // Waits for typing to pause before searching a large diff again.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await review.find(text)
        }
    }

    private var summary: String {
        guard !review.findQuery.isEmpty else { return "" }
        guard let i = review.findIndex else { return L("No results") }
        return L("%ld of %ld", i + 1, review.findMatches.count)
    }
}

/// A merge compared with all of its parents (1.1-03): what the marks mean, then the diff.
struct CombinedDiffBody: View {
    let review: CombinedReview
    let metrics: DiffMetrics

    var body: some View {
        if let p = review.problem {
            ContentUnavailableView {
                Label(L("Can't show the combined diff"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(p.title + "\n" + p.message)
            }
        } else if review.loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if review.files.isEmpty {
            ContentUnavailableView(L("Nothing beyond the parents"), systemImage: "arrow.triangle.merge",
                                   description: Text(L("Every change in this merge comes unchanged from one of its parents, so there were no conflicts to resolve by hand.")))
                .accessibilityIdentifier("combinedEmpty")
        } else {
            VStack(spacing: 0) {
                Text(L("Only hunks that differ from every parent are shown. Each line has one mark per parent: + the line is not in that parent, − the merge dropped a line that parent had. Comments and viewed marks belong to the first-parent diff."))
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .accessibilityIdentifier("combinedLegend")
                Divider()
                DiffTableView(source: review, version: review.version, decorationsVersion: 0,
                              scrollRequest: nil, metrics: metrics)
            }
        }
    }
}
