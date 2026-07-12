import SwiftUI

// MARK: - Environment value

private struct TransferManagerKey: EnvironmentKey {
    static let defaultValue: TransferManager? = nil
}

extension EnvironmentValues {
    var transferManager: TransferManager? {
        get { self[TransferManagerKey.self] }
        set { self[TransferManagerKey.self] = newValue }
    }
}

// MARK: - App

@main
struct RemoApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup(id: "connections") {
            ConnectionsView()
                .environment(appModel)
                .environment(\.transferManager, appModel.transferManager)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    appModel.transferManager?.cancelAll()
                }
        }
        .defaultSize(width: 420, height: 520)
        .windowResizability(.contentMinSize)

        WindowGroup(for: String.self) { $remoteName in
            if let name = remoteName {
                FilesWindowView(remoteName: name)
                    .environment(appModel)
                    .environment(\.transferManager, appModel.transferManager)
            }
        }
        .defaultSize(width: 800, height: 500)
        .windowResizability(.contentMinSize)

        Window("Activity", id: "activity") {
            ActivityView()
                .environment(\.transferManager, appModel.transferManager)
        }
        .defaultSize(width: 520, height: 400)
        .windowResizability(.contentSize)
    }
}
