import Foundation
import Testing
@testable import remo

@Test
func rcloneGlobalConfigArgumentIsPrepended() {
    #expect(
        RcloneService.commandArguments(["lsjson", "drive:/"], configPath: "/tmp/rclone.conf")
            == ["--config", "/tmp/rclone.conf", "lsjson", "drive:/"]
    )
    #expect(RcloneService.commandArguments(["listremotes"], configPath: nil) == ["listremotes"])
}

@Test
func remotePathHandling() {
    let root = RemoteLocation(remote: "drive:", components: [])
    #expect(root.target == "drive:/")
    #expect(root.appending("folder").appending("file.txt").target == "drive:/folder/file.txt")
    #expect(root.appending("folder").displayPath == "drive:/folder")
}

@Test
func conflictPoliciesMapToSafeTransferSemantics() {
    #expect(ConflictPolicy.overwrite.rcloneFlag == "--ignore-times")
    #expect(ConflictPolicy.skip.rcloneFlag == "--ignore-existing")
    #expect(ConflictPolicy.rename.rcloneFlag == nil)
    #expect(ConflictPolicy.compare.rcloneFlag == nil)
}

@Test
func destructiveSummaryCountsFolders() {
    let summary = DestructiveOperationSummary(items: [
        RemoteItem(name: "folder", size: -1, modTime: nil, isDirectory: true),
        RemoteItem(name: "file", size: 10, modTime: nil, isDirectory: false),
    ])
    #expect(summary.total == 2)
    #expect(summary.directories == 1)
    #expect(summary.includesRecursiveDeletion)
}

@Test
func fakeProcessRunnerCanDriveRcloneListing() async throws {
    let runner = FakeRunner(output: Data("one:\ntwo:\n".utf8))
    let service = RcloneService(runner: runner, executableURL: URL(fileURLWithPath: "/bin/echo"))
    #expect(try await service.listRemotes() == ["one:", "two:"])
    #expect(runner.arguments == ["listremotes"])
}

@Test
@MainActor
func transferReachesCompletedWithFakeRunner() async throws {
    let service = RcloneService(runner: FakeRunner(output: Data()), executableURL: URL(fileURLWithPath: "/bin/echo"))
    let manager = TransferManager(service: service)
    let plan = [PlannedTransfer(
        title: "file.txt",
        direction: .upload,
        sourcePath: "/tmp/file.txt",
        destinationPath: "remote:/file.txt",
        isDirectory: false,
        size: 1,
        destinationExists: false
    )]

    manager.enqueuePlan(plan, policy: .compare)
    for _ in 0..<20 where manager.transfers.first?.status.isTerminal != true {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(manager.transfers.first?.status == .completed)
}

private final class FakeRunner: RcloneProcessRunner, @unchecked Sendable {
    let output: Data
    private(set) var arguments: [String] = []

    init(output: Data) {
        self.output = output
    }

    func run(
        _ arguments: [String],
        onProcess: @escaping @Sendable (RcloneProcessHandle) -> Void,
        onStderrLine: @escaping @Sendable (String) -> Void
    ) async throws -> Data {
        self.arguments = arguments
        return output
    }
}
