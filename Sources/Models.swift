import Foundation

struct RemoteLocation: Hashable {
    let remote: String
    var components: [String]

    var target: String {
        remote + "/" + components.joined(separator: "/")
    }

    var displayPath: String {
        let name = remote.hasSuffix(":") ? String(remote.dropLast()) : remote
        return components.isEmpty ? "\(name):/" : "\(name):/\(components.joined(separator: "/"))"
    }

    func appending(_ name: String) -> RemoteLocation {
        RemoteLocation(remote: remote, components: components + [name])
    }
}

struct RemoteItem: Identifiable, Hashable {
    let name: String
    let size: Int64
    let modTime: Date?
    let isDirectory: Bool

    var id: String { name }

    var systemImage: String {
        isDirectory ? "folder.fill" : "doc"
    }
}

struct RcloneItem: Decodable {
    let name: String
    let size: Int64?
    let modTime: String?
    let isDirectory: Bool

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case size = "Size"
        case modTime = "ModTime"
        case isDirectory = "IsDir"
    }

    var item: RemoteItem {
        RemoteItem(
            name: name,
            size: size ?? -1,
            modTime: modTime.flatMap(Self.parseDate),
            isDirectory: isDirectory
        )
    }

    private static let dateFormatter = ISO8601DateFormatter()
    private static let fractionalDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func parseDate(_ value: String) -> Date? {
        fractionalDateFormatter.date(from: value) ?? dateFormatter.date(from: value)
    }
}

enum TransferDirection: String {
    case upload = "Uploading"
    case download = "Downloading"
}

enum TransferStatus: Equatable {
    case queued
    case running
    case completed
    case failed(String)
    case cancelled
}

enum SidebarItem: Hashable {
    case remote(String)
    case transfer(UUID)
}
