import SwiftUI

@main
struct RemoApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            ConnectionsView()
                .environment(appModel)
        }
        .defaultSize(width: 420, height: 520)
        .windowResizability(.contentMinSize)

        WindowGroup(for: String.self) { $remoteName in
            if let name = remoteName {
                FilesWindowView(remoteName: name)
                    .environment(appModel)
            }
        }
        .defaultSize(width: 800, height: 500)
        .windowResizability(.contentMinSize)

        WindowGroup(id: "activity") {
            ActivityView()
        }
        .defaultSize(width: 520, height: 400)
        .windowResizability(.contentSize)
    }
}
