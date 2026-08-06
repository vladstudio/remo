import Foundation

struct RcloneError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    var value: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func set(_ data: Data) {
        lock.lock()
        storage = data
        lock.unlock()
    }

    func append(_ data: Data) {
        lock.lock()
        storage.append(data)
        lock.unlock()
    }
}

protocol RcloneProcessHandle: AnyObject, Sendable {
    func terminate()
}

protocol RcloneProcessRunner: AnyObject {
    func run(
        _ arguments: [String],
        onProcess: @escaping @Sendable (RcloneProcessHandle) -> Void,
        onStderrLine: @escaping @Sendable (String) -> Void
    ) async throws -> Data
}

final class SystemRcloneProcessRunner: RcloneProcessRunner, @unchecked Sendable {
    let executableURL: URL

    init(executableURL: URL) {
        self.executableURL = executableURL
    }

    func run(
        _ arguments: [String],
        onProcess: @escaping @Sendable (RcloneProcessHandle) -> Void,
        onStderrLine: @escaping @Sendable (String) -> Void
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let stdout = Pipe()
                let stderr = Pipe()
                process.executableURL = self.executableURL
                process.arguments = arguments
                process.standardOutput = stdout
                process.standardError = stderr
                process.standardInput = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                let handle = SystemRcloneProcessHandle(process: process)
                onProcess(handle)

                let readers = DispatchGroup()
                let output = LockedData()
                let errorOutput = LockedData()

                readers.enter()
                DispatchQueue.global(qos: .utility).async {
                    output.set(stdout.fileHandleForReading.readDataToEndOfFile())
                    readers.leave()
                }

                readers.enter()
                DispatchQueue.global(qos: .utility).async {
                    var pending = Data()
                    while true {
                        let chunk = stderr.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        errorOutput.append(chunk)
                        pending.append(chunk)
                        while let newline = pending.firstRange(of: Data([0x0A])) {
                            let line = pending[..<newline.lowerBound]
                            pending.removeSubrange(...newline.lowerBound)
                            onStderrLine(String(decoding: line, as: UTF8.self))
                        }
                    }
                    if !pending.isEmpty {
                        onStderrLine(String(decoding: pending, as: UTF8.self))
                    }
                    readers.leave()
                }

                process.waitUntilExit()
                readers.wait()

                guard process.terminationStatus == 0 else {
                    let raw = String(decoding: errorOutput.value.suffix(64_000), as: UTF8.self)
                    let message = raw.isEmpty
                        ? "rclone exited with status \(process.terminationStatus)"
                        : raw
                    continuation.resume(throwing: RcloneError(message: message))
                    return
                }
                continuation.resume(returning: output.value)
            }
        }
    }
}

private final class SystemRcloneProcessHandle: RcloneProcessHandle, @unchecked Sendable {
    let process: Process

    init(process: Process) {
        self.process = process
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}

final class RcloneService: @unchecked Sendable {
    private let runnerFactory: (URL) -> RcloneProcessRunner
    private let injectedRunner: RcloneProcessRunner?
    private let injectedExecutableURL: URL?

    init(runner: RcloneProcessRunner? = nil, executableURL: URL? = nil) {
        injectedRunner = runner
        injectedExecutableURL = executableURL
        runnerFactory = { SystemRcloneProcessRunner(executableURL: $0) }
    }

    var executableURL: URL? {
        injectedExecutableURL ?? RcloneSettings.executableURL ?? Self.findRclone()
    }

    var configURL: URL? { RcloneSettings.configURL }

    var isInstalled: Bool { executableURL != nil }

    var executableDiagnostic: String? {
        guard let configured = RcloneSettings.executableURL else { return nil }
        return FileManager.default.isExecutableFile(atPath: configured.path)
            ? nil
            : "The selected rclone executable is not executable: \(RcloneSettings.executablePath)"
    }

    var configurationDiagnostic: String? {
        guard let configURL else { return nil }
        guard FileManager.default.isReadableFile(atPath: configURL.path) else {
            return "The selected rclone configuration is unavailable: \(configURL.path)"
        }
        return nil
    }

    /// Includes the selected paths and the config file's modification state.
    /// BrowserModel uses this to notice edits made by `rclone config`.
    var configurationSignature: String {
        let observedURL = configURL ?? Self.defaultConfigURL()
        let path = observedURL?.path ?? "<default>"
        let executable = executableURL?.path ?? "<missing executable>"
        guard let observedURL,
              let values = try? observedURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            return "\(executable)|\(path):missing"
        }
        return "\(executable)|\(path):\(values.contentModificationDate?.timeIntervalSince1970 ?? 0):\(values.fileSize ?? 0)"
    }

    func listRemotes() async throws -> [String] {
        let data = try await run(["listremotes"])
        return String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \Character.isNewline)
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    func listItems(at location: RemoteLocation) async throws -> [RemoteItem] {
        let data = try await run(["lsjson", location.target, "--no-mimetype"])
        return try JSONDecoder().decode([RcloneItem].self, from: data)
            .map(\.item)
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    func createFolder(at location: RemoteLocation) async throws {
        _ = try await run(["mkdir", location.target])
    }

    func rename(_ item: RemoteItem, at location: RemoteLocation, to newName: String) async throws {
        _ = try await run([
            "moveto",
            location.appending(item.name).target,
            location.appending(newName).target,
        ])
    }

    func delete(_ item: RemoteItem, at location: RemoteLocation) async throws {
        let command = item.isDirectory ? "purge" : "deletefile"
        _ = try await run([command, location.appending(item.name).target])
    }

    func transfer(
        arguments: [String],
        onProcess: @escaping @Sendable (RcloneProcessHandle) -> Void,
        onStats: @escaping @Sendable (TransferStats) -> Void,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws {
        _ = try await run(
            arguments + [
                "--use-json-log",
                "--stats=500ms",
                "--stats-one-line",
                "--stats-log-level=NOTICE",
            ],
            onProcess: onProcess,
            onStderrLine: { line in
                if let data = line.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let msg = json["msg"] as? String {
                        onLog(msg.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    if let stats = json["stats"] as? [String: Any] {
                        onStats(Self.parseStats(stats))
                    }
                } else {
                    onLog(line)
                }
            }
        )
    }

    static func commandArguments(_ arguments: [String], configPath: String?) -> [String] {
        guard let configPath, !configPath.isEmpty else { return arguments }
        return ["--config", configPath] + arguments
    }

    private static func parseStats(_ stats: [String: Any]) -> TransferStats {
        let bytes = (stats["bytes"] as? NSNumber)?.int64Value
        let total = (stats["totalBytes"] as? NSNumber)?.int64Value ?? 0
        let progress: Double? = {
            guard total > 0, let bytes else { return nil }
            return min(1, Double(bytes) / Double(total))
        }()
        let speed = (stats["speed"] as? NSNumber)?.doubleValue
        let eta: TimeInterval? = {
            guard let n = stats["eta"] as? NSNumber, n.doubleValue > 0 else { return nil }
            return n.doubleValue
        }()
        return TransferStats(progress: progress, bytes: bytes, speed: speed, eta: eta)
    }

    private func run(
        _ arguments: [String],
        onProcess: (@Sendable (RcloneProcessHandle) -> Void)? = nil,
        onStderrLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> Data {
        if let diagnostic = executableDiagnostic {
            throw RcloneError(message: diagnostic)
        }
        guard let executableURL else {
            throw RcloneError(message: "rclone was not found in your configured path or PATH.")
        }
        if let diagnostic = configurationDiagnostic {
            throw RcloneError(message: diagnostic)
        }
        let runner = injectedRunner ?? runnerFactory(executableURL)
        do {
            return try await runner.run(
                Self.commandArguments(arguments, configPath: configURL?.path),
                onProcess: { handle in onProcess?(handle) },
                onStderrLine: { line in onStderrLine?(line) }
            )
        } catch let error as RcloneError {
            throw RcloneError(message: Self.readableError(error.message))
        }
    }

    private static func defaultConfigURL() -> URL? {
        if let path = ProcessInfo.processInfo.environment["RCLONE_CONFIG"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".config/rclone/rclone.conf"),
            home.appendingPathComponent("Library/Application Support/rclone/rclone.conf")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func findRclone() -> URL? {
        let environmentPaths = ProcessInfo.processInfo.environment["PATH"]?
            .split(separator: ":").map(String.init) ?? []
        for directory in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] + environmentPaths {
            let path = "\(directory)/rclone"
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Extract a human-readable message from rclone stderr. With `--use-json-log`,
    /// stderr is one JSON object per line; prefer the last `error`-level line, fall
    /// back to the last JSON `msg`, then to the last raw line.
    private static func readableError(_ raw: String) -> String {
        let lines = raw.split(whereSeparator: \Character.isNewline)
        var lastMsg: String?
        for line in lines {
            guard let data = String(line).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            if let level = json["level"] as? String, level.lowercased() == "error",
               let msg = json["msg"] as? String {
                return msg
            }
            if lastMsg == nil, let msg = json["msg"] as? String {
                lastMsg = msg
            }
        }
        return lastMsg ?? lines.last.map(String.init) ?? raw
    }
}
