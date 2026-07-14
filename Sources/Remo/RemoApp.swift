import SwiftUI
import MacAppKit

@main
struct RemoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup(id: "connections") {
            ConnectionsView()
                .environment(appModel)
                .environment(\.transferManager, appModel.transferManager)
        }
        .defaultSize(width: 420, height: 260)
        .windowResizability(.contentMinSize)
        .commands { RemoCommands() }

        WindowGroup(for: String.self) { $remoteName in
            if let name = remoteName {
                FilesWindowView(remoteName: name)
                    .environment(appModel)
                    .environment(\.transferManager, appModel.transferManager)
                    .focusedSceneValue(\.focusedRemoteName, name)
            }
        }
        .defaultSize(width: 800, height: 500)
        .windowResizability(.contentMinSize)
        .commands { RemoCommands() }

        Window("Activity", id: "activity") {
            ActivityView()
                .environment(\.transferManager, appModel.transferManager)
        }
        .defaultSize(width: 520, height: 400)
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
        }
    }
}
