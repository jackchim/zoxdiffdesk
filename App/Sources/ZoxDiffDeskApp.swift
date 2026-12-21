import AppFeature
import SwiftUI

@main
struct ZoxDiffDeskApp: App {
    @State private var model = RepositoryModel.live()
    /// Keeps MetricKit's hang and crash diagnostics for diagnostic reports (M2-24).
    @State private var metrics = MetricKitCollector(paths: .standard)

    var body: some Scene {
        Window("ZoxDiffDesk", id: "main") {
            RootView(model: model)
                .frame(minWidth: WindowLayout.minimum.width, minHeight: WindowLayout.minimum.height)
        }
        .defaultSize(WindowLayout.initial)
        .commands { AppCommands(model: model) }
        Settings {
            SettingsView(model: model)
        }
    }
}
