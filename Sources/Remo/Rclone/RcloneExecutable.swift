import Foundation

/// Discovers and validates the rclone executable.
enum RcloneExecutable: Sendable {
    static let searchPaths: [String] = {
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let inherited = pathEnv.split(separator: ":").map(String.init)
        return inherited + ["/opt/homebrew/bin", "/usr/local/bin"]
    }()

    static func find() throws -> URL {
        for dir in searchPaths {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("rclone")
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        throw RcloneError.notFound(searchPaths: searchPaths)
    }

    static func validate(at url: URL) async throws {
        let out = try await runProcess(executable: url, args: ["version"])
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: "version", code: out.status, stderr: out.stderr)
        }
    }

    /// Run a process, capture stdout/stderr.
    /// Pipes are drained on background threads before waiting for process exit to avoid deadlock.
    /// Supports cooperative cancellation: terminates the child process if the task is cancelled.
    static func runProcess(executable: URL, args: [String]) async throws -> ProcessOutput {
        let p = Process()
        p.executableURL = executable; p.arguments = args
        let out = Pipe(); let err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { throw RcloneError.launchFailed(underlying: error) }

        return try await withTaskCancellationHandler {
            // Drain pipes on background threads to prevent backpressure deadlock.
            // readToEndOfFile blocks until the write end is closed (process exits).
            async let stdoutData = readToEnd(of: out)
            async let stderrData = readToEnd(of: err)

            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                p.terminationHandler = { _ in c.resume() }
            }

            if Task.isCancelled { throw CancellationError() }
            return ProcessOutput(
                status: p.terminationStatus,
                stdout: String(data: await stdoutData, encoding: .utf8) ?? "",
                stderr: String(data: await stderrData, encoding: .utf8) ?? ""
            )
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
    }

    /// Read all data from a pipe on a background thread.
    /// Must run concurrently with the process so the pipe buffer drains.
    private static func readToEnd(of pipe: Pipe) async -> Data {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: data)
            }
        }
    }
}

struct ProcessOutput: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
}
