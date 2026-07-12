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

    /// Copy a local file or directory to a remote path.
    func copyToRemote(local url: URL, toRemote dest: RemotePath) async throws {
        let command = url.hasDirectoryPath ? "copy" : "copyto"
        let out = try await RcloneExecutable.runProcess(
            executable: executable, args: [command, url.path, dest.rcloneArgument]
        )
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: command, code: out.status, stderr: out.stderr)
        }
    }

    /// Copy a remote file or directory to a local destination.
    func copyToLocal(source: RemotePath, toLocal dest: URL, isDirectory: Bool) async throws {
        let command = isDirectory ? "copy" : "copyto"
        let out = try await RcloneExecutable.runProcess(
            executable: executable, args: [command, source.rcloneArgument, dest.path]
        )
        guard out.status == 0 else {
            throw RcloneError.nonZeroExit(command: command, code: out.status, stderr: out.stderr)
        }
    }
}
