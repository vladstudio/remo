import Foundation

@MainActor
final class TransferRecord: ObservableObject, Identifiable {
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
    var process: Process?
    var completion: ((Error?) -> Void)?

    init(
        title: String,
        direction: TransferDirection,
        arguments: [String],
        batchID: UUID? = nil,
        completion: ((Error?) -> Void)? = nil
    ) {
        self.title = title
        self.direction = direction
        self.arguments = arguments
        self.batchID = batchID
        self.completion = completion
    }
}

@MainActor
private struct BatchState {
    let direction: TransferDirection
    var total: Int
    var skipped: Int
    var pending: Set<UUID>
    var completed: Int = 0
    var failed: Int = 0
    var failures: [(title: String, reason: String)] = []
}

@MainActor
final class TransferManager: ObservableObject {
    @Published private(set) var transfers: [TransferRecord] = []
    private let service: RcloneService
    private var running: TransferRecord?
    private var batches: [UUID: BatchState] = [:]
    var onComplete: ((TransferRecord) -> Void)?
    var onBatchComplete: ((BatchSummary) -> Void)?

    init(service: RcloneService) {
        self.service = service
    }

    var activeTransfer: TransferRecord? { running }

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
    func enqueuePlan(_ plan: [PlannedTransfer], policy: ConflictPolicy) -> UUID? {
        guard !plan.isEmpty else { return nil }
        let resolved = resolve(plan: plan, policy: policy)
        guard !resolved.records.isEmpty || resolved.skipped > 0 else { return nil }

        let batchID = UUID()
        var state = BatchState(
            direction: plan.first?.direction ?? .upload,
            total: plan.count,
            skipped: resolved.skipped,
            pending: []
        )

        for record in resolved.records {
            record.batchID = batchID
            state.pending.insert(record.id)
            transfers.append(record)
        }
        batches[batchID] = state

        startNextIfNeeded()
        persist()
        return batchID
    }

    private struct ResolvedPlan {
        let records: [TransferRecord]
        let skipped: Int
    }

    private func resolve(plan: [PlannedTransfer], policy: ConflictPolicy) -> ResolvedPlan {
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
                batchID: nil
            ))
        }
        return ResolvedPlan(records: records, skipped: skipped)
    }

    /// Single non-batch enqueue, used by Finder file-promise downloads (drag to Finder).
    func enqueueSingle(
        title: String,
        direction: TransferDirection,
        arguments: [String],
        completion: ((Error?) -> Void)? = nil
    ) {
        enqueue(TransferRecord(
            title: title,
            direction: direction,
            arguments: arguments,
            completion: completion
        ))
    }

    /// Legacy single-file download entry point used by file promises.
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
        enqueueSingle(title: item.name, direction: .download, arguments: arguments, completion: completion)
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
        if let running { cancel(running) }
    }

    func retry(_ transfer: TransferRecord) {
        guard case .failed = transfer.status else { return }
        enqueue(TransferRecord(
            title: transfer.title,
            direction: transfer.direction,
            arguments: transfer.arguments
        ))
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
        Task { @MainActor in TransferPersistence.save(self.pendingForPersistence) }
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
        guard running == nil,
              let next = transfers.first(where: { $0.status == .queued })
        else { return }

        running = next
        next.status = .running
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
            if running === next { running = nil }
            startNextIfNeeded()
        }
    }

    private func recordTerminal(_ record: TransferRecord) {
        guard let batchID = record.batchID, var state = batches[batchID] else { return }
        state.pending.remove(record.id)
        switch record.status {
        case .completed: state.completed += 1
        case .failed(let reason): state.failed += 1
            state.failures.append((record.title, reason))
        case .cancelled: state.completed += 1  // cancelled counts as not-failed
        default: break
        }
        if state.pending.isEmpty {
            batches.removeValue(forKey: batchID)
            let summary = BatchSummary(
                direction: state.direction,
                total: state.total,
                completed: state.completed,
                failed: state.failed,
                skipped: state.skipped,
                failures: state.failures
            )
            // Only surface a summary for real batches or batches with skipped items.
            if state.total > 1 || state.skipped > 0 {
                onBatchComplete?(summary)
            }
        } else {
            batches[batchID] = state
        }
        persist()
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