import AppKit
import DiffCore
import GitKit
import ReviewStore
import SwiftUI
import UniformTypeIdentifiers

/// The main window (design plan §7.1): repositories and refs, the commit list, and the
/// selected commit's diff with its file tree. Folders can be dropped anywhere on it (M1-10).
public struct RootView: View {
    @Bindable var model: RepositoryModel
    @State private var keyMonitor: Any?
    @AppStorage(SettingsKey.theme) private var theme = "system"

    /// Settings > Appearance > Theme, for every window; "system" follows macOS.
    static func apply(theme: String) {
        switch theme {
        case "dark": NSApp?.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp?.appearance = NSAppearance(named: .aqua)
        default: NSApp?.appearance = nil
        }
    }
    @State private var restored = false

    public init(model: RepositoryModel) { self.model = model }

    public var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 180, ideal: WindowLayout.sidebarWidth, max: 320)
        } content: {
            CommitListView(model: model)
                .navigationSplitViewColumnWidth(min: 260, ideal: WindowLayout.commitListWidth, max: 520)
        } detail: {
            DetailView(model: model)
        }
        .toolbar { toolbar }
        .onAppear { Self.apply(theme: theme) }
        .onChange(of: theme) { _, t in Self.apply(theme: t) }
        .navigationTitle(model.repository?.displayName ?? "ZoxDiffDesk")
        .navigationSubtitle(model.repository == nil ? "" : model.revision)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.open(url) }
            return true
        }
        .alert(promptTitle, isPresented: promptShown) { promptButtons } message: { Text(promptMessage) }
        .alert(model.errorTitle ?? L("Can't open the repository"), isPresented: errorShown) {
            ProblemButtons(model: model)
        } message: {
            Text(model.errorMessage ?? "")
        }
        .sheet(isPresented: $model.gitSetupShown) { GitSetupSheet(model: model) }
        .overlay(alignment: .top) {
            if model.paletteShown {
                ZStack(alignment: .top) {
                    // A click outside the palette closes it, as Esc does.
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { model.paletteShown = false }
                    CommandPaletteView(model: model)
                        .id(model.paletteQuery)
                        .padding(.top, 56)
                }
            }
        }
        .sheet(item: $model.diagnosticReport) { DiagnosticReportSheet(report: $0) }
        .sheet(item: $model.helpPage) { HelpSheet(page: $0, model: model) }
        .alert(model.noticeTitle ?? L("Import finished"), isPresented: noticeShown) {
            Button(L("OK")) { model.dismissNotice() }
        } message: {
            Text(model.notice ?? "")
        }
        .alert(crashPromptTitle, isPresented: crashPromptShown) {
            Button(model.crashPrompt == .askToTurnOn ? L("Turn On and Make Report") : L("Make Report")) {
                Task { await model.acceptCrashPrompt() }
            }
            .keyboardShortcut(.defaultAction)
            Button(L("Not Now"), role: .cancel) { model.dismissCrashPrompt() }
        } message: {
            Text(model.crashPrompt == .askToTurnOn
                 ? L("Turn on crash reports to be offered a diagnostic report after a crash. The report stays on this Mac until you send it yourself; you can change this in Settings > Privacy.")
                 : L("A diagnostic report can help find the cause. It stays on this Mac until you send it yourself."))
        }
        .onReceive(NotificationCenter.default.publisher(for: .zddCrashDiagnosed)) { _ in model.checkForCrash() }
        .task {
            guard !restored else { return }
            restored = true
            model.checkForCrash()
            await model.restoreLast()
        }
        .onAppear {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let handled = MainActor.assumeIsolated { ReviewKeys.handle(event, model: model) }
                return handled ? nil : event
            }
        }
        .onDisappear {
            if let m = keyMonitor { NSEvent.removeMonitor(m) }
            keyMonitor = nil
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(L("Open Repository…"), systemImage: "folder") { RootActions.openPanel(model) }
                .help(L("Open Repository… (⌘O)"))
        }
        ToolbarItem {
            Picker(L("Layout"), selection: $model.layout) {
                Label(L("Unified"), systemImage: "rectangle").tag(DisplayRowBuilder.Layout.unified)
                Label(L("Split"), systemImage: "rectangle.split.2x1").tag(DisplayRowBuilder.Layout.split)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("layoutPicker")
            .accessibilityValue(model.layout == .split ? L("Split") : L("Unified"))
            .help(L("Unified (⌘1) or split (⌘2) view"))
        }
        ToolbarItem {
            Toggle(isOn: $model.showFileTree) { Label(L("File Tree"), systemImage: "sidebar.squares.left") }
                .help(L("Show or hide the file tree (⌥⌘B)"))
        }
        ToolbarItem(placement: .primaryAction) {
            CommitSearchField(model: model)
        }
        if let mode = model.repository?.mode, mode != .normal {
            ToolbarItem {
                if mode == .safe {
                    Label(L("Safe mode"), systemImage: "lock.shield")
                        .help(L("This repository configures its own commands; they are not run."))
                } else {
                    Label(L("Filters trusted"), systemImage: "checkmark.shield")
                        .help(L("This repository's clean/smudge filters run. Diff drivers and hooks never do."))
                }
            }
        }
    }

    // MARK: Prompts (M1-25)

    private var promptShown: Binding<Bool> {
        // Every button answers the prompt itself, so the setter has nothing to do.
        Binding(get: { model.prompt != nil }, set: { _ in })
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { model.errorMessage != nil && model.prompt == nil && !model.gitSetupShown },
                set: { if !$0 && !model.gitSetupShown { model.dismissError() } })
    }

    private var crashPromptShown: Binding<Bool> {
        Binding(get: { model.crashPrompt != nil && model.prompt == nil && model.errorMessage == nil },
                set: { if !$0 { model.dismissCrashPrompt() } })
    }

    private var crashPromptTitle: String {
        L("ZoxDiffDesk quit unexpectedly last time")
    }

    private var noticeShown: Binding<Bool> {
        Binding(get: { model.notice != nil && model.errorMessage == nil && model.prompt == nil },
                set: { if !$0 { model.dismissNotice() } })
    }

    private var promptTitle: String {
        switch model.prompt {
        case .trust?: L("This repository runs its own commands")
        case .ownership?: L("This repository belongs to another user")
        case nil: ""
        }
    }

    private var promptMessage: String {
        switch model.prompt {
        case .trust(let report)?:
            let lines = report.entries.prefix(8).map { "\($0.key) = \($0.value)" }.joined(separator: "\n")
            let more = report.entries.count > 8 ? "\n" + L("…and %d more", report.entries.count - 8) : ""
            return L("Its git configuration asks to run these programs:") + "\n\n" + lines + more + "\n\n"
                + L("Safe mode runs none of them. Trusting runs only the clean/smudge filters; diff drivers, external diff, fsmonitor and hooks never run.")
        case .ownership(let path)?:
            return L("git refuses to read %@ because another user owns it. You can trust it for this session only; nothing is written to your git configuration.",
                     path ?? model.url?.path ?? "")
        case nil:
            return ""
        }
    }

    @ViewBuilder private var promptButtons: some View {
        switch model.prompt {
        case .trust?:
            Button(L("Open in Safe Mode")) { Task { await model.answerTrust(.safeMode) } }.keyboardShortcut(.defaultAction)
            Button(L("Trust Filters")) { Task { await model.answerTrust(.trustFilters) } }
            Button(L("Cancel"), role: .cancel) { model.dismissPrompt() }
        case .ownership?:
            Button(L("Trust for This Session")) { Task { await model.trustOwnerForThisSession() } }
            Button(L("Cancel"), role: .cancel) { model.dismissPrompt() }
        case nil:
            EmptyView()
        }
    }
}

/// Actions shared by the toolbar and the menus.
@MainActor
public enum RootActions {
    /// ⌘O: choose a folder.
    public static func openPanel(_ model: RepositoryModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Open")
        panel.message = L("Choose a folder inside a git repository")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.open(url) }
    }

    /// "Locate…": choose the new folder of a moved repository.
    public static func relocate(_ model: RepositoryModel, identity: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Open")
        panel.message = L("Choose the repository's new folder")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.relocate(identity: identity, to: url) }
    }

    /// Settings > Git > git path, from the git setup guide.
    public static func chooseGit(_ model: RepositoryModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/usr/local/bin")
        panel.prompt = L("Use This git")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.useGit(at: url) }
    }

    /// What a problem's button does.
    public static func perform(_ action: Problem.Action, _ model: RepositoryModel) {
        let problem = model.problem
        switch action {
        case .retry: Task { await model.retry() }
        case .chooseGit: chooseGit(model)
        case .gitSetupGuide: model.gitSetupShown = true
        case .copyDetails:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(problem.map { "\($0.code)\n\($0.details)" } ?? "", forType: .string)
            model.dismissError()
        case .showInFinder(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
            model.dismissError()
        case .relocate(let identity):
            model.dismissError()
            relocate(model, identity: identity)
        case .removeFromRecents(let identity): model.forget(identity: identity)
        case .privacySettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                NSWorkspace.shared.open(url)
            }
        case .restoreBackup:
            model.dismissError()
            NSApp?.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    /// The button title of an action.
    static func title(_ action: Problem.Action) -> String {
        switch action {
        case .retry: L("Try Again")
        case .chooseGit: L("Choose git…")
        case .gitSetupGuide: L("How to Install git")
        case .copyDetails: L("Copy Details")
        case .showInFinder: L("Show in Finder")
        case .relocate: L("Locate…")
        case .removeFromRecents: L("Remove from List")
        case .privacySettings: L("Open Privacy Settings")
        case .restoreBackup: L("Restore a Backup…")
        }
    }

    /// Review > Export: the commit or session on screen as Markdown or JSON (M2-15).
    public static func export(_ model: RepositoryModel, _ format: RepositoryModel.ExportFormat) {
        Task {
            do {
                let file = try await model.exportCurrent(format)
                save(file.data, name: file.name, type: format == .json ? .json : markdownType, model: model)
            } catch {
                model.show(error: error)
            }
        }
    }

    /// Every review of the open repository as JSON.
    public static func exportAll(_ model: RepositoryModel) {
        Task {
            do {
                let file = try await model.exportAll()
                save(file.data, name: file.name, type: .json, model: model)
            } catch {
                model.show(error: error)
            }
        }
    }

    /// Adds reviews from a JSON export (US-15).
    public static func importPanel(_ model: RepositoryModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.prompt = L("Import")
        panel.message = L("Choose a review export (.json) made by ZoxDiffDesk")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await model.importReviews(from: try Data(contentsOf: url)) } catch { model.show(error: error) }
        }
    }

    /// Writes the open commit's review to `git notes`, after saying what it writes (1.1-06).
    public static func exportToNotes(_ model: RepositoryModel) {
        let alert = NSAlert()
        alert.messageText = L("Save this review to git notes?")
        alert.informativeText = L("ZoxDiffDesk writes this commit's comments, status and viewed files to refs/notes/zoxdiffdesk in the repository, replacing a note already there. Nothing else in the repository changes, and nothing is pushed.")
        alert.addButton(withTitle: L("Save to Notes"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do { try await model.exportToNotes() } catch { model.show(error: error) }
        }
    }

    /// Adds the review in the open commit's note.
    public static func importFromNotes(_ model: RepositoryModel) {
        Task {
            do { try await model.importFromNotes() } catch { model.show(error: error) }
        }
    }

    private static let markdownType = UTType(filenameExtension: "md") ?? .plainText

    private static func save(_ data: Data, name: String, type: UTType, model: RepositoryModel) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { model.show(error: error) }
    }
}

// MARK: - Sidebar

/// Recent repositories, then the open repository's branches and tags.
struct SidebarView: View {
    @Bindable var model: RepositoryModel
    @State private var newSession = false

    private func refs(_ prefix: String) -> [Ref] {
        model.refs.filter { $0.name.hasPrefix(prefix) && !$0.name.hasSuffix("/HEAD") }
    }

    var body: some View {
        List {
            Section(L("Recent")) {
                if model.recents.items.isEmpty {
                    Text(L("Drop a folder here or press ⌘O")).foregroundStyle(.secondary).font(.callout)
                }
                ForEach(model.recents.items, id: \.identity) { item in
                    let available = model.isAvailable(item)
                    Button {
                        Task { await model.open(URL(fileURLWithPath: item.path, isDirectory: true)) }
                    } label: {
                        Label(item.displayName, systemImage: item.identity == model.repository?.identity ? "folder.fill" : "folder")
                    }
                    .buttonStyle(.plain)
                    // §4.8: a moved or deleted repository stays listed, greyed, with "Locate…".
                    .foregroundStyle(available ? Color.primary : Color.secondary)
                    .help(available ? item.path : L("Not found at %@", item.path))
                    .contextMenu {
                        if !available {
                            Button(L("Locate…")) { RootActions.relocate(model, identity: item.identity) }
                        }
                        Button(L("Remove from List")) { model.forget(item) }
                        Button(L("Show in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                        }
                    }
                }
            }
            if model.repository != nil {
                Section(L("Working Tree")) {
                    Button { Task { await model.showWorkingTree() } } label: {
                        Label(L("Uncommitted Changes"), systemImage: "pencil.and.list.clipboard")
                    }
                    .buttonStyle(.plain)
                    .fontWeight(model.workingTree != nil ? .semibold : .regular)
                    .help(L("Review and stage changes that aren't committed yet"))
                }
                sessionSection
                if let review = model.review, !review.unresolvedThreads.isEmpty {
                    UnresolvedSection(review: review)
                }
                refSection(L("Branches"), prefix: "refs/heads/", icon: "arrow.triangle.branch")
                refSection(L("Remote Branches"), prefix: "refs/remotes/", icon: "network")
                refSection(L("Tags"), prefix: "refs/tags/", icon: "tag")
            }
        }
        .listStyle(.sidebar)
        .sheet(isPresented: $newSession) { NewSessionSheet(model: model) }
        .onReceive(NotificationCenter.default.publisher(for: .zddNewRangeReview)) { _ in newSession = true }
    }

    /// Range reviews of this repository (M2-03, M2-11).
    private var sessionSection: some View {
        Section(L("Review Sessions")) {
            Button { newSession = true } label: { Label(L("New Range Review…"), systemImage: "plus") }
                .buttonStyle(.plain)
                .help(L("Review every change on a branch since it left another, like a pull request"))
            ForEach(model.sessions) { s in
                Button { Task { await model.open(session: s) } } label: {
                    HStack(spacing: 6) {
                        Label(s.title, systemImage: "arrow.triangle.pull").lineLimit(1)
                        Spacer(minLength: 4)
                        if s.status != .unreviewed { StatusBadge(status: s.status) }
                    }
                }
                .buttonStyle(.plain)
                .fontWeight(model.activeSession?.id == s.id ? .semibold : .regular)
                .contextMenu {
                    Button(L("Delete Session"), role: .destructive) { Task { await model.delete(session: s) } }
                }
            }
        }
    }

    @ViewBuilder private func refSection(_ title: String, prefix: String, icon: String) -> some View {
        let list = refs(prefix)
        if !list.isEmpty {
            Section(title) {
                ForEach(list, id: \.name) { ref in
                    let name = String(ref.name.dropFirst(prefix.count))
                    Button { Task { await model.show(revision: name) } } label: {
                        Label(name, systemImage: icon).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .fontWeight(model.revision == name ? .semibold : .regular)
                }
            }
        }
    }
}

/// Unresolved comments of what is shown, with their place; a click shows the comment (M2-11).
struct UnresolvedSection: View {
    let review: CommitReview

    var body: some View {
        Section(L("Unresolved Comments (%d)", review.unresolvedThreads.count)) {
            ForEach(review.unresolvedThreads, id: \.id) { t in
                if let id = t.id {
                    Button { review.scroll(toThread: id) } label: { row(t, id: id) }
                        .buttonStyle(.plain)
                        .disabled(review.isOutdated(id))
                }
            }
        }
    }

    private func row(_ t: ThreadRecord, id: ThreadID) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("\((t.path as NSString).lastPathComponent):\(review.anchorLine(t) ?? t.lineEnd)")
                    .font(.caption.monospaced()).lineLimit(1)
                if review.isOutdated(id) {
                    Text(L("Outdated")).font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                        .help(L("The lines this comment was on changed; it is kept here."))
                }
            }
            Text(review.firstComment(id)?.bodyMd ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .help(t.path)
    }
}

/// Chooses `base` and `head` for a new range review.
struct NewSessionSheet: View {
    let model: RepositoryModel
    @Environment(\.dismiss) private var dismiss
    @State private var base = ""
    @State private var head = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("New Range Review")).font(.headline)
            Text(L("Shows the changes on the head branch since it left the base, as a pull request would."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                Picker(L("Base"), selection: $base) {
                    ForEach(model.refNames, id: \.self) { Text($0).tag($0) }
                }
                Picker(L("Head"), selection: $head) {
                    ForEach(model.refNames, id: \.self) { Text($0).tag($0) }
                }
            }
            HStack {
                Spacer()
                Button(L("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Start Review")) {
                    let b = base, h = head
                    dismiss()
                    Task { await model.openSession(base: b, head: h) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(base.isEmpty || head.isEmpty || base == head)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            let names = model.refNames
            base = ["main", "master", "trunk", "develop"].first(where: names.contains) ?? names.first ?? ""
            head = names.first { $0 != base } ?? ""
        }
    }
}

// MARK: - Commit list

/// The commit list (M1-12): pages of 500, review status badges and a status filter (US-09).
struct CommitListView: View {
    @Bindable var model: RepositoryModel
    @State private var revisionText = ""
    @State private var pathText = ""
    @FocusState private var revisionFocused: Bool
    /// Raised to give the keyboard to the commit list.
    @State private var listRequest: Int?

    var body: some View {
        VStack(spacing: 0) {
            TextField(L("Branch, tag or range (main..feature)"), text: $revisionText)
                .textFieldStyle(.roundedBorder)
                .focused($revisionFocused)
                .onSubmit { Task { await model.show(revision: revisionText) } }
                .padding([.horizontal, .top], 8)
            filters
                .padding(8)
            Divider()
            if model.repository == nil {
                ContentUnavailableView {
                    Label(L("No repository"), systemImage: "folder.badge.questionmark")
                } description: {
                    Text(L("Drop a folder here or press ⌘O"))
                } actions: {
                    Button(L("Open Repository…")) { RootActions.openPanel(model) }
                    Button(L("Getting Started")) { model.helpPage = .gettingStarted }
                        .buttonStyle(.link)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                commitList
                if !model.searchText.isEmpty || model.statusFilter != nil {
                    searchFooter(found: model.visibleCommits.count)
                }
            }
        }
        // Without this the window starts with the keyboard in the range field, where J and K are
        // typed instead of moving through the commits.
        .onChange(of: model.repository?.identity, initial: true) { _, id in
            if id != nil { listRequest = (listRequest ?? 0) + 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .zddFocusCommitList)) { _ in listRequest = (listRequest ?? 0) + 1 }
        .onChange(of: model.revision) { _, r in revisionText = r == "HEAD" ? "" : r }
        .onChange(of: model.pathFilter) { _, p in pathText = p }
        .onReceive(NotificationCenter.default.publisher(for: .zddFocusRevision)) { _ in moveKeyboard(to: $revisionFocused) }
    }
}

extension CommitListView {
    /// The loaded commits that pass the search and filters, with the search words in bold.
    var commitList: some View {
        let query = CommitSearch.Query(model.searchText)
        return List(selection: $model.selection) {
            ForEach(model.visibleCommits) { (c: Commit) in
                CommitRow(commit: c, status: model.status(of: c), shallowEdge: model.shallowBoundary.contains(c.oid),
                          query: query)
                    .tag(c.oid)
                    .onAppear { if c.oid == model.commits.last?.oid { Task { await model.loadMore() } } }
            }
            if model.loadingMore {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .listStyle(.inset)
        .measuresRowsAgain(when: [model.visibleCommits.count, model.shallowBoundary.count])
        .accessibilityIdentifier("commitList")
        .takesKeyboard(.list, request: listRequest)
        .overlay { emptyList }
    }

    /// Shown over an empty list: no commits, or nothing matches the search.
    @ViewBuilder var emptyList: some View {
        if model.visibleCommits.isEmpty && !model.loadingMore {
            if model.searchText.isEmpty {
                ContentUnavailableView(L("No commits"), systemImage: "tray")
            } else {
                ContentUnavailableView.search(text: model.searchText)
            }
        }
    }

    /// The path filter, as a field or, once set, a removable token; and the status filter.
    @ViewBuilder var filters: some View {
        HStack(spacing: 6) {
            if model.pathFilter.isEmpty {
                TextField(L("Filter by path"), text: $pathText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await model.show(path: pathText) } }
                    .help(L("Show only commits that change this file or folder"))
            } else {
                PathToken(path: model.pathFilter) { Task { await model.show(path: "") } }
                Spacer(minLength: 4)
            }
            Picker(L("Status"), selection: $model.statusFilter) {
                Text(L("All Statuses")).tag(ReviewStatus?.none)
                ForEach(ReviewStatus.allCases, id: \.self) { s in Text(StatusBadge.title(s)).tag(Optional(s)) }
            }
            .labelsHidden()
            .fixedSize()
            .help(L("Show only commits with this review status"))
        }
    }

    /// How many of the loaded commits match, and a button that loads older ones.
    func searchFooter(found: Int) -> some View {
        VStack(spacing: 6) {
            Divider()
            Text(model.hasMore ? L("Found %ld in the last %ld commits", found, model.commits.count)
                               : L("Found %ld in all %ld commits", found, model.commits.count))
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.hasMore {
                Button(L("Search Older Commits")) { Task { await model.loadMore() } }
                    .disabled(model.loadingMore)
            }
        }
        .padding(.bottom, 8)
    }
}

/// The path filter above the commit list; the cross removes it.
struct PathToken: View {
    let path: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder").foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text(L("Path")).font(.caption)
            Text(verbatim: path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
            Button(action: remove) { Image(systemName: "xmark").font(.caption2.weight(.semibold)) }
                .accessibilityLabel(L("Remove path filter"))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L("Show commits that change any file"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.accentColor.opacity(0.13)))
        .help(L("Showing only commits that change %@", path))
    }
}

/// The commit search field in the toolbar (M2-17 mockup); ⌥⌘F focuses it.
struct CommitSearchField: View {
    @Bindable var model: RepositoryModel
    @FocusState private var focused: Bool
    @State private var request: Int?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(L("Search commits, authors and hashes"), text: $model.searchText)
                .textFieldStyle(.plain)
                .focused($focused)
                .takesKeyboard(.textField, request: request)
                .accessibilityIdentifier("searchField")
                .onExitCommand {
                    model.searchText = ""
                    NotificationCenter.default.post(name: .zddFocusCommitList, object: nil)
                }
            if model.searchText.isEmpty {
                Text(verbatim: "⌥⌘F").font(.caption).foregroundStyle(.tertiary)
            } else {
                Button { model.searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel(L("Clear the search"))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(L("Clear the search"))
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(focused ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor), lineWidth: focused ? 2 : 1))
        .disabled(model.repository == nil)
        .help(L("Search commit messages, authors and hashes (⌥⌘F)"))
        .onReceive(NotificationCenter.default.publisher(for: .zddFocusSearch)) { _ in request = (request ?? 0) + 1 }
    }
}

extension Notification.Name {
    /// ⇧⌘R: focus the revision field to choose what to compare.
    static let zddFocusRevision = Notification.Name("zddFocusRevision")
    /// ⌥⌘F: focus the commit search field.
    static let zddFocusSearch = Notification.Name("zddFocusSearch")
    /// Esc in the search field: back to the commit list, so J and K work again.
    static let zddFocusCommitList = Notification.Name("zddFocusCommitList")
}

struct CommitRow: View {
    let commit: Commit
    let status: ReviewStatus
    /// The last commit of a shallow clone (§4.8).
    var shallowEdge = false
    /// The commit search; its words are bold in the subject.
    var query = CommitSearch.Query("")

    /// `text` with every case-insensitive occurrence of each word in bold.
    static func emphasised(_ text: String, words: [String]) -> AttributedString {
        var ranges: [Range<String.Index>] = []
        for w in words where !w.isEmpty {
            var from = text.startIndex
            while from < text.endIndex, let r = text.range(of: w, options: .caseInsensitive, range: from..<text.endIndex) {
                ranges.append(r)
                from = r.upperBound
            }
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        var out = AttributedString(), at = text.startIndex
        for r in ranges {
            let start = max(r.lowerBound, at)
            guard start < r.upperBound else { continue }
            out += AttributedString(String(text[at..<start]))
            var bold = AttributedString(String(text[start..<r.upperBound]))
            bold.inlinePresentationIntent = .stronglyEmphasized
            out += bold
            at = r.upperBound
        }
        out += AttributedString(String(text[at...]))
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(query.isEmpty ? AttributedString(commit.subject) : Self.emphasised(commit.subject, words: query.words))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if status != .unreviewed { StatusBadge(status: status) }
            }
            HStack(spacing: 6) {
                Text(String(commit.oid.hex.prefix(8))).font(.caption.monospaced())
                Text(commit.authorName).lineLimit(1)
                Spacer(minLength: 4)
                Text(commit.authorDate, style: .date)
                if commit.isMerge {
                    Image(systemName: "arrow.triangle.merge").help(L("Merge commit")).accessibilityLabel(L("Merge commit"))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if shallowEdge {
                Label(L("Earlier history isn't in this clone"), systemImage: "scissors")
                    .font(.caption).foregroundStyle(.orange)
                    .help(L("This is a shallow clone. Run git fetch --unshallow in Terminal to get the rest."))
            }
        }
        .padding(.vertical, 2)
    }
}

/// Review status as a small coloured label.
struct StatusBadge: View {
    let status: ReviewStatus

    static func title(_ s: ReviewStatus) -> String {
        switch s {
        case .unreviewed: L("Unreviewed")
        case .inProgress: L("In progress")
        case .approved: L("Approved")
        case .changesRequested: L("Changes requested")
        }
    }

    static func color(_ s: ReviewStatus) -> Color {
        switch s {
        case .unreviewed: .secondary
        case .inProgress: .orange
        case .approved: .green
        case .changesRequested: .red
        }
    }

    var body: some View {
        Text(Self.title(status))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(Self.color(status))
            .background(Capsule().fill(Self.color(status).opacity(0.15)))
    }
}
