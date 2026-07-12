import Foundation

@MainActor
@Observable
final class AppModel {
    enum RcloneState {
        case checking, ready(RcloneClient), unavailable(RcloneError)
    }
    private(set) var rclone: RcloneState = .checking

    var rcloneClient: RcloneClient? { if case .ready(let c) = rclone { c } else { nil } }
    var rcloneClientExecutable: String? { rcloneClient?.executable.path }

    init() { Task { await initialize() } }

    func initialize() async {
        rclone = .checking
        do {
            let exec = try RcloneExecutable.find()
            try await RcloneExecutable.validate(at: exec)
            rclone = .ready(RcloneClient(executable: exec))
        } catch {
            rclone = .unavailable(error as? RcloneError ?? .launchFailed(underlying: error))
        }
    }
}
