import Foundation

@MainActor
@Observable
final class AppModel {
    enum RcloneState {
        case checking, ready(RcloneClient), unavailable(RcloneError)
    }
    private(set) var rclone: RcloneState = .checking
    private(set) var transferManager: TransferManager?

    var rcloneClient: RcloneClient? { if case .ready(let c) = rclone { c } else { nil } }
    var rcloneClientExecutable: String? { rcloneClient?.executable.path }

    init() { Task { await initialize() } }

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
