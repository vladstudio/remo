import Foundation

enum RcloneError: Error, LocalizedError, Sendable {
    case notFound(searchPaths: [String])
    case launchFailed(underlying: any Error)
    case nonZeroExit(command: String, code: Int32, stderr: String)
    case badJSON(String)
    case cancelled
    case invalidPath(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let paths):
            return "rclone not found. Searched: \(paths.joined(separator: ", ")). Install with `brew install rclone`"
        case .launchFailed(let e):
            return "Failed to launch rclone: \(e.localizedDescription)"
        case .nonZeroExit(let cmd, let code, let stderr):
            let tail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).suffix(500)
            return "rclone \(cmd) failed (exit \(code)): \(tail)"
        case .badJSON(let msg):
            return "Failed to parse rclone output: \(msg)"
        case .cancelled:
            return "Operation cancelled"
        case .invalidPath(let p):
            return "Invalid path: \(p)"
        }
    }
}
