import Foundation

/// Persists the pending transfer queue to `~/.config/remo/queue.json`.
enum TransferPersistence {
    private static var directoryURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".config/remo", isDirectory: true)
    }

    private static var queueURL: URL { directoryURL.appendingPathComponent("queue.json") }
    private static var historyURL: URL { directoryURL.appendingPathComponent("history.json") }

    static func save(_ transfers: [PersistedTransfer]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        do {
            let data = try JSONEncoder().encode(transfers)
            try data.write(to: queueURL, options: .atomic)
        } catch {
            // Persistence is best-effort; transfer safety does not depend on it.
        }
    }

    static func load() -> [PersistedTransfer] {
        guard let data = try? Data(contentsOf: queueURL) else { return [] }
        return (try? JSONDecoder().decode([PersistedTransfer].self, from: data)) ?? []
    }

    static func clear() {
        try? FileManager.default.removeItem(at: queueURL)
    }

    static func saveHistory(_ transfers: [PersistedHistoryTransfer]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        do {
            let data = try JSONEncoder().encode(transfers)
            try data.write(to: historyURL, options: .atomic)
        } catch {
            // History is best-effort and must never block transfers.
        }
    }

    static func loadHistory() -> [PersistedHistoryTransfer] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        return (try? JSONDecoder().decode([PersistedHistoryTransfer].self, from: data)) ?? []
    }
}