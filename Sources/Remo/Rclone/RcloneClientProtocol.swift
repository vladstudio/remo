import Foundation

/// Testable protocol for rclone operations.
/// Concrete implementation: RcloneClient (actor).
protocol RcloneClientProtocol: AnyObject, Sendable {
    var executable: URL { get }
    func listRemotes() async throws -> [String]
    func listDirectory(at path: RemotePath) async throws -> [RemoteItem]
    func createDirectory(at path: RemotePath) async throws
    func delete(_ item: RemoteItem, from parent: RemotePath) async throws
    func rename(parent: RemotePath, from oldName: String, to newName: String) async throws
    func startTransfer(args: [String]) -> RcloneTransfer
}
