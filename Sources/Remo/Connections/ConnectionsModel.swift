import Foundation

@MainActor
@Observable
final class ConnectionsModel {
    enum State: Equatable {
        case loading
        case loaded([String])
        case empty
        case error(String)
    }

    private(set) var state: State = .loading

    func load(client: RcloneClientProtocol) async {
        state = .loading
        do {
            let remotes = try await client.listRemotes()
            state = remotes.isEmpty ? .empty : .loaded(remotes)
        } catch {
            state = .error(error.localizedDescription)
        }
    }
}
