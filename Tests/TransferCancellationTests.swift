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
    let outputConsumer = Task { () -> String in
        var output = ""
        for await chunk in transfer.output { output += chunk }
        return output
    }

    try await Task.sleep(for: .milliseconds(50))
    transfer.cancel()
    let error = await consumer.value
    _ = await outputConsumer.value
    #expect(error is RcloneError)
}

@Test func transferOutputIsStreamed() async throws {
    let script = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("remo-rclone-output-\(UUID().uuidString)")
    try "#!/bin/sh\nprintf 'NOTICE: streamed output\\n' >&2\nprintf '%s\\n' \"$@\" >&2\n".write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    defer { try? FileManager.default.removeItem(at: script) }

    let transfer = await RcloneClient(executable: script).startTransfer(args: ["copy"])
    let progressConsumer = Task { try? await transfer.progress.reduce(()) { _, _ in () } }
    var output = ""
    for await chunk in transfer.output { output += chunk }
    _ = await progressConsumer.value

    #expect(output.contains("NOTICE: streamed output"))
    #expect(output.contains("--stats-log-level=NOTICE"))
}
