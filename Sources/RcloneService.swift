import Foundation

struct RcloneError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class RcloneService: Sendable {
    private let executableURL: URL?

    init() {
        executableURL = Self.findRclone()
    }

    var isInstalled: Bool { executableURL != nil }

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
        onProcess: @escaping (Process) -> Void,
        onStats: @escaping (TransferStats) -> Void,
        onLog: @escaping (String) -> Void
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
        onProcess: ((Process) -> Void)? = nil,
        onStderrLine: ((String) -> Void)? = nil
    ) async throws -> Data {
        guard let executableURL else {
            throw RcloneError(message: "rclone was not found in /opt/homebrew/bin or /usr/local/bin.")
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let stdout = Pipe()
                let stderr = Pipe()
                process.executableURL = executableURL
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
                onProcess?(process)

                let readers = DispatchGroup()
                var output = Data()
                var errorOutput = Data()

                readers.enter()
                DispatchQueue.global(qos: .utility).async {
                    output = stdout.fileHandleForReading.readDataToEndOfFile()
                    readers.leave()
                }

                readers.enter()
                DispatchQueue.global(qos: .utility).async {
                    var pending = Data()
                    while true {
                        let chunk = stderr.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        errorOutput.append(chunk)
                        guard onStderrLine != nil else { continue }
                        pending.append(chunk)
                        while let newline = pending.firstRange(of: Data([0x0A])) {
                            let line = pending[..<newline.lowerBound]
                            pending.removeSubrange(...newline.lowerBound)
                            onStderrLine?(String(decoding: line, as: UTF8.self))
                        }
                    }
                    if !pending.isEmpty {
                        onStderrLine?(String(decoding: pending, as: UTF8.self))
                    }
                    readers.leave()
                }

                process.waitUntilExit()
                readers.wait()

                guard process.terminationStatus == 0 else {
                    let raw = String(decoding: errorOutput.suffix(64_000), as: UTF8.self)
                    let lines = raw.split(whereSeparator: \Character.isNewline)
                    let message = lines.last.map(String.init) ?? "rclone exited with status \(process.terminationStatus)"
                    continuation.resume(throwing: RcloneError(message: Self.readableError(message)))
                    return
                }
                continuation.resume(returning: output)
            }
        }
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

    private static func readableError(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["msg"] as? String
        else { return raw }
        return message
    }
}
