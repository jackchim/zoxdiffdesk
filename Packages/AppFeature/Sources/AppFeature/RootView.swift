import DiffUI
import GitKit
import SwiftUI

/// The M0 window: commit list and a unified diff. Enough to demo the pipeline end to end.
public struct RootView: View {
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
            if model.trust?.needsDecision == true {
                Label("Safe mode", systemImage: "lock.shield").help("This repository configures its own commands; they are not run.")
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.open(url) }
        }
        .navigationTitle(model.url?.lastPathComponent ?? "ZoxDiffDesk")
    }
}
