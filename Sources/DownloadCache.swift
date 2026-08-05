import Foundation

/// Temporary local storage used by Open, Reveal, and Quick Look.
enum DownloadCache {
    static let defaultLimit: Int64 = 5 * 1024 * 1024 * 1024
    private static let limitKey = "remo.cacheLimitBytes"

    static var directoryURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("studio.vlad.remo/Downloads", isDirectory: true)
    }

    static var limitBytes: Int64 {
        let value = UserDefaults.standard.object(forKey: limitKey) as? NSNumber
        return value.map { max(100 * 1024 * 1024, $0.int64Value) } ?? defaultLimit
    }

    static var usageBytes: Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: directoryURL, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
            return 0
        }
        return enumerator.compactMap { url -> Int64? in
            guard let url = url as? URL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize else { return nil }
            return Int64(size)
        }.reduce(0, +)
    }

    static func destination(for name: String) -> URL {
        let folder = directoryURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        cleanup()
        return folder.appendingPathComponent(name)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: directoryURL)
    }

    static func cleanup() {
        let fm = FileManager.default
        guard usageBytes > limitBytes,
              let enumerator = fm.enumerator(at: directoryURL, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]) else { return }
        let files = enumerator.compactMap { url -> (URL, Int64, Date)? in
            guard let url = url as? URL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize,
                  let date = values.contentModificationDate else { return nil }
            return (url, Int64(size), date)
        }.sorted { $0.2 < $1.2 }

        var usage = usageBytes
        for (url, size, _) in files where usage > limitBytes {
            try? fm.removeItem(at: url)
            usage -= size
        }
    }
}

struct TransferSettings {
    static let defaultRetentionDays = 7
    static let retentionKey = "remo.historyRetentionDays"
    static let notificationsKey = "remo.completionNotifications"

    static var retentionDays: Int {
        let value = UserDefaults.standard.integer(forKey: retentionKey)
        return value == 0 ? defaultRetentionDays : value
    }

    static var retentionInterval: TimeInterval? {
        let days = retentionDays
        return days < 0 ? nil : TimeInterval(days * 24 * 60 * 60)
    }

    static var notificationsEnabled: Bool {
        UserDefaults.standard.bool(forKey: notificationsKey)
    }
}
