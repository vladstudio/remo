import Foundation

struct RemotePath: Hashable, Codable, Sendable {
    let remoteName: String
    let components: [String]

    init(remoteName: String, components: [String] = []) {
        self.remoteName = remoteName
        self.components = components
    }

    /// rclone argument form: `remote:` or `remote:a/b`
    var rcloneArgument: String {
        if components.isEmpty { return "\(remoteName):" }
        return "\(remoteName):\(components.joined(separator: "/"))"
    }

    /// Parent path, or nil if already at root.
    var parent: RemotePath? {
        guard !components.isEmpty else { return nil }
        return RemotePath(remoteName: remoteName, components: Array(components.dropLast()))
    }

    /// Returns a new path with `name` appended.
    func appending(_ name: String) -> RemotePath {
        RemotePath(remoteName: remoteName, components: components + [name])
    }

    /// Validate a new folder/file name.
    static func validateName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
    }
}
