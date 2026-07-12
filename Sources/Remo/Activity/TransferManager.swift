import Foundation

/// App-wide registry for file transfers. It owns queueing, progress, and cancellation.
@MainActor
@Observable
final class TransferManager {
    private(set) var transfers: [Transfer] = []
    private let client: RcloneClient
    @ObservationIgnored private let maxConcurrent = 3
    @ObservationIgnored private let maxOutputCharacters = 200_000
    @ObservationIgnored private var taskByID: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var queue: [(id: UUID, args: [String])] = []
    @ObservationIgnored private var runningCount = 0
    @ObservationIgnored private var promiseIDs = Set<UUID>()
    @ObservationIgnored private var runningPromiseIDs = Set<UUID>()
    @ObservationIgnored private var waitingPromiseSlots: [UUID: CheckedContinuation<Bool, Never>] = [:]
    @ObservationIgnored private var promiseCancellers: [UUID: @Sendable () -> Void] = [:]
    @ObservationIgnored private var cancelledTransferIDs = Set<UUID>()
    @ObservationIgnored private var completionHandlers: [UUID: (TransferState) -> Void] = [:]

    var hasTransfers: Bool { !transfers.isEmpty }
    var activeCount: Int { transfers.filter { $0.state == .queued || $0.state == .running }.count }

    init(client: RcloneClient) {
        self.client = client
    }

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

    /// Registers a Finder file-promise download. It waits for the same concurrency limit as normal transfers.
    func registerPromiseDownload(source: String, destination: String) -> UUID {
        let id = UUID()
        transfers.append(Transfer(
            id: id, direction: .download,
            source: source, destination: destination,
            startTime: Date()
        ))
        promiseIDs.insert(id)
        return id
    }

    func beginPromiseTransfer(id: UUID) async -> Bool {
        guard !Task.isCancelled, promiseIDs.contains(id), !cancelledTransferIDs.contains(id) else { return false }
        if runningCount < maxConcurrent {
            startPromise(id: id)
            return true
        }
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, promiseIDs.contains(id), !cancelledTransferIDs.contains(id) else {
                    continuation.resume(returning: false)
                    return
                }
                waitingPromiseSlots[id] = continuation
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.cancel(id: id) }
        })
    }

    func setPromiseCanceller(id: UUID, _ cancel: @escaping @Sendable () -> Void) {
        guard promiseIDs.contains(id) else { return }
        promiseCancellers[id] = cancel
        if cancelledTransferIDs.contains(id) { cancel() }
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
        let wasCancelled = cancelledTransferIDs.remove(id) != nil
        promiseCancellers[id] = nil
        promiseIDs.remove(id)
        if runningPromiseIDs.remove(id) != nil {
            runningCount -= 1
        }
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            if wasCancelled || error is CancellationError {
                transfers[idx].state = .cancelled
            } else if let error {
                transfers[idx].state = .failed(error.localizedDescription)
            } else {
                transfers[idx].state = .completed
            }
        }
        drainQueue()
    }

    func cancel(id: UUID) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        let isPromise = promiseIDs.contains(id)
        let wasRunning = transfers[idx].state == .running
        transfers[idx].state = .cancelled
        queue.removeAll { $0.id == id }
        let completion = completionHandlers.removeValue(forKey: id)

        if isPromise {
            cancelledTransferIDs.insert(id)
            promiseCancellers[id]?()
            if let waiter = waitingPromiseSlots.removeValue(forKey: id) {
                waiter.resume(returning: false)
            }
        } else {
            taskByID[id]?.cancel()
            taskByID[id] = nil
            if !wasRunning { cancelledTransferIDs.remove(id) }
        }
        completion?(.cancelled)
    }

    func remove(id: UUID) {
        taskByID[id]?.cancel()
        taskByID[id] = nil
        promiseCancellers[id]?()
        promiseCancellers[id] = nil
        if let waiter = waitingPromiseSlots.removeValue(forKey: id) {
            waiter.resume(returning: false)
        }
        let completion = completionHandlers.removeValue(forKey: id)
        cancelledTransferIDs.remove(id)
        promiseIDs.remove(id)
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

        cancelledTransferIDs.formUnion(promiseIDs)
        let cancellers = Array(promiseCancellers.values)
        cancellers.forEach { $0() }
        promiseCancellers.removeAll()
        let waiters = Array(waitingPromiseSlots.values)
        waitingPromiseSlots.removeAll()
        waiters.forEach { $0.resume(returning: false) }
        queue.removeAll()

        for index in transfers.indices where transfers[index].state == .queued || transfers[index].state == .running {
            transfers[index].state = .cancelled
        }
    }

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
            let operation = await client.startTransfer(args: args)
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
        let wasCancelled = cancelledTransferIDs.remove(id) != nil
        let finalState: TransferState = wasCancelled ? .cancelled : state
        if let idx = transfers.firstIndex(where: { $0.id == id }) {
            transfers[idx].state = finalState
        }
        runningCount -= 1
        taskByID[id] = nil
        let completion = completionHandlers.removeValue(forKey: id)
        completion?(finalState)
        drainQueue()
    }

    private func startPromise(id: UUID) {
        guard let idx = transfers.firstIndex(where: { $0.id == id }) else { return }
        runningCount += 1
        runningPromiseIDs.insert(id)
        transfers[idx].state = .running
    }

    private func drainQueue() {
        while runningCount < maxConcurrent {
            if !queue.isEmpty {
                let next = queue.removeFirst()
                guard transfers.contains(where: { $0.id == next.id }) else { continue }
                doStart(id: next.id, args: next.args)
                continue
            }
            guard let (id, waiter) = waitingPromiseSlots.first else { break }
            waitingPromiseSlots[id] = nil
            guard promiseIDs.contains(id), !cancelledTransferIDs.contains(id), transfers.contains(where: { $0.id == id }) else {
                waiter.resume(returning: false)
                continue
            }
            startPromise(id: id)
            waiter.resume(returning: true)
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
