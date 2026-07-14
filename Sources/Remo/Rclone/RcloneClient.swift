import Foundation

/// A live rclone transfer. `cancel` is safe to call from any executor.
struct RcloneTransfer: Sendable {
    let progress: AsyncThrowingStream<TransferProgress, any Error>
    let output: AsyncStream<String>
    let cancel: @Sendable () -> Void
}

private final class TransferOutput: @unchecked Sendable {
    let stream: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation

    init() {
        var captured: AsyncStream<String>.Continuation?
        stream = AsyncStream { captured = $0 }
        continuation = captured!
    }

    func yield(_ chunk: String) { continuation.yield(chunk) }
    func finish() { continuation.finish() }
}

/// Synchronizes access to the child process across AppKit/Foundation callbacks.
private final class TransferProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func install(_ process: Process) {
        lock.lock()
        self.process = process
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel, process.isRunning { process.terminate() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let process = process
        lock.unlock()
        if let process, process.isRunning { process.terminate() }
    }
}

/// Serializes stderr parsing shared by readability and termination handlers.
private final class StderrBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var residual = ""
    private var errors = ""

    func append(_ chunk: String) -> [String] {
        lock.lock()
        residual += chunk
        let lines = residual.components(separatedBy: "\n")
        residual = lines.last ?? ""
        lock.unlock()
        return Array(lines.dropLast())
    }

    func appendError(_ line: String) {
        lock.lock()
        errors += line + "\n"
        lock.unlock()
    }

    func errorOutput(with tail: Data) -> String {
        lock.lock()
        let output = errors + residual + (String(data: tail, encoding: .utf8) ?? "")
        lock.unlock()
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

actor RcloneClient: RcloneClientProtocol {
    let executable: URL
    init(executable: URL) { self.executable = executable }

    func listRemotes() async throws -> [String] {
        let out = try await RcloneExecutable.runProcess(executable: executable, args: ["listremotes"])
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: "listremotes", code: out.status, stderr: out.stderr)
        }
        return out.stdout.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces).hasSuffix(":") ? String($0.dropLast()) : String($0) }
            .filter { !$0.isEmpty }
    }

    func listDirectory(at path: RemotePath) async throws -> [RemoteItem] {
        let out = try await RcloneExecutable.runProcess(
            executable: executable,
            args: ["lsjson", path.rcloneArgument, "--recursive=false"]
        )
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: "lsjson", code: out.status, stderr: out.stderr)
        }
        guard let data = out.stdout.data(using: .utf8) else {
            throw RcloneError.badJSON("Empty or invalid stdout")
        }
        do {
            return try JSONDecoder().decode([RemoteItem].self, from: data).sortedForDisplay()
        } catch {
            throw RcloneError.badJSON(error.localizedDescription)
        }
    }

    func createDirectory(at path: RemotePath) async throws {
        let out = try await RcloneExecutable.runProcess(executable: executable, args: ["mkdir", path.rcloneArgument])
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: "mkdir", code: out.status, stderr: out.stderr)
        }
    }

    func delete(_ item: RemoteItem, from parent: RemotePath) async throws {
        let command = item.isDirectory ? "purge" : "deletefile"
        let target = parent.appending(item.name)
        let out = try await RcloneExecutable.runProcess(executable: executable, args: [command, target.rcloneArgument])
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: command, code: out.status, stderr: out.stderr)
        }
    }

    func rename(parent: RemotePath, from oldName: String, to newName: String) async throws {
        let source = parent.appending(oldName)
        let dest = parent.appending(newName)
        let out = try await RcloneExecutable.runProcess(
            executable: executable,
            args: ["moveto", source.rcloneArgument, dest.rcloneArgument]
        )
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: "moveto", code: out.status, stderr: out.stderr)
        }
    }

    /// Starts a transfer with progress and stderr output reporting.
    /// Nonisolated because it creates a new Process and doesn't access actor state.
    nonisolated func startTransfer(args: [String]) -> RcloneTransfer {
        let processRef = TransferProcess()
        let output = TransferOutput()
        let progress = AsyncThrowingStream<TransferProgress, any Error> { continuation in
            continuation.onTermination = { @Sendable _ in processRef.cancel() }
            Task {
                let process = Process()
                process.executableURL = executable
                process.arguments = args + ["--stats=1s", "--stats-one-line", "--stats-log-level=NOTICE"]
                process.standardOutput = FileHandle.nullDevice
                let stderr = Pipe()
                process.standardError = stderr

                do {
                    try process.run()
                } catch {
                    output.finish()
                    continuation.finish(throwing: RcloneError.launchFailed(underlying: error))
                    return
                }
                processRef.install(process)

                let handle = stderr.fileHandleForReading
                let buffer = StderrBuffer()
                handle.readabilityHandler = { fileHandle in
                    let data = fileHandle.availableData
                    guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                    output.yield(chunk)
                    for line in buffer.append(chunk) where !line.isEmpty {
                        if let update = ProgressParser.parse(line) {
                            continuation.yield(update)
                        } else {
                            buffer.appendError(line)
                        }
                    }
                }

                process.terminationHandler = { terminated in
                    handle.readabilityHandler = nil
                    if let tail = String(data: handle.availableData, encoding: .utf8), !tail.isEmpty {
                        output.yield(tail)
                    }
                    output.finish()
                    if terminated.terminationStatus == 0 {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: RcloneError.nonZeroExit(
                            command: args.first ?? "transfer",
                            code: terminated.terminationStatus,
                            stderr: buffer.errorOutput(with: handle.availableData)
                        ))
                    }
                }
            }
        }
        return RcloneTransfer(progress: progress, output: output.stream, cancel: processRef.cancel)
    }
}
