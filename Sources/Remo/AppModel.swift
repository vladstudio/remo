import Foundation

@MainActor
@Observable
final class AppModel {
    enum RcloneState {
        case checking, ready(RcloneClient), unavailable(RcloneError)
    }
    private(set) var rclone: RcloneState = .checking
    private(set) var transferManager: TransferManager?
    private var fileWindowIDs = Set<UUID>()

    var rcloneClient: RcloneClient? { if case .ready(let c) = rclone { c } else { nil } }
    var rcloneClientProtocol: RcloneClientProtocol? { rcloneClient }
    var rcloneClientExecutable: String? { rcloneClient?.executable.path }

    init() { Task { await initialize() } }

    func registerFileWindow(_ id: UUID) {
        fileWindowIDs.insert(id)
    }

    /// Returns true when this was the final file window.
    func unregisterFileWindow(_ id: UUID) -> Bool {
        guard fileWindowIDs.remove(id) != nil else { return false }
        return fileWindowIDs.isEmpty
    }

    func initialize() async {
        rclone = .checking
        do {
            let exec = try RcloneExecutable.find()
            try await RcloneExecutable.validate(at: exec)
            let client = RcloneClient(executable: exec)
            rclone = .ready(client)
            transferManager = TransferManager(client: client)
        } catch {
            rclone = .unavailable(error as? RcloneError ?? .launchFailed(underlying: error))
        }
    }
}
