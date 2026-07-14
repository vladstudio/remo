import SwiftUI

struct RemoCommands: Commands {
    @FocusedValue(\.focusedRemoteName) private var remoteName

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Folder") {
                NotificationCenter.default.post(name: .newFolderRequested, object: nil)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(remoteName == nil)
        }

        CommandGroup(after: .saveItem) {
            Button("Upload Files…") {
                NotificationCenter.default.post(name: .uploadRequested, object: nil)
            }
            .keyboardShortcut("u", modifiers: .command)
            .disabled(remoteName == nil)
        }

        CommandMenu("Navigation") {
            Button("Back") {
                NotificationCenter.default.post(name: .navigateBack, object: nil)
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(remoteName == nil)

            Button("Forward") {
                NotificationCenter.default.post(name: .navigateForward, object: nil)
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(remoteName == nil)

            Button("Up") {
                NotificationCenter.default.post(name: .navigateUp, object: nil)
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(remoteName == nil)

            Divider()

            Button("Reload") {
                NotificationCenter.default.post(name: .reloadRequested, object: nil)
            }
            .keyboardShortcut("r", modifiers: .command)
        }

        CommandMenu("Transfers") {
            Button("Show Activity") {
                NotificationCenter.default.post(name: .showActivityRequested, object: nil)
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])

            Button("Cancel Transfer") {
                NotificationCenter.default.post(name: .cancelTransferRequested, object: nil)
            }
            .keyboardShortcut(".", modifiers: .command)
        }
    }
}

// MARK: - Focused values

struct FocusedRemoteNameKey: FocusedValueKey {
    typealias Value = String
}

extension FocusedValues {
    var focusedRemoteName: String? {
        get { self[FocusedRemoteNameKey.self] }
        set { self[FocusedRemoteNameKey.self] = newValue }
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let newFolderRequested = Notification.Name("remo.newFolderRequested")
    static let uploadRequested = Notification.Name("remo.uploadRequested")
    static let navigateBack = Notification.Name("remo.navigateBack")
    static let navigateForward = Notification.Name("remo.navigateForward")
    static let navigateUp = Notification.Name("remo.navigateUp")
    static let reloadRequested = Notification.Name("remo.reloadRequested")
    static let showActivityRequested = Notification.Name("remo.showActivityRequested")
    static let cancelTransferRequested = Notification.Name("remo.cancelTransferRequested")
}
