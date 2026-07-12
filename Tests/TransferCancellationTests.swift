import Foundation
import Testing
@testable import Remo

@Test func explicitTransferCancellationTerminatesRclone() async throws {
    let script = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("remo-rclone-\(UUID().uuidString)")
    let source = """
    #!/bin/sh
    trap 'exit 143' TERM
    printf 'Transferred: 0 B / ?, ?, 0 B/s, ETA -\\n' >&2
    while true; do sleep 1; done
    """
    try source.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    defer { try? FileManager.default.removeItem(at: script) }

    let client = RcloneClient(executable: script)
    let transfer = await client.startTransfer(args: ["copy"])
    let consumer = Task { () -> (any Error)? in
        do {
            for try await _ in transfer.progress {}
            return nil
        } catch {
            return error
        }
    }

    try await Task.sleep(for: .milliseconds(50))
    transfer.cancel()
    let error = await consumer.value
    #expect(error is RcloneError)
}
