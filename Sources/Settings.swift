import Foundation

enum RcloneSettings {
    static let executableKey = "remo.rcloneExecutablePath"
    static let configKey = "remo.rcloneConfigPath"

    static var executablePath: String {
        UserDefaults.standard.string(forKey: executableKey) ?? ""
    }

    static var configPath: String {
        UserDefaults.standard.string(forKey: configKey) ?? ""
    }

    static var executableURL: URL? {
        let path = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    static var configURL: URL? {
        let path = configPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    static func setExecutable(_ url: URL?) {
        UserDefaults.standard.set(url?.path ?? "", forKey: executableKey)
    }

    static func setConfig(_ url: URL?) {
        UserDefaults.standard.set(url?.path ?? "", forKey: configKey)
    }

    static func resetExecutable() {
        UserDefaults.standard.removeObject(forKey: executableKey)
    }

    static func resetConfig() {
        UserDefaults.standard.removeObject(forKey: configKey)
    }
}

enum TransferSettings {
    static let defaultRetentionDays = 7
    static let retentionKey = "remo.historyRetentionDays"
    static let notificationsKey = "remo.completionNotifications"
    static let concurrencyKey = "remo.transferConcurrency"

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

    static var concurrency: Int {
        let value = UserDefaults.standard.integer(forKey: concurrencyKey)
        return min(max(value == 0 ? 1 : value, 1), 8)
    }
}
