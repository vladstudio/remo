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
    static func runProcess(executable: URL, args: [String]) async throws -> ProcessOutput {
        let p = Process()
        p.executableURL = executable; p.arguments = args
        let out = Pipe(); let err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { throw RcloneError.launchFailed(underlying: error) }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in p.terminationHandler = { _ in c.resume() } }
        return ProcessOutput(
            status: p.terminationStatus,
            stdout: String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
            stderr: String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        )
    }
}

struct ProcessOutput: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
}
