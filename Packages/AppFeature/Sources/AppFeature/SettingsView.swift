import AppKit
import DiffCore
import GitKit
import ReviewStore
import SwiftUI

// MARK: - Settings window (M2-16, design plan §7 "设置项")

/// The app's Settings window (⌘,): General, Appearance, Git, Review, Keys, Privacy and Data.
public struct SettingsView: View {
    @Bindable var model: RepositoryModel

    /// Shows the settings of `model`.
    public init(model: RepositoryModel) { self.model = model }

    public var body: some View {
        TabView {
            GeneralSettings(model: model)
                .tabItem { Label(L("General"), systemImage: "gearshape") }
            AppearanceSettings()
                .tabItem { Label(L("Appearance"), systemImage: "paintpalette") }
            GitSettings(model: model)
                .tabItem { Label(L("Git"), systemImage: "arrow.triangle.branch") }
            ReviewSettings(model: model)
                .tabItem { Label(L("Review"), systemImage: "checkmark.bubble") }
            KeySettings(model: model)
                .tabItem { Label(L("Keys"), systemImage: "keyboard") }
            PrivacySettings()
                .tabItem { Label(L("Privacy"), systemImage: "hand.raised") }
            DataSettings(model: model)
                .tabItem { Label(L("Data"), systemImage: "externaldrive") }
        }
        .frame(width: 560)
        .frame(minHeight: 360)
    }
}

/// Default view, context lines and restoring the last session.
struct GeneralSettings: View {
    @Bindable var model: RepositoryModel
    @AppStorage(SettingsKey.contextLines) private var contextLines = 3
    @AppStorage(SettingsKey.restoreLastSession) private var restoreLastSession = true

    var body: some View {
        Form {
            Picker(L("Default view"), selection: $model.layout) {
                Text(L("Unified")).tag(DisplayRowBuilder.Layout.unified)
                Text(L("Split")).tag(DisplayRowBuilder.Layout.split)
            }
            Stepper(value: $contextLines, in: 0...20) {
                Text(L("Context lines: %ld", contextLines))
            }
            .onChange(of: contextLines) { Task { await model.settingsChanged() } }
            Toggle(L("Reopen the last repository at launch"), isOn: $restoreLastSession)
        }
        .formStyle(.grouped)
    }
}

/// Theme, increased contrast, font, font size, tab width and word wrap (design plan §7, M2-17 mockup).
struct AppearanceSettings: View {
    @AppStorage(SettingsKey.theme) private var theme = "system"
    @AppStorage(PreferenceKey.fontSize) private var fontSize = 12.0
    @AppStorage(PreferenceKey.fontFamily) private var fontFamily = ""
    @AppStorage(PreferenceKey.wrapLines) private var wrapLines = false
    @AppStorage(SettingsKey.tabWidth) private var tabWidth = 4
    @State private var families: [String] = []

    /// Installed monospaced font families, sorted; SF Mono itself is the empty choice.
    static func monospacedFamilies() -> [String] {
        let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        let families = Set(names.compactMap { NSFont(name: $0, size: 12)?.familyName })
        return families.filter { !$0.hasPrefix(".") && $0 != "SF Mono" }.sorted()
    }

    var body: some View {
        Form {
            Section {
                Picker(L("Theme"), selection: $theme) {
                    Text(L("Match the system")).tag("system")
                    Text(L("Light")).tag("light")
                    Text(L("Dark")).tag("dark")
                }
                LabeledContent(L("Increase contrast")) {
                    Text(L("Follows the system")).foregroundStyle(.secondary)
                }
                .help(L("Turn it on in System Settings > Accessibility > Display; diff colours then keep 7:1."))
            } footer: {
                Text(L("Turn it on in System Settings > Accessibility > Display; diff colours then keep 7:1."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker(L("Font"), selection: $fontFamily) {
                    Text(verbatim: "SF Mono").tag("")
                    if !fontFamily.isEmpty && !families.contains(fontFamily) {
                        Text(verbatim: fontFamily).tag(fontFamily)
                    }
                    ForEach(families, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                Stepper(value: $fontSize, in: 9...24, step: 1) {
                    Text(L("Diff font size: %ld pt", Int(fontSize)))
                }
                Stepper(value: $tabWidth, in: 1...16) {
                    Text(L("Tab width: %ld spaces", tabWidth))
                }
                Toggle(L("Word wrap"), isOn: $wrapLines)
            } footer: {
                Text(L("When off, long lines scroll sideways in unified view and are cut at the edge in split view."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { if families.isEmpty { families = Self.monospacedFamilies() } }
    }
}

/// The git program, diff algorithm, rename threshold and whitespace (US-16).
struct GitSettings: View {
    @Bindable var model: RepositoryModel
    @AppStorage(SettingsKey.gitPath) private var gitPath = ""
    @AppStorage(SettingsKey.diffAlgorithm) private var algorithm = DiffOptions.Algorithm.histogram.rawValue
    @AppStorage(SettingsKey.renameThreshold) private var renameThreshold = 50
    @AppStorage(SettingsKey.showWhitespaceChanges) private var showWhitespace = true

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField(L("Git program"), text: $gitPath, prompt: Text(L("Found automatically")))
                    Button(L("Choose…")) { chooseGit() }
                }
            } footer: {
                Text(L("Used the next time a repository opens.")).foregroundStyle(.secondary)
            }
            Section {
                Picker(L("Diff algorithm"), selection: $algorithm) {
                    Text(verbatim: "histogram").tag(DiffOptions.Algorithm.histogram.rawValue)
                    Text(verbatim: "patience").tag(DiffOptions.Algorithm.patience.rawValue)
                    Text(verbatim: "myers").tag(DiffOptions.Algorithm.myers.rawValue)
                    Text(verbatim: "minimal").tag(DiffOptions.Algorithm.minimal.rawValue)
                }
                Stepper(value: $renameThreshold, in: 1...100, step: 5) {
                    Text(L("Rename similarity: %ld%%", renameThreshold))
                }
                Toggle(L("Show whitespace changes"), isOn: $showWhitespace)
            }
        }
        .formStyle(.grouped)
        .onChange(of: algorithm) { Task { await model.settingsChanged() } }
        .onChange(of: renameThreshold) { Task { await model.settingsChanged() } }
        .onChange(of: showWhitespace) { Task { await model.settingsChanged() } }
    }

    private func chooseGit() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.message = L("Choose the git program to use")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        gitPath = url.path
    }
}

/// Author name, automatic status and the Markdown export template.
struct ReviewSettings: View {
    @Bindable var model: RepositoryModel
    @AppStorage(PreferenceKey.authorName) private var authorName = ""
    @AppStorage(SettingsKey.autoStatus) private var autoStatus = false
    @State private var editingTemplate = false

    var body: some View {
        Form {
            TextField(L("Author name"), text: $authorName, prompt: Text(NSFullUserName()))
            Section {
                Toggle(L("Set the review status automatically"), isOn: $autoStatus)
                    .onChange(of: autoStatus) { Task { await model.settingsChanged() } }
            } footer: {
                Text(L("Marking a file viewed sets In progress, an open comment sets Changes requested, and resolving the last comment sets Approved."))
                    .foregroundStyle(.secondary)
            }
            LabeledContent(L("Markdown export")) {
                Button(L("Edit Template…")) { editingTemplate = true }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $editingTemplate) { TemplateEditor(model: model) }
    }
}

/// The single-key review shortcuts (1.1-05, US-14): click a key, press the new one. A key that
/// another command has is refused, with the reason shown below the list.
struct KeySettings: View {
    @Bindable var model: RepositoryModel
    @State private var recording: ReviewCommand?
    @State private var message: String?
    @State private var monitor: Any?

    var body: some View {
        Form {
            Section {
                ForEach(ReviewCommand.allCases, id: \.self) { c in
                    LabeledContent(c.title) {
                        HStack {
                            Button(recording == c ? L("Press a key…") : (model.keyBindings.binding(c)?.display ?? "")) {
                                start(c)
                            }
                            .frame(minWidth: 90)
                            .accessibilityIdentifier("keyBinding-\(c.rawValue)")
                            Button(L("Reset")) { reset(c) }
                                .disabled(model.keyBindings.isDefault(c))
                        }
                    }
                }
            } footer: {
                Text(message ?? L("Click a key, then press the new one: a letter, digit, Space or punctuation key, alone or with ⌥. Esc cancels."))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("keyBindingMessage")
            }
            HStack {
                Spacer()
                Button(L("Restore Defaults")) {
                    stop()
                    model.resetAllKeyBindings()
                    message = nil
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { stop() }
    }

    private func start(_ c: ReviewCommand) {
        stop()
        recording = c
        message = nil
        ReviewKeys.paused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        ReviewKeys.paused = false
    }

    private func record(_ event: NSEvent) {
        guard let c = recording else { return }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 { stop(); return }                         // Esc
        if mods.contains(.command) || mods.contains(.control) {
            message = L("⌘ and ⌃ belong to the menus. Use a key alone or with ⌥.")
            return
        }
        guard let chars = event.charactersIgnoringModifiers,
              let b = KeyBinding(key: chars, option: mods.contains(.option)) else {
            message = L("That key can't be used. Use a letter, digit, Space or punctuation key.")
            return
        }
        if let other = model.setKeyBinding(b, for: c) {
            message = L("%@ is already used by %@. Change that one first.", b.display, other.title)
        } else {
            message = L("%@ is now %@.", c.title, b.display)
        }
        stop()
    }

    private func reset(_ c: ReviewCommand) {
        stop()
        if let other = model.resetKeyBinding(c), let d = KeyBindings.defaults[c] {
            message = L("%@ is already used by %@. Change that one first.", d.display, other.title)
        } else {
            message = nil
        }
    }
}

/// Edits the parts of the Markdown export template (`{{…}}` fields stay as written).
struct TemplateEditor: View {
    @Bindable var model: RepositoryModel
    @Environment(\.dismiss) private var dismiss
    @State private var template = RepositoryModel.defaultMarkdownTemplate()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Markdown Export Template")).font(.headline)
            Text(L("Fields in double braces, like {{title}}, are filled in on export."))
                .font(.callout).foregroundStyle(.secondary)
            Form {
                part(L("Document"), $template.document)
                part(L("Each review"), $template.review)
                part(L("Each file"), $template.file)
                part(L("Each thread"), $template.thread)
                part(L("Each comment"), $template.comment)
            }
            .formStyle(.grouped)
            HStack {
                Button(L("Restore Default")) { template = RepositoryModel.defaultMarkdownTemplate() }
                Spacer()
                Button(L("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save")) { model.setMarkdownTemplate(template); dismiss() }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 560, height: 520)
        .onAppear { template = model.markdownTemplate() }
    }

    private func part(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline)
            TextEditor(text: text)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 48)
        }
    }
}

/// Update checks and crash reports (§9). Nothing leaves the Mac in this build.
struct PrivacySettings: View {
    @AppStorage(SettingsKey.sendCrashReports) private var crashReports = false

    var body: some View {
        Form {
            Section {
                Toggle(L("Check for updates"), isOn: .constant(false)).disabled(true)
            } footer: {
                Text(L("This build has no update check."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(L("Offer a diagnostic report after a crash"), isOn: $crashReports)
            } footer: {
                Text(L("When the app quits unexpectedly, it offers to make a diagnostic report the next time it opens. The report stays on this Mac until you send it yourself. Nothing is sent automatically."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// "设置 > 数据": restore from a backup, export every review, delete all review data (§10b).
struct DataSettings: View {
    @Bindable var model: RepositoryModel
    @State private var backups: [BackupInfo] = []
    @State private var restoring: BackupInfo?
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                if backups.isEmpty {
                    Text(L("No backups yet. One is made each day the app opens.")).foregroundStyle(.secondary)
                }
                ForEach(backups, id: \.url) { b in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(title(b))
                            Text(detail(b)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L("Restore…")) { restoring = b }
                    }
                }
            } header: {
                Text(L("Restore from Backup"))
            } footer: {
                Text(L("The current reviews are kept as a backup, so a restore can be undone."))
                    .foregroundStyle(.secondary)
            }
            Section {
                Button(L("Export All Reviews…")) { RootActions.exportAll(model) }
                    .disabled(model.repository == nil)
                Button(L("Delete All Review Data…"), role: .destructive) { confirmDelete = true }
            } footer: {
                Text(L("Every comment, status and viewed mark in every repository will be removed. Backups are kept."))
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent(L("Review data is kept in")) {
                    HStack {
                        Text(verbatim: (model.dataDirectory.path as NSString).abbreviatingWithTildeInPath)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(L("Show in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([model.dataDirectory])
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { backups = model.backups() }
        .confirmationDialog(L("Restore this backup?"), isPresented: restoringShown, presenting: restoring) { b in
            Button(L("Restore")) { Task { await model.restore(b); backups = model.backups() } }
            Button(L("Cancel"), role: .cancel) {}
        } message: { b in
            Text(L("Reviews will go back to how they were on %@.", b.date.formatted(date: .abbreviated, time: .shortened)))
        }
        .confirmationDialog(L("Delete all review data?"), isPresented: $confirmDelete) {
            Button(L("Delete"), role: .destructive) { Task { await model.deleteAllReviewData(); backups = model.backups() } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Every comment, status and viewed mark in every repository will be removed. Backups are kept."))
        }
    }

    private var restoringShown: Binding<Bool> {
        Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })
    }

    private func title(_ b: BackupInfo) -> String {
        let date = b.date.formatted(date: .abbreviated, time: .shortened)
        switch b.kind {
        case .daily: return L("Daily backup, %@", date)
        case .preMigration: return L("Before an upgrade, %@", date)
        case .replaced: return L("Replaced by a restore, %@", date)
        case .other: return b.url.lastPathComponent
        }
    }

    private func detail(_ b: BackupInfo) -> String {
        let size = (try? b.url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        guard let r = b.repositories, let c = b.comments else {
            return [L("Can't be read"), size].compactMap { $0 }.joined(separator: " · ")
        }
        return [L("%ld repositories, %ld comments", r, c), size].compactMap { $0 }.joined(separator: " · ")
    }
}
