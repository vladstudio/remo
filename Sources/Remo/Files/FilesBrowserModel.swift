import Foundation

@MainActor
@Observable
final class FilesBrowserModel {
    private(set) var currentPath: RemotePath
    private(set) var items: [RemoteItem] = []
    private(set) var isLoading = false
    private(set) var isMutating = false
    private(set) var error: String?
    private(set) var showCancel = false
    var selectedItemIDs = Set<String>()
    var searchText = ""

    var filteredItems: [RemoteItem] {
        guard !searchText.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    private var backStack: [RemotePath] = []
    private var forwardStack: [RemotePath] = []
    private var generation = 0
    private var loadTask: Task<Void, Never>?

    @ObservationIgnored private var uploadBatches: [UUID: (path: RemotePath, remaining: Int, succeeded: Bool)] = [:]
    nonisolated private let client: RcloneClientProtocol

    var canNavigate: Bool { !isLoading }
    var canGoBack: Bool { !isLoading && !backStack.isEmpty }
    var canGoForward: Bool { !isLoading && !forwardStack.isEmpty }
    var isRoot: Bool { currentPath.components.isEmpty }
    var selectedItems: [RemoteItem] { items.filter { selectedItemIDs.contains($0.id) } }
    var canCreateFolder: Bool { !isLoading && !isMutating && error == nil }
    var canUpload: Bool { !isLoading && !isMutating && error == nil }
    var canDelete: Bool { !isLoading && !selectedItemIDs.isEmpty && !isMutating && error == nil }
    var canDownload: Bool { !isLoading && !selectedItemIDs.isEmpty && !isMutating && error == nil }

    init(remoteName: String, client: RcloneClientProtocol) {
        self.currentPath = RemotePath(remoteName: remoteName)
        self.client = client
    }

    // MARK: - Navigation

    func reload() async {
        let request = nextLoadRequest()
        await load(path: request.path, generation: request.generation)
    }

    func navigateInto(_ item: RemoteItem) {
        guard canNavigate, item.isDirectory else { return }
        selectedItemIDs.removeAll()
        backStack.append(currentPath)
        currentPath = currentPath.appending(item.name)
        forwardStack.removeAll()
        startLoad()
    }

    func goUp() {
        guard canNavigate, let parent = currentPath.parent else { return }
        selectedItemIDs.removeAll()
        backStack.append(currentPath)
        currentPath = parent
        forwardStack.removeAll()
        startLoad()
    }

    func goBack() {
        guard canNavigate, let previous = backStack.popLast() else { return }
        selectedItemIDs.removeAll()
        forwardStack.append(currentPath)
        currentPath = previous
        startLoad()
    }

    func goForward() {
        guard canNavigate, let next = forwardStack.popLast() else { return }
        selectedItemIDs.removeAll()
        backStack.append(currentPath)
        currentPath = next
        startLoad()
    }

    // MARK: - CRUD

    func createFolder(named name: String) async {
        guard RemotePath.validateName(name) else { return }
        isMutating = true
        defer { isMutating = false }
        let target = currentPath.appending(name)
        do {
            try await client.createDirectory(at: target)
            await reload()
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    func deleteSelection() async {
        let selection = selectedItems
        guard !selection.isEmpty else { return }
        selectedItemIDs.removeAll()
        isMutating = true
        defer { isMutating = false }
        for item in selection {
            do {
                try await client.delete(item, from: currentPath)
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
                return
            }
        }
        await reload()
    }

    func upload(urls: [URL], using manager: TransferManager) {
        guard !urls.isEmpty else { return }
        let batchID = UUID()
        let path = currentPath
        uploadBatches[batchID] = (path: path, remaining: urls.count, succeeded: false)
        for url in urls {
            let destination = path.appending(url.lastPathComponent)
            manager.enqueueUpload(localURL: url, to: destination) { [weak self] state in
                self?.finishUpload(batchID: batchID, state: state)
            }
        }
    }

    func downloadSelection(to directory: URL, using manager: TransferManager) {
        let selection = selectedItems
        guard !selection.isEmpty else { return }
        selectedItemIDs.removeAll()
        for item in selection {
            manager.enqueueDownload(item: item, from: currentPath, to: directory)
        }
    }

    /// Activated by double-click: navigate into a directory or download a file to Downloads.
    func activate(_ item: RemoteItem, using manager: TransferManager) {
        guard canNavigate else { return }
        if item.isDirectory { navigateInto(item) }
        else { downloadItemToDownloads(item, using: manager) }
    }

    func downloadItemToDownloads(_ item: RemoteItem, using manager: TransferManager) {
        guard let downloads = try? FileManager.default.url(
            for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        ) else {
            error = "Cannot locate the Downloads folder"
            return
        }
        manager.enqueueDownload(item: item, from: currentPath, to: downloads)
    }

    func rename(_ item: RemoteItem, to newName: String) async {
        guard RemotePath.validateName(newName), newName != item.name else { return }
        isMutating = true
        defer { isMutating = false }
        do {
            try await client.rename(parent: currentPath, from: item.name, to: newName)
            await reload()
        } catch is CancellationError { return }
        catch { self.error = error.localizedDescription }
    }

    func cancelLoading() {
        generation += 1
        loadTask?.cancel()
        loadTask = nil
        isLoading = false
        showCancel = false
        error = nil
    }

    // MARK: - Private

    private func finishUpload(batchID: UUID, state: TransferState) {
        guard var batch = uploadBatches[batchID] else { return }
        batch.remaining -= 1
        if state == .completed { batch.succeeded = true }
        if batch.remaining > 0 {
            uploadBatches[batchID] = batch
            return
        }
        uploadBatches[batchID] = nil
        guard batch.succeeded, currentPath == batch.path else { return }
        Task { await reload() }
    }

    private func startLoad() {
        loadTask?.cancel()
        showCancel = true
        let request = nextLoadRequest()
        loadTask = Task { [weak self] in
            await self?.load(path: request.path, generation: request.generation)
        }
    }

    private func nextLoadRequest() -> (path: RemotePath, generation: Int) {
        generation += 1
        return (currentPath, generation)
    }

    private func load(path: RemotePath, generation requestGeneration: Int) async {
        isLoading = true
        error = nil
        do {
            let result = try await client.listDirectory(at: path)
            guard generation == requestGeneration else { return }
            items = result
            selectedItemIDs.formIntersection(Set(result.map(\.id)))
        } catch is CancellationError {
            guard generation == requestGeneration else { return }
        } catch {
            guard generation == requestGeneration else { return }
            self.error = error.localizedDescription
        }
        guard generation == requestGeneration else { return }
        isLoading = false
        showCancel = false
    }
}
