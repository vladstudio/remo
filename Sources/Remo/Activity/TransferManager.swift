import Foundation

/// App-wide registry for file transfers. Owns queueing, progress, and cancellation.
/// Promise/Finder-drag transfers are delegated to PromiseTransferHandler.
@MainActor
@Observable
final class TransferManager {
    private(set) var transfers: [Transfer] = []
    private let client: RcloneClientProtocol
    private let promiseHandler: PromiseTransferHandler
    @ObservationIgnored private let maxConcurrent = 3
    @ObservationIgnored private let maxOutputCharacters = 200_000
    @ObservationIgnored private var taskByID: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var queue: [(id: UUID, args: [String])] = []
    @ObservationIgnored private var runningCount = 0
    @ObservationIgnored private var completionHandlers: [UUID: (TransferState) -> Void] = [:]

    var hasTransfers: Bool { !transfers.isEmpty }
    var activeCount: Int { transfers.filter { $0.state == .queued || $0.state == .running }.count }

    init(client: RcloneClientProtocol) {
        self.client = client
        self.promiseHandler = PromiseTransferHandler()
    }

    // MARK: - Enqueue

    @discardableResult
    func enqueueUpload(
        localURL: URL, to dest: RemotePath,
        completion: ((TransferState) -> Void)? = nil
    ) -> UUID {
        let id = UUID()
        let command = localURL.hasDirectoryPath ? "copy" : "copyto"
        transfers.append(Transfer(
            id: id, direction: .upload,
            source: localURL.lastPathComponent,
            destination: dest.rcloneArgument,
            startTime: Date()
        ))
        completionHandlers[id] = completion
        tryStart(id: id, args: [command, localURL.path, dest.rcloneArgument])
        return id
    }

    func enqueueDownload(item: RemoteItem, from parent: RemotePath, to directory: URL) {
        let id = UUID()
        let source = parent.appending(item.name)
        let destination = directory.appendingPathComponent(item.name)
        let command = item.isDirectory ? "copy" : "copyto"
        transfers.append(Transfer(
            id: id, direction: .download,
            source: source.rcloneArgument,
            destination: destination.lastPathComponent,
            startTime: Date()
        ))
        tryStart(id: id, args: [command, source.rcloneArgument, destination.path])
    }

    // MARK: - Promise transfers (delegated)

    func registerPromiseDownload(source: String, destination: String) -> UUID {
        let id = promiseHandler.register()
        transfers.append(Transfer(
            id: id, direction: .download,
            source: source, destination: destination,
            startTime: Date()
        ))
        return id
    }

    func beginPromiseTransfer(id: UUID) async -> Bool {
        // Fast path — available slot
        if runningCount < maxConcurrent {
            guard !promiseHandler.isCancelled(id) else { return false }
            runningCount += 1
            promiseHandler.markRunning(id)
            return true
        }
        // Wait for a slot
        let granted = await promiseHandler.waitForSlot(id: id)
        if granted {
            runningCount += 1
        }
        return granted
    }

    func setPromiseCanceller(id: UUID, _ cancel: @escaping @Sendable () -> Void) {
        promiseHandler.setCanceller(id: id, cancel)
    }

    func updatePromiseProgress(id: UUID, bytesTransferred: Int64, totalBytes: Int64?, speed: String?, eta: String?) {
        updateTransfer(id: id, with: TransferProgress(
            bytesTransferred: bytesTransferred, totalBytes: totalBytes, speed: speed, eta: eta
        ))
    }

    func updatePromiseOutput(id: UUID, chunk: String) {
        appendOutput(id: id, chunk: chunk)
    }

    func completePromiseTransfer(id: UUID, error: (any Error)?) {
        promiseHandler.complete(id: id)
        runningCount -= 1
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            if error is CancellationError {
                transfers[idx].state = .cancelled
            } else if let error {
                transfers[idx].state = .failed(error.localizedDescription)
            } else {
                transfers[idx].state = .completed
            }
        }
        drainQueue()
    }

    // MARK: - Cancel / Remove

    func cancel(id: UUID) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        let isPromise = promiseHandler.isPromise(id)
        transfers[idx].state = .cancelled
        queue.removeAll { $0.id == id }
        let completion = completionHandlers.removeValue(forKey: id)

        if isPromise {
            if promiseHandler.isRunning(id) || promiseHandler.isAwaitingSlot(id) {
                runningCount -= 1
            }
            promiseHandler.cancel(id: id)
        } else {
            taskByID[id]?.cancel()
            taskByID[id] = nil
        }
        completion?(.cancelled)
    }

    func remove(id: UUID) {
        taskByID[id]?.cancel()
        taskByID[id] = nil
        if promiseHandler.isRunning(id) || promiseHandler.isAwaitingSlot(id) {
            runningCount -= 1
        }
        promiseHandler.remove(id: id)
        let completion = completionHandlers.removeValue(forKey: id)
        queue.removeAll { $0.id == id }
        transfers.removeAll { $0.id == id }
        completion?(.cancelled)
    }

    func clearCompleted() {
        transfers.removeAll { transfer in
            switch transfer.state {
            case .completed, .failed, .cancelled: true
            default: false
            }
        }
    }

    /// Terminates every known subprocess before app shutdown.
    func cancelAll() {
        let normalTasks = Array(taskByID.values)
        taskByID.removeAll()
        normalTasks.forEach { $0.cancel() }

        promiseHandler.cancelAll()
        queue.removeAll()

        for index in transfers.indices where transfers[index].state == .queued || transfers[index].state == .running {
            transfers[index].state = .cancelled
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

        let client = self.client
        let task = Task { [weak self] in
            let operation = client.startTransfer(args: args)
            let outputTask = Task { @MainActor [weak self] in
                for await chunk in operation.output {
                    self?.appendOutput(id: id, chunk: chunk)
                }
            }
            let state = await withTaskCancellationHandler(operation: {
                do {
                    for try await progress in operation.progress {
                        await MainActor.run { self?.updateTransfer(id: id, with: progress) }
                    }
                    return Task.isCancelled ? TransferState.cancelled : .completed
                } catch {
                    return Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
                }
            }, onCancel: {
                operation.cancel()
            })
            await outputTask.value
            await MainActor.run { self?.finishTransfer(id: id, state: state) }
        }
        taskByID[id] = task
    }

    private func finishTransfer(id: UUID, state: TransferState) {
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            transfers[idx].state = state
        }
        runningCount -= 1
        taskByID[id] = nil
        let completion = completionHandlers.removeValue(forKey: id)
        completion?(state)
        drainQueue()
    }

    private func drainQueue() {
        while runningCount < maxConcurrent {
            if !queue.isEmpty {
                let next = queue.removeFirst()
                guard transfers.contains(where: { $0.id == next.id }) else { continue }
                doStart(id: next.id, args: next.args)
                continue
            }
            guard promiseHandler.tryDrainOne(maxConcurrent: maxConcurrent, runningCount: runningCount) != nil else { break }
            runningCount += 1
        }
    }

    private func appendOutput(id: UUID, chunk: String) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[idx].output += chunk
        if transfers[idx].output.count > maxOutputCharacters {
            transfers[idx].output = String(transfers[idx].output.suffix(maxOutputCharacters))
        }
    }

    private func updateTransfer(id: UUID, with progress: TransferProgress) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[idx].bytesTransferred = progress.bytesTransferred
        transfers[idx].totalBytes = progress.totalBytes
        transfers[idx].speed = progress.speed
        transfers[idx].eta = progress.eta
    }
}
