import Foundation

struct RemoteLocation: Hashable, Codable {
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

    private static func parseDate(_ value: String) -> Date? {
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let formatter = ISO8601DateFormatter()
        return fractionalFormatter.date(from: value) ?? formatter.date(from: value)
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

    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled: true
        default: false
        }
    }

    var filter: TransferFilter? {
        switch self {
        case .queued, .running: .active
        case .completed: .completed
        case .failed: .failed
        case .cancelled: .cancelled
        }
    }
}

enum TransferFilter: String, CaseIterable, Identifiable {
    case active, completed, failed, cancelled

    var id: Self { self }

    var title: String {
        switch self {
        case .active: "Active"
        case .completed: "Completed"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }
}

struct PersistedHistoryTransfer: Codable {
    let title: String
    let direction: String
    let arguments: [String]
    let status: String
    let failureReason: String?
    let bytes: Int64?
    let completedAt: Date
    let log: String
}

enum RemoteSortKey: String, Codable {
    case name
    case size
    case modified
}

enum SidebarItem: Hashable {
    case remote(String)
    case location(RemoteLocation)
    case transfer(UUID)
}

enum ConflictPolicy: String, CaseIterable, Codable {
    case ask, overwrite, skip, rename, compare

    var displayName: String {
        switch self {
        case .ask: "Ask"
        case .overwrite: "Overwrite"
        case .skip: "Skip"
        case .rename: "Rename"
        case .compare: "Compare size & date"
        }
    }

    var help: String {
        switch self {
        case .ask: "Ask at the preflight dialog."
        case .overwrite: "Replace existing files at the destination."
        case .skip: "Leave existing files untouched."
        case .rename: "Copy with a new name when a name already exists."
        case .compare: "Transfer only when size or date differs; otherwise skip."
        }
    }

    /// rclone flag implementing the transfer semantics. `rename`/`ask` carry no flag:
    /// rename is resolved into a non-conflicting destination, ask is resolved at preflight.
    var rcloneFlag: String? {
        switch self {
        case .overwrite: "--ignore-times"
        case .skip: "--ignore-existing"
        case .compare, .rename, .ask: nil
        }
    }
}

struct PlannedTransfer: Identifiable {
    let id = UUID()
    let title: String
    let direction: TransferDirection
    /// Source path in rclone argument order (local path for uploads, remote target for downloads).
    let sourcePath: String
    /// Destination path in rclone argument order (remote target for uploads, local path for downloads).
    var destinationPath: String
    let isDirectory: Bool
    let size: Int64?
    let destinationExists: Bool

    var hasConflict: Bool { destinationExists }
}

struct TransferStats: Equatable, Sendable {
    let progress: Double?
    let bytes: Int64?
    let speed: Double?      // bytes per second
    let eta: TimeInterval?  // seconds
}

struct DestructiveOperationSummary: Equatable {
    let total: Int
    let directories: Int

    init(items: [RemoteItem]) {
        total = items.count
        directories = items.count(where: \.isDirectory)
    }

    var includesRecursiveDeletion: Bool { directories > 0 }
}

struct BatchSummary: Identifiable {
    let id = UUID()
    let direction: TransferDirection
    let total: Int
    let completed: Int
    let failed: Int
    let skipped: Int
    let failures: [(title: String, reason: String)]
}

struct PersistedTransfer: Codable {
    let title: String
    let direction: String
    let arguments: [String]
}

struct StartupDiagnostic: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let suggestion: String?
}

struct PreflightRequest: Identifiable {
    let id = UUID()
    let plan: [PlannedTransfer]
    let destinationLabel: String
    let defaultPolicy: ConflictPolicy
}
