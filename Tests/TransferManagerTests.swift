import Testing
import Foundation
@testable import Remo

// MARK: - Mock

final class MockTransferClient: RcloneClientProtocol, @unchecked Sendable {
    let executable: URL
    var onStartTransfer: (@Sendable ([String]) -> RcloneTransfer)?

    init() {
        self.executable = URL(fileURLWithPath: "/usr/local/bin/rclone")
    }

    func listRemotes() async throws -> [String] { [] }
    func listDirectory(at path: RemotePath) async throws -> [RemoteItem] { [] }
    func createDirectory(at path: RemotePath) async throws {}
    func delete(_ item: RemoteItem, from parent: RemotePath) async throws {}
    func rename(parent: RemotePath, from oldName: String, to newName: String) async throws {}

    func startTransfer(args: [String]) -> RcloneTransfer {
        if let handler = onStartTransfer {
            return handler(args)
        }
        let (progressStream, progressContinuation) = AsyncThrowingStream<TransferProgress, any Error>.makeStream()
        let (outputStream, outputContinuation) = AsyncStream<String>.makeStream()
        return RcloneTransfer(
            progress: progressStream,
            output: outputStream,
            cancel: { progressContinuation.finish(throwing: CancellationError()); outputContinuation.finish() }
        )
    }
}

// MARK: - Tests

@MainActor
@Test func transferManagerEnqueue() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)
    manager.enqueueUpload(localURL: URL(fileURLWithPath: "/tmp/test.txt"), to: RemotePath(remoteName: "gdrive"))
    #expect(manager.transfers.count == 1)
    #expect(manager.activeCount == 1)
}

@MainActor
@Test func transferManagerClearCompleted() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)
    manager.enqueueUpload(localURL: URL(fileURLWithPath: "/tmp/test.txt"), to: RemotePath(remoteName: "gdrive"))
    #expect(manager.transfers.count == 1)
    manager.clearCompleted()
    #expect(manager.transfers.count == 1) // still queued/running
}

@MainActor
@Test func transferManagerRemove() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)
    let id = manager.enqueueUpload(
        localURL: URL(fileURLWithPath: "/tmp/test.txt"),
        to: RemotePath(remoteName: "gdrive")
    )
    #expect(manager.transfers.count == 1)
    manager.remove(id: id)
    #expect(manager.transfers.count == 0)
}

@MainActor
@Test func transferManagerCancel() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)
    let id = manager.enqueueUpload(
        localURL: URL(fileURLWithPath: "/tmp/test.txt"),
        to: RemotePath(remoteName: "gdrive")
    )
    #expect(manager.transfers.count == 1)
    manager.cancel(id: id)
    #expect(manager.transfers.count == 1) // Cancel doesn't remove
    if let transfer = manager.transfers.first {
        #expect(transfer.state == .cancelled)
    }
}

@MainActor
@Test func transferManagerCancelAll() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)
    manager.enqueueUpload(localURL: URL(fileURLWithPath: "/tmp/a.txt"), to: RemotePath(remoteName: "gdrive"))
    manager.enqueueUpload(localURL: URL(fileURLWithPath: "/tmp/b.txt"), to: RemotePath(remoteName: "gdrive"))

    manager.cancelAll()
    #expect(manager.transfers.count == 2)
}

@MainActor
@Test func transferManagerEnqueueDownload() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)
    let item = RemoteItem(path: "file.txt", name: "file.txt", isDirectory: false, size: 100, modifiedAt: nil)
    manager.enqueueDownload(
        item: item,
        from: RemotePath(remoteName: "gdrive"),
        to: FileManager.default.temporaryDirectory
    )
    #expect(manager.transfers.count == 1)
    if let transfer = manager.transfers.first {
        #expect(transfer.direction == .download)
    }
}

@MainActor
@Test func transferManagerHasTransfers() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)
    #expect(manager.hasTransfers == false)
    manager.enqueueUpload(localURL: URL(fileURLWithPath: "/tmp/a.txt"), to: RemotePath(remoteName: "gdrive"))
    #expect(manager.hasTransfers == true)
}

// MARK: - Promise transfer tests

@MainActor
@Test func promiseTransferLifecycle() async {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)

    let id = manager.registerPromiseDownload(
        source: "gdrive:file.txt",
        destination: "/tmp/file.txt"
    )
    #expect(manager.transfers.count == 1)
    #expect(manager.transfers.first?.state == .queued)

    let started = await manager.beginPromiseTransfer(id: id)
    #expect(started == true)

    manager.completePromiseTransfer(id: id, error: nil)
    if let transfer = manager.transfers.first {
        #expect(transfer.state == .completed)
    }
}

@MainActor
@Test func promiseTransferCancellation() async {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)

    let id = manager.registerPromiseDownload(
        source: "gdrive:file.txt",
        destination: "/tmp/file.txt"
    )

    manager.cancel(id: id)
    let started = await manager.beginPromiseTransfer(id: id)
    #expect(started == false)
}

@MainActor
@Test func promiseTransferProgressAndOutput() {
    let mock = MockTransferClient()
    let manager = TransferManager(client: mock)

    let id = manager.registerPromiseDownload(
        source: "gdrive:file.txt",
        destination: "/tmp/file.txt"
    )

    manager.updatePromiseProgress(id: id, bytesTransferred: 500, totalBytes: 1000, speed: "1 MiB/s", eta: "5s")
    manager.updatePromiseOutput(id: id, chunk: "NOTICE: progress chunk")

    if let transfer = manager.transfers.first {
        #expect(transfer.bytesTransferred == 500)
        #expect(transfer.totalBytes == 1000)
        #expect(transfer.speed == "1 MiB/s")
        #expect(transfer.eta == "5s")
        #expect(transfer.output.contains("progress chunk"))
    }
}
