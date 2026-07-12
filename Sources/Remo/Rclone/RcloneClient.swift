import Foundation

actor RcloneClient {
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
}
