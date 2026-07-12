import Foundation

struct RemoteItem: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let isDirectory: Bool
    let size: Int64?
    let modifiedAt: Date?

    var id: String { path }
}

// MARK: - lsjson decoding

nonisolated(unsafe) private let isoFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

/// Fallback for timestamps without fractional seconds (e.g. `2024-01-01T00:00:00Z`).
nonisolated(unsafe) private let fallbackFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

extension RemoteItem: Decodable {
    enum CodingKeys: String, CodingKey {
        case path = "Path"
        case name = "Name"
        case isDir = "IsDir"
        case size = "Size"
        case modTime = "ModTime"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        name = try container.decode(String.self, forKey: .name)
        isDirectory = try container.decode(Bool.self, forKey: .isDir)

        let rawSize = try container.decode(Int64.self, forKey: .size)
        size = rawSize >= 0 ? rawSize : nil

        if let raw = try? container.decode(String.self, forKey: .modTime), !raw.isEmpty {
            modifiedAt = isoFormatter.date(from: raw) ?? fallbackFormatter.date(from: raw)
        } else {
            modifiedAt = nil
        }
    }
}

// MARK: - Sorting: folders first, then files, case-insensitive by name

extension [RemoteItem] {
    func sortedForDisplay() -> [RemoteItem] {
        sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}
