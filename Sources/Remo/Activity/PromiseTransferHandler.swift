import Foundation

/// Manages Finder drag-promise transfers separately from the normal queue.
/// Pure state tracking — TransferManager owns the concurrency slot management.
@MainActor
final class PromiseTransferHandler {
    private(set) var promiseIDs = Set<UUID>()
    private var runningPromiseIDs = Set<UUID>()
    private var waitingPromiseSlots: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var promiseCancellers: [UUID: @Sendable () -> Void] = [:]
    private var cancelledIDs = Set<UUID>()

    init() {}

    func register() -> UUID {
        let id = UUID()
        promiseIDs.insert(id)
        return id
    }

    /// Wait for a concurrency slot. Returns true when the slot is available and transfer should start.
    func waitForSlot(id: UUID) async -> Bool {
        guard !Task.isCancelled, promiseIDs.contains(id), !cancelledIDs.contains(id) else { return false }
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, promiseIDs.contains(id), !cancelledIDs.contains(id) else {
                    continuation.resume(returning: false)
                    return
                }
                waitingPromiseSlots[id] = continuation
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.cancel(id: id) }
        })
    }

    func isAwaitingSlot(_ id: UUID) -> Bool {
        waitingPromiseSlots[id] != nil
    }

    func setCanceller(id: UUID, _ cancel: @escaping @Sendable () -> Void) {
        guard promiseIDs.contains(id) else { return }
        promiseCancellers[id] = cancel
        if cancelledIDs.contains(id) { cancel() }
    }

    func markRunning(_ id: UUID) {
        runningPromiseIDs.insert(id)
    }

    func complete(id: UUID) {
        cancelledIDs.remove(id)
        promiseCancellers[id] = nil
        promiseIDs.remove(id)
        runningPromiseIDs.remove(id)
    }

    func cancel(id: UUID) {
        guard promiseIDs.contains(id) else { return }
        cancelledIDs.insert(id)
        promiseCancellers[id]?()
        if let waiter = waitingPromiseSlots.removeValue(forKey: id) {
            waiter.resume(returning: false)
        }
    }

    func remove(id: UUID) {
        promiseCancellers[id]?()
        promiseCancellers[id] = nil
        if let waiter = waitingPromiseSlots.removeValue(forKey: id) {
            waiter.resume(returning: false)
        }
        cancelledIDs.remove(id)
        promiseIDs.remove(id)
        runningPromiseIDs.remove(id)
    }

    func cancelAll() {
        cancelledIDs.formUnion(promiseIDs)
        let cancellers = Array(promiseCancellers.values)
        cancellers.forEach { $0() }
        promiseCancellers.removeAll()
        let waiters = Array(waitingPromiseSlots.values)
        waitingPromiseSlots.removeAll()
        waiters.forEach { $0.resume(returning: false) }
    }

    var hasCancelled: Set<UUID> { cancelledIDs }
    func isPromise(_ id: UUID) -> Bool { promiseIDs.contains(id) }
    func isRunning(_ id: UUID) -> Bool { runningPromiseIDs.contains(id) }
    func isCancelled(_ id: UUID) -> Bool { cancelledIDs.contains(id) }

    /// Drains one waiting promise slot, resuming its continuation. Returns the ID or nil.
    func tryDrainOne(maxConcurrent: Int, runningCount: Int) -> UUID? {
        guard runningCount < maxConcurrent, let (id, waiter) = waitingPromiseSlots.first else { return nil }
        waitingPromiseSlots[id] = nil
        guard promiseIDs.contains(id), !cancelledIDs.contains(id) else {
            waiter.resume(returning: false)
            return tryDrainOne(maxConcurrent: maxConcurrent, runningCount: runningCount)
        }
        markRunning(id)
        waiter.resume(returning: true)
        return id
    }
}
