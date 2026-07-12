import Foundation

@MainActor
@Observable
final class FilesBrowserModel {
    private(set) var currentPath: RemotePath
    private(set) var items: [RemoteItem] = []
    private(set) var isLoading = false
    private(set) var isMutating = false
    private(set) var error: String?
    var selectedItemIDs = Set<String>()

    private var backStack: [RemotePath] = []
    private var forwardStack: [RemotePath] = []
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    nonisolated private let client: RcloneClient

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var isRoot: Bool { currentPath.components.isEmpty }
    var selectedItems: [RemoteItem] { items.filter { selectedItemIDs.contains($0.id) } }
    var canCreateFolder: Bool { !isLoading && !isMutating && error == nil }
    var canUpload: Bool { !isLoading && !isMutating && error == nil }
    var canDelete: Bool { !selectedItemIDs.isEmpty && !isMutating }
    var canDownload: Bool { !selectedItemIDs.isEmpty && !isMutating }

    init(remoteName: String, client: RcloneClient) {
        self.currentPath = RemotePath(remoteName: remoteName)
        self.client = client
    }

    // MARK: - Navigation

    func reload() async { selectedItemIDs.removeAll(); await loadCurrent() }

    func navigateInto(_ item: RemoteItem) {
        guard item.isDirectory else { return }
        selectedItemIDs.removeAll()
        backStack.append(currentPath)
        currentPath = currentPath.appending(item.name)
        forwardStack.removeAll()
        startLoad()
    }

    func goUp() {
        guard let parent = currentPath.parent else { return }
        selectedItemIDs.removeAll()
        backStack.append(currentPath)
        currentPath = parent
        forwardStack.removeAll()
        startLoad()
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        selectedItemIDs.removeAll()
        forwardStack.append(currentPath)
        currentPath = prev
        startLoad()
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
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
        } catch { self.error = error.localizedDescription }
    }

    func deleteSelection() async {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        selectedItemIDs.removeAll()
        isMutating = true
        defer { isMutating = false }
        for item in sel {
            do { try await client.delete(item, from: currentPath) }
            catch { self.error = error.localizedDescription; return }
        }
        await reload()
    }

    func upload(urls: [URL]) {
        Task {
            isMutating = true
            defer { isMutating = false }
            for url in urls {
                let dest = currentPath.appending(url.lastPathComponent)
                do { try await client.copyToRemote(local: url, toRemote: dest) }
                catch { self.error = error.localizedDescription; return }
            }
            await reload()
        }
    }

    func downloadSelection(to directory: URL) {
        guard !selectedItems.isEmpty else { return }
        let sel = selectedItems
        selectedItemIDs.removeAll()
        Task {
            isMutating = true
            defer { isMutating = false }
            for item in sel {
                let source = currentPath.appending(item.name)
                do { try await client.copyToLocal(source: source, toLocal: directory, isDirectory: item.isDirectory) }
                catch { self.error = error.localizedDescription; return }
            }
        }
    }

    /// Activated by double-click or Enter: navigate into directory, or download file to ~/Downloads.
    func activate(_ row: FileTableRow) {
        switch row {
        case .up: goUp()
        case .item(let item):
            if item.isDirectory { navigateInto(item) }
            else { downloadItemToDownloads(item) }
        }
    }

    private func downloadItemToDownloads(_ item: RemoteItem) {
        guard let downloads = try? FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else {
            error = "Cannot locate the Downloads folder"
            return
        }
        let source = currentPath.appending(item.name)
        Task {
            isMutating = true
            defer { isMutating = false }
            do { try await client.copyToLocal(source: source, toLocal: downloads, isDirectory: false) }
            catch { self.error = error.localizedDescription }
        }
    }

    // MARK: - Private

    private func startLoad() {
        loadTask?.cancel()
        loadTask = Task { await loadCurrent() }
    }

    private func loadCurrent() async {
        isLoading = true; error = nil
        let gen = generation + 1; generation = gen
        do {
            let result = try await client.listDirectory(at: currentPath)
            guard generation == gen else { return }
            items = result
        } catch let e {
            guard generation == gen else { return }
            error = e.localizedDescription
        }
        isLoading = false
    }
}
