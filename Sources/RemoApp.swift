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
}

@MainActor
final class RemoCommandState: ObservableObject {
    @Published private(set) var serial = 0
    private(set) var pending: RemoCommand?

    func send(_ command: RemoCommand) {
        pending = command
        serial &+= 1
    }

    func consume() -> RemoCommand? {
        defer { pending = nil }
        return pending
    }
}

@main
struct RemoApp: App {
    @StateObject private var commands = RemoCommandState()

    var body: some Scene {
        WindowGroup("Remo") {
            RemoRootView()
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
            }
        }
    }

    private func commandButton(
        _ title: String,
        command: RemoCommand,
        key: KeyEquivalent,
        modifiers: EventModifiers
    ) -> some View {
        Button(title) { commands.send(command) }
            .keyboardShortcut(key, modifiers: modifiers)
    }
}
