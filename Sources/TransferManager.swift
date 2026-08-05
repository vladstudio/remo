import Foundation

@MainActor
final class TransferRecord: ObservableObject, Identifiable {
    let id = UUID()
    let title: String
    let direction: TransferDirection
    let arguments: [String]
    @Published var status: TransferStatus = .queued
    @Published var progress: Double?
    var process: Process?
    var completion: ((Error?) -> Void)?

    init(title: String, direction: TransferDirection, arguments: [String], completion: ((Error?) -> Void)? = nil) {
        self.title = title
        self.direction = direction
        self.arguments = arguments
        self.completion = completion
    }
}

@MainActor
final class TransferManager: ObservableObject {
    @Published private(set) var transfers: [TransferRecord] = []
    private let service: RcloneService
    private var running: TransferRecord?

    init(service: RcloneService) {
        self.service = service
    }

    var activeTransfer: TransferRecord? { running }

    func upload(_ urls: [URL], to location: RemoteLocation, completion: (() -> Void)? = nil) {
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            let destination = location.appending(url.lastPathComponent).target
            let arguments = isDirectory.boolValue
                ? ["copy", url.path, destination]
                : ["copyto", url.path, destination]
            enqueue(
                TransferRecord(title: url.lastPathComponent, direction: .upload, arguments: arguments) { error in
                    if error == nil { completion?() }
                }
            )
        }
    }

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

    func download(_ items: [RemoteItem], from location: RemoteLocation, to directory: URL) {
        for item in items {
            download(item, from: location, to: directory.appendingPathComponent(item.name))
        }
    }

    func cancel(_ transfer: TransferRecord) {
        switch transfer.status {
        case .queued:
            transfer.status = .cancelled
            transfer.completion?(CancellationError())
            transfer.completion = nil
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
    }

    private func enqueue(_ transfer: TransferRecord) {
        transfers.append(transfer)
        startNextIfNeeded()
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
                    onProgress: { progress in
                        Task { @MainActor in next.progress = progress }
                    }
                )
                if next.status == .cancelled {
                    next.completion?(CancellationError())
                } else {
                    next.progress = 1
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
            next.completion = nil
            next.process = nil
            if running === next { running = nil }
            startNextIfNeeded()
        }
    }
}
