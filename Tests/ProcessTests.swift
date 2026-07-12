import Foundation
import Testing
@testable import Remo

@Test func largeProcessOutputDoesNotDeadlock() async throws {
    let output = try await RcloneExecutable.runProcess(
        executable: URL(fileURLWithPath: "/bin/sh"),
        args: ["-c", "dd if=/dev/zero bs=1024 count=128 2>/dev/null"]
    )
    #expect(output.status == 0)
    #expect(output.stdout.count == 128 * 1024)
}

@Test func cancellingProcessThrowsCancellation() async throws {
    let task = Task {
        try await RcloneExecutable.runProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            args: ["-c", "sleep 5"]
        )
    }

    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) {
        try await task.value
    }
}
