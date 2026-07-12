import Foundation

/// App-wide registry for file transfers (uploads/downloads).
/// Enforces a concurrency limit, tracks progress, and supports cancellation.
@MainActor
@Observable
final class TransferManager {
    private(set) var transfers: [Transfer] = []
    private let client: RcloneClient
    @ObservationIgnored private let maxConcurrent = 3
    @ObservationIgnored private var taskByID: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var queue: [(id: UUID, args: [String])] = []
    @ObservationIgnored private var runningCount = 0
    @ObservationIgnored private var promiseTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var cancelledTransferIDs: Set<UUID> = []

    var hasTransfers: Bool { !transfers.isEmpty }
    var activeCount: Int { transfers.filter { $0.state == .queued || $0.state == .running }.count }

    init(client: RcloneClient) {
        self.client = client
    }

    // MARK: - Public API

    func enqueueUpload(localURL: URL, to dest: RemotePath) {
        let id = UUID()
        let isDir = localURL.hasDirectoryPath
        let command = isDir ? "copy" : "copyto"
        let t = Transfer(
            id: id, direction: .upload,
            source: localURL.lastPathComponent,
            destination: dest.rcloneArgument,
            startTime: Date()
        )
        transfers.append(t)
        let args = [command, localURL.path, dest.rcloneArgument]
        tryStart(id: id, args: args)
    }

    func enqueueDownload(item: RemoteItem, from parent: RemotePath, to directory: URL) {
        let id = UUID()
        let source = parent.appending(item.name)
        // For files: copyto needs the full file path as destination.
        // For directories: copy into a named subfolder so the original folder name is preserved.
        let destURL = directory.appendingPathComponent(item.name)
        let command = item.isDirectory ? "copy" : "copyto"
        let t = Transfer(
            id: id, direction: .download,
            source: source.rcloneArgument,
            destination: destURL.lastPathComponent,
            startTime: Date()
        )
        transfers.append(t)
        let args = [command, source.rcloneArgument, destURL.path]
        tryStart(id: id, args: args)
    }

    func cancel(id: UUID) {
        taskByID[id]?.cancel()
        taskByID[id] = nil
        promiseTasks[id]?.cancel()
        promiseTasks[id] = nil
        cancelledTransferIDs.insert(id)
        queue.removeAll { $0.id == id }
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        if transfers[idx].state == .queued || transfers[idx].state == .running {
            transfers[idx].state = .cancelled
        }
    }

    func remove(id: UUID) {
        taskByID[id]?.cancel()
        taskByID[id] = nil
        promiseTasks[id]?.cancel()
        promiseTasks[id] = nil
        cancelledTransferIDs.remove(id)
        queue.removeAll { $0.id == id }
        transfers.removeAll { $0.id == id }
    }

    /// Register a promise download (Remo→Finder drag) for Activity tracking.
    /// The caller is responsible for the actual download; call `completePromiseTransfer` when done.
    func registerPromiseDownload(source: String, destination: String) -> UUID {
        let id = UUID()
        let t = Transfer(
            id: id, direction: .download,
            source: source, destination: destination,
            startTime: Date()
        )
        transfers.append(t)
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return id }
        transfers[idx].state = .running
        return id
    }

    /// Update progress for a promise transfer registered via `registerPromiseDownload`.
    func updatePromiseProgress(id: UUID, bytesTransferred: Int64, totalBytes: Int64?, speed: String?, eta: String?) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[idx].bytesTransferred = bytesTransferred
        transfers[idx].totalBytes = totalBytes
        transfers[idx].speed = speed
        transfers[idx].eta = eta
    }

    /// Mark a promise transfer as completed or failed.
    func completePromiseTransfer(id: UUID, error: (any Error)?) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        promiseTasks[id] = nil
        cancelledTransferIDs.remove(id)
        if let error { transfers[idx].state = .failed(error.localizedDescription) }
        else { transfers[idx].state = .completed }
    }

    /// Cancel all running and queued transfers. Called on app termination.
    func cancelAll() {
        for (id, task) in taskByID { task.cancel(); taskByID[id] = nil }
        for (id, task) in promiseTasks { task.cancel(); promiseTasks[id] = nil }
        cancelledTransferIDs.formUnion(transfers.map(\.id))
        queue.removeAll()
        for i in transfers.indices {
            if transfers[i].state == .queued || transfers[i].state == .running {
                transfers[i].state = .cancelled
            }
        }
    }

    // MARK: - Private

    private func tryStart(id: UUID, args: [String]) {
        guard runningCount < maxConcurrent else {
            queue.append((id, args))
            return
        }
        doStart(id: id, args: args)
    }

    private func doStart(id: UUID, args: [String]) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        runningCount += 1
        transfers[idx].state = .running

        let t = Task { [weak self] in
            guard let self else { return }
            var resultState: TransferState = .completed
            let stream = await self.client.startTransfer(args: args)
            do {
                for try await progress in stream {
                    await MainActor.run { self.updateTransfer(id: id, with: progress) }
                }
            } catch {
                resultState = Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
            }
            // Always clean up, even if the transfer was removed while running.
            await MainActor.run {
                if let idx = self.transfers.firstIndex(where: { $0.id == id }) {
                    self.transfers[idx].state = resultState
                }
                self.runningCount -= 1
                self.taskByID[id] = nil
                self.drainQueue()
            }
        }
        taskByID[id] = t
    }

    private func drainQueue() {
        while runningCount < maxConcurrent, !queue.isEmpty {
            let next = queue.removeFirst()
            doStart(id: next.id, args: next.args)
        }
    }

    /// Check if a promise transfer has been cancelled via the UI.
    func isCancelledTransfer(id: UUID) -> Bool {
        cancelledTransferIDs.contains(id)
    }

    private func updateTransfer(id: UUID, with progress: TransferProgress) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[idx].bytesTransferred = progress.bytesTransferred
        transfers[idx].totalBytes = progress.totalBytes
        transfers[idx].speed = progress.speed
        transfers[idx].eta = progress.eta
    }
}
