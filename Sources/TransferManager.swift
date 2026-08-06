import Foundation
import UserNotifications

@MainActor
final class TransferRecord: ObservableObject, Identifiable, @unchecked Sendable {
    let id = UUID()
    let title: String
    let direction: TransferDirection
    let arguments: [String]
    var batchID: UUID?
    @Published var status: TransferStatus = .queued
    @Published var progress: Double?
    @Published var bytes: Int64?
    @Published var speed: Double?      // bytes per second
    @Published var eta: TimeInterval?   // seconds
    @Published var log: String = ""
    var process: RcloneProcessHandle?
    var completion: ((Error?) -> Void)?
    var terminalCompletion: ((TransferRecord) -> Void)?
    let createdAt: Date
    var startedAt: Date?
    var completedAt: Date?

    init(
        title: String,
        direction: TransferDirection,
        arguments: [String],
        batchID: UUID? = nil,
        completion: ((Error?) -> Void)? = nil,
        terminalCompletion: ((TransferRecord) -> Void)? = nil,
        status: TransferStatus = .queued,
        bytes: Int64? = nil,
        log: String = "",
        completedAt: Date? = nil
    ) {
        self.title = title
        self.direction = direction
        self.arguments = arguments
        self.batchID = batchID
        self.completion = completion
        self.terminalCompletion = terminalCompletion
        self.createdAt = Date()
        self.status = status
        self.bytes = bytes
        self.log = log
        self.completedAt = completedAt
    }

    var localDestinationURL: URL? {
        guard direction == .download, arguments.count > 2 else { return nil }
        return URL(fileURLWithPath: arguments[2])
    }
}

@MainActor
private struct BatchMeta {
    let direction: TransferDirection
    let total: Int
    let skipped: Int
}

@MainActor
final class TransferManager: ObservableObject {
    @Published private(set) var transfers: [TransferRecord] = []
    @Published var batchSummary: BatchSummary?
    private let service: RcloneService
    private var running: [UUID: TransferRecord] = [:]
    private var batches: [UUID: BatchMeta] = [:]
    var onComplete: ((TransferRecord) -> Void)?

    init(service: RcloneService) {
        self.service = service
        restoreHistory()
    }

    /// Transfers that should be persisted across launches: queued or interrupted (running).
    var pendingForPersistence: [PersistedTransfer] {
        transfers.compactMap {
            switch $0.status {
            case .queued, .running:
                return PersistedTransfer(
                    title: $0.title,
                    direction: $0.direction.rawValue,
                    arguments: $0.arguments
                )
            default:
                return nil
            }
        }
    }

    // MARK: - Enqueue

    /// Enqueue a batch of planned transfers under a conflict policy. Returns the batch id.
    @discardableResult
    func enqueuePlan(
        _ plan: [PlannedTransfer],
        policy: ConflictPolicy,
        completion: ((TransferRecord) -> Void)? = nil
    ) -> UUID? {
        guard !plan.isEmpty else { return nil }
        let batchID = UUID()
        let resolved = resolve(plan: plan, policy: policy, batchID: batchID, completion: completion)
        guard !resolved.records.isEmpty || resolved.skipped > 0 else { return nil }

        batches[batchID] = BatchMeta(
            direction: plan.first?.direction ?? .upload,
            total: plan.count,
            skipped: resolved.skipped
        )
        for record in resolved.records { transfers.append(record) }

        startNextIfNeeded()
        persist()
        return batchID
    }

    private struct ResolvedPlan {
        let records: [TransferRecord]
        let skipped: Int
    }

    private func resolve(
        plan: [PlannedTransfer],
        policy: ConflictPolicy,
        batchID: UUID,
        completion: ((TransferRecord) -> Void)?
    ) -> ResolvedPlan {
        var usedNames = Set(plan.map { Self.lastName(of: $0.destinationPath) })
        var records: [TransferRecord] = []
        var skipped = 0

        for item in plan {
            if policy == .skip, item.hasConflict {
                skipped += 1
                continue
            }

            var destination = item.destinationPath
            if policy == .rename, item.hasConflict {
                let renamed = Self.uniqueName(for: Self.lastName(of: destination), avoiding: usedNames)
                destination = Self.replaceLastName(destination, with: renamed)
                usedNames.insert(renamed)
            }

            let command = item.isDirectory ? "copy" : "copyto"
            var arguments = [command, item.sourcePath, destination]
            if let flag = policy.rcloneFlag { arguments.append(flag) }

            records.append(TransferRecord(
                title: item.title,
                direction: item.direction,
                arguments: arguments,
                batchID: batchID,
                terminalCompletion: completion
            ))
        }
        return ResolvedPlan(records: records, skipped: skipped)
    }

    /// Single non-batch download entry point used by Finder file promises.
    func download(
        _ item: RemoteItem,
        from location: RemoteLocation,
        to destinationURL: URL,
        completion: ((Error?) -> Void)? = nil
    ) {
        let source = location.appending(item.name).target
        let arguments = item.isDirectory
            ? ["copy", source, destinationURL.path]
            : ["copyto", source, destinationURL.path]
        enqueue(TransferRecord(
            title: item.name,
            direction: .download,
            arguments: arguments,
            completion: completion
        ))
    }

    func cancel(_ transfer: TransferRecord) {
        switch transfer.status {
        case .queued:
            transfer.status = .cancelled
            transfer.completion?(CancellationError())
            transfer.completion = nil
            recordTerminal(transfer)
            onComplete?(transfer)
        case .running:
            transfer.status = .cancelled
            transfer.process?.terminate()
        default:
            break
        }
        startNextIfNeeded()
    }

    func cancelActive() {
        if let running = running.values.first { cancel(running) }
    }

    func retry(_ transfer: TransferRecord) {
        guard case .failed = transfer.status else { return }
        enqueue(TransferRecord(
            title: transfer.title,
            direction: transfer.direction,
            arguments: transfer.arguments
        ))
    }

    func retryAllFailed() {
        let failed = transfers.filter {
            if case .failed = $0.status { return true }
            return false
        }
        failed.forEach(retry)
    }

    func clearFinished() {
        transfers.removeAll {
            switch $0.status {
            case .completed, .cancelled, .failed: true
            default: false
            }
        }
        persist()
    }

    // MARK: - Persistence

    private func persist() {
        TransferPersistence.save(pendingForPersistence)
        let history = transfers.compactMap { record -> PersistedHistoryTransfer? in
            guard record.status.isTerminal, let completedAt = record.completedAt else { return nil }
            let failureReason: String?
            let status: String
            switch record.status {
            case .completed:
                status = "completed"
                failureReason = nil
            case .cancelled:
                status = "cancelled"
                failureReason = nil
            case .failed(let reason):
                status = "failed"
                failureReason = reason
            default:
                return nil
            }
            return PersistedHistoryTransfer(
                title: record.title,
                direction: record.direction.rawValue,
                arguments: record.arguments,
                status: status,
                failureReason: failureReason,
                bytes: record.bytes,
                completedAt: completedAt,
                log: record.log
            )
        }
        TransferPersistence.saveHistory(history)
    }

    private func restoreHistory() {
        let cutoff = TransferSettings.retentionInterval.map { Date().addingTimeInterval(-$0) }
        for item in TransferPersistence.loadHistory() {
            guard cutoff.map({ item.completedAt >= $0 }) ?? true,
                  let direction = TransferDirection(rawValue: item.direction) else { continue }
            let status: TransferStatus
            switch item.status {
            case "completed": status = .completed
            case "cancelled": status = .cancelled
            case "failed": status = .failed(item.failureReason ?? "Transfer failed")
            default: continue
            }
            transfers.append(TransferRecord(
                title: item.title,
                direction: direction,
                arguments: item.arguments,
                status: status,
                bytes: item.bytes,
                log: item.log,
                completedAt: item.completedAt
            ))
        }
    }

    /// Re-enqueue transfers persisted from a previous session.
    func restore(_ pending: [PersistedTransfer]) {
        for item in pending {
            guard let direction = TransferDirection(rawValue: item.direction) else { continue }
            enqueue(TransferRecord(
                title: item.title,
                direction: direction,
                arguments: item.arguments
            ))
        }
    }

    // MARK: - Internals

    private func enqueue(_ transfer: TransferRecord) {
        transfers.append(transfer)
        startNextIfNeeded()
        persist()
    }

    private func startNextIfNeeded() {
        while running.count < TransferSettings.concurrency,
              let next = transfers.first(where: { $0.status == .queued }) {
            running[next.id] = next
            next.status = .running
            next.startedAt = Date()
            run(next)
        }
    }

    private func run(_ next: TransferRecord) {
        Task {
            do {
                try await service.transfer(
                    arguments: next.arguments,
                    onProcess: { process in
                        Task { @MainActor in
                            next.process = process
                            if next.status == .cancelled { process.terminate() }
                        }
                    },
                    onStats: { stats in
                        Task { @MainActor in
                            next.progress = stats.progress
                            next.bytes = stats.bytes
                            next.speed = stats.speed
                            next.eta = stats.eta
                        }
                    },
                    onLog: { line in
                        guard !line.isEmpty else { return }
                        Task { @MainActor in
                            next.log += line + "\n"
                            if next.log.count > 512_000 { next.log = String(next.log.suffix(256_000)) }
                        }
                    }
                )
                if next.status == .cancelled {
                    next.completion?(CancellationError())
                } else {
                    next.progress = 1
                    next.speed = nil
                    next.eta = nil
                    next.status = .completed
                    next.completion?(nil)
                }
            } catch {
                if next.status == .cancelled {
                    next.completion?(CancellationError())
                } else {
                    next.status = .failed(error.localizedDescription)
                    next.completion?(error)
                }
            }
            onComplete?(next)
            next.completion = nil
            next.process = nil
            recordTerminal(next)
            running.removeValue(forKey: next.id)
            startNextIfNeeded()
        }
    }

    /// Derive a batch summary from the transfers array when its last record goes terminal.
    /// The `transfers` array + each record's `status` are the single source of truth.
    private func recordTerminal(_ record: TransferRecord) {
        record.completedAt = Date()
        record.terminalCompletion?(record)
        record.terminalCompletion = nil
        postNotificationIfNeeded(for: record)
        persist()
        guard let batchID = record.batchID else { return }
        let batchRecords = transfers.filter { $0.batchID == batchID }
        guard batchRecords.allSatisfy({ $0.status.isTerminal }) else { return }

        let meta = batches.removeValue(forKey: batchID)
            ?? BatchMeta(direction: record.direction, total: batchRecords.count, skipped: 0)
        let completed = batchRecords.filter { $0.status == .completed }.count
        let failures = batchRecords.compactMap { record -> (String, String)? in
            if case .failed(let reason) = record.status { return (record.title, reason) }
            return nil
        }
        // Only surface a summary for real batches or batches with skipped items.
        guard meta.total > 1 || meta.skipped > 0 else { return }
        batchSummary = BatchSummary(
            direction: meta.direction,
            total: meta.total,
            completed: completed,
            failed: failures.count,
            skipped: meta.skipped,
            failures: failures
        )
    }

    private func postNotificationIfNeeded(for record: TransferRecord) {
        guard TransferSettings.notificationsEnabled else { return }
        let failed: Bool = {
            if case .failed = record.status { return true }
            return false
        }()
        let duration = record.startedAt.map { Date().timeIntervalSince($0) } ?? 0
        guard failed || (record.status == .completed && duration >= 30) else { return }

        let content = UNMutableNotificationContent()
        content.title = failed ? "Transfer failed" : "Transfer complete"
        let failureReason: String? = {
            if case .failed(let reason) = record.status { return reason }
            return nil
        }()
        content.body = failed ? (failureReason ?? record.title) : record.title
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.add(UNNotificationRequest(
                identifier: "remo.transfer.\(record.id.uuidString)",
                content: content,
                trigger: nil
            ))
        }
    }

    // MARK: - Path helpers

    private static func lastName(of path: String) -> String {
        let comps = path.split(separator: "/")
        return comps.last.map(String.init) ?? path
    }

    private static func replaceLastName(_ path: String, with name: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return name }
        return String(path[...slash]) + name
    }

    private static func uniqueName(for name: String, avoiding used: Set<String>) -> String {
        guard used.contains(name) else { return name }
        let stem: String
        let ext: String
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            stem = String(name[..<dot])
            ext = String(name[dot...])
        } else {
            stem = name
            ext = ""
        }
        var index = 1
        while true {
            let candidate = "\(stem) (\(index))\(ext)"
            if !used.contains(candidate) { return candidate }
            index += 1
        }
    }
}