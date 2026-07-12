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

private func parseISO8601Date(_ value: String) -> Date? {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: value) { return date }

    let wholeSeconds = ISO8601DateFormatter()
    wholeSeconds.formatOptions = [.withInternetDateTime]
    return wholeSeconds.date(from: value)
}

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
            modifiedAt = parseISO8601Date(raw)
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
