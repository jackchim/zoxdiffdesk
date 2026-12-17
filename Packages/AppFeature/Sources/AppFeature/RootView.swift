import DiffUI
import GitKit
import SwiftUI

/// The main window: commit list and a unified diff, with the trust prompt from M1-25.
public struct RootView: View {
    private var promptShown: Binding<Bool> {
        // Every button answers the prompt itself, so the setter has nothing to do.
        Binding(get: { model.prompt != nil }, set: { _ in })
    }

    private var promptTitle: String {
        switch model.prompt {
        case .trust?: "This repository runs its own commands"
        case .ownership?: "This repository belongs to another user"
        case nil: ""
        }
    }

    private var promptMessage: String {
        switch model.prompt {
        case .trust(let report)?:
            let lines = report.entries.prefix(8).map { "\($0.key) = \($0.value)" }
            let more = report.entries.count > 8 ? "\n…and \(report.entries.count - 8) more" : ""
            return "Its git configuration asks to run these programs:\n\n" + lines.joined(separator: "\n") + more
                + "\n\nSafe mode runs none of them. Trusting runs only the clean/smudge filters; "
                + "diff drivers, external diff, fsmonitor and hooks never run."
        case .ownership(let path)?:
            return "git refuses to read \(path ?? "it") because another user owns it. "
                + "You can trust it for this session only; nothing is written to your git configuration."
        case nil:
            return ""
        }
    }

    @State private var model = RepositoryModel()
    @State private var picking = false

    public init() {}

    public var body: some View {
        NavigationSplitView {
            List(model.commits, id: \.oid.hex, selection: $model.selection) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.subject).lineLimit(1)
                    Text("\(String(c.oid.hex.prefix(8))) · \(c.authorName)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 300)
        } detail: {
            if let message = model.errorMessage {
                ContentUnavailableView("Can't read repository", systemImage: "exclamationmark.triangle",
                                       description: Text(message))
            } else if model.url == nil {
                ContentUnavailableView {
                    Label("Open a repository", systemImage: "folder")
                } actions: {
                    Button("Open…") { picking = true }
                }
            } else {
                DiffTableView(files: model.files)
            }
        }
        .toolbar {
            Button("Open…", systemImage: "folder") { picking = true }
            if model.mode == .safe {
                Label("Safe mode", systemImage: "lock.shield")
                    .help("This repository configures its own commands; they are not run.")
            } else if model.mode == .trusted {
                Label("Filters trusted", systemImage: "checkmark.shield")
                    .help("This repository's clean/smudge filters run. Diff drivers and hooks never do.")
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.open(url) }
        }
        .alert(promptTitle, isPresented: promptShown) {
            switch model.prompt {
            case .trust?:
                Button("Open in Safe Mode") { model.answerTrust(.safeMode) }.keyboardShortcut(.defaultAction)
                Button("Trust Filters") { model.answerTrust(.trustFilters) }
                Button("Cancel", role: .cancel) { model.dismissPrompt() }
            case .ownership?:
                Button("Trust for This Session") { model.trustOwnerForThisSession() }
                Button("Cancel", role: .cancel) { model.dismissPrompt() }
            case nil:
                EmptyView()
            }
        } message: {
            Text(promptMessage)
        }
        .navigationTitle(model.url?.lastPathComponent ?? "ZoxDiffDesk")
    }
}
