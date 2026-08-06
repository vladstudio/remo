import AppKit
import SwiftUI

@MainActor
enum RemoCommand {
    case back
    case forward
    case goUp
    case open
    case refresh
    case upload
    case download
    case newFolder
    case rename
    case delete
    case cancelTransfer
    case showTransfers
}

@MainActor
final class RemoCommandState: ObservableObject {
    @Published var command: RemoCommand?
}

@main
struct RemoApp: App {
    @StateObject private var commands = RemoCommandState()
    @StateObject private var transfers: TransferManager
    private let service: RcloneService

    init() {
        let service = RcloneService()
        self.service = service
        _transfers = StateObject(wrappedValue: TransferManager(service: service))
    }

    var body: some Scene {
        WindowGroup("Remo") {
            RemoRootView(service: service, transfers: transfers)
                .environmentObject(commands)
        }
        .defaultSize(width: 980, height: 640)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
            SidebarCommands()

            CommandMenu("Navigate") {
                commandButton("Back", command: .back, key: "[", modifiers: .command)
                commandButton("Forward", command: .forward, key: "]", modifiers: .command)
                commandButton("Go Up", command: .goUp, key: .upArrow, modifiers: .command)
                commandButton("Open", command: .open, key: .downArrow, modifiers: .command)
                Divider()
                commandButton("Refresh", command: .refresh, key: "r", modifiers: .command)
            }

            CommandMenu("Remote") {
                commandButton("Upload…", command: .upload, key: "u", modifiers: [.command, .shift])
                commandButton("Download…", command: .download, key: "d", modifiers: [.command, .shift])
                Divider()
                commandButton("New Folder…", command: .newFolder, key: "n", modifiers: [.command, .shift])
                commandButton("Rename…", command: .rename, key: .return, modifiers: [])
                commandButton("Delete…", command: .delete, key: .delete, modifiers: .command)
            }

            CommandMenu("Transfers") {
                commandButton("Cancel Current Transfer", command: .cancelTransfer, key: ".", modifiers: .command)
                commandButton("Show Transfers", command: .showTransfers, key: "t", modifiers: [.command, .shift])
            }
        }

        Window("Transfers", id: "transfers") {
            TransfersView(manager: transfers)
        }
        .defaultSize(width: 760, height: 500)
        .windowResizability(.contentMinSize)

        Settings {
            TransferSettingsView()
        }

    }

    private func commandButton(
        _ title: String,
        command: RemoCommand,
        key: KeyEquivalent,
        modifiers: EventModifiers
    ) -> some View {
        Button(title) { commands.command = command }
            .keyboardShortcut(key, modifiers: modifiers)
    }
}
