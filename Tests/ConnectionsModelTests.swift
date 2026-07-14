import Testing
import Foundation
@testable import Remo

// MARK: - Mock RcloneClient

final class MockRcloneClient: RcloneClientProtocol, @unchecked Sendable {
    let executable: URL
    var remotes: [String] = []
    var listError: (any Error)?

    init(remotes: [String] = [], listError: (any Error)? = nil) {
        self.executable = URL(fileURLWithPath: "/usr/local/bin/rclone")
        self.remotes = remotes
        self.listError = listError
    }

    func listRemotes() async throws -> [String] {
        if let error = listError { throw error }
        return remotes
    }

    func listDirectory(at path: RemotePath) async throws -> [RemoteItem] { [] }
    func createDirectory(at path: RemotePath) async throws {}
    func delete(_ item: RemoteItem, from parent: RemotePath) async throws {}
    func rename(parent: RemotePath, from oldName: String, to newName: String) async throws {}
    func startTransfer(args: [String]) -> RcloneTransfer {
        fatalError("Not implemented in mock")
    }
}

// MARK: - Tests

@MainActor @Test func connectionsLoadRemotes() async {
    let mock = MockRcloneClient(remotes: ["gdrive", "dropbox"])
    let model = ConnectionsModel()
    await model.load(client: mock)
    if case .loaded(let remotes) = model.state {
        #expect(remotes == ["gdrive", "dropbox"])
    } else {
        Issue.record("Expected .loaded state, got \(model.state)")
    }
}

@MainActor @Test func connectionsLoadEmpty() async {
    let mock = MockRcloneClient(remotes: [])
    let model = ConnectionsModel()
    await model.load(client: mock)
    #expect(model.state == .empty)
}

@MainActor @Test func connectionsLoadError() async {
    let mock = MockRcloneClient(listError: RcloneError.badJSON("mock error"))
    let model = ConnectionsModel()
    await model.load(client: mock)
    if case .error(let msg) = model.state {
        #expect(msg.contains("mock error"))
    } else {
        Issue.record("Expected .error state, got \(model.state)")
    }
}

@MainActor @Test func connectionsLoadingState() async {
    let _ = MockRcloneClient(remotes: ["gdrive"])
    let model = ConnectionsModel()
    // Before any load call, state should be .loading (the initial value)
    #expect(model.state == .loading)
}
