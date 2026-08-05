import AppKit
import Foundation

@MainActor
final class BrowserModel: ObservableObject {
    @Published private(set) var remotes: [String] = []
    @Published private(set) var location: RemoteLocation?
    @Published private(set) var items: [RemoteItem] = []
    @Published var selection: Set<RemoteItem.ID> = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var sidebarSelection: SidebarItem?

    let transfers: TransferManager
    private let service: RcloneService
    private var history: [[String]] = []
    private var historyIndex = -1
    private var loadToken = UUID()
    private var refreshTask: Task<Void, Never>?
    private var remotePaths: [String: [String]] = [:]

    init(service: RcloneService, transfers: TransferManager) {
        self.service = service
        self.transfers = transfers
        transfers.onComplete = { [weak self] record in
            if record.direction == .upload { self?.refresh() }
        }
    }

    var selectedItems: [RemoteItem] {
        items.filter { selection.contains($0.id) }
    }

    var isBrowsing: Bool {
        if case .remote = sidebarSelection { return true }
        return false
    }

    func clearFinished() {
        let selectedID = if case .transfer(let id) = sidebarSelection { id } else { UUID() }
        transfers.clearFinished()
        if !transfers.transfers.contains(where: { $0.id == selectedID }), let remote = location?.remote {
            sidebarSelection = .remote(remote)
        }
    }

    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex >= 0 && historyIndex < history.count - 1 }
    var canGoUp: Bool { !(location?.components.isEmpty ?? true) }

    func loadRemotes() {
        Task {
            do {
                let loaded = try await service.listRemotes()
                remotes = loaded
                errorMessage = nil
                if let current = location?.remote, loaded.contains(current) { return }
                let saved = UserDefaults.standard.string(forKey: "selectedRemote")
                if let remote = loaded.first(where: { $0 == saved }) ?? loaded.first {
                    select(.remote(remote))
                } else {
                    location = nil
                    items = []
                    sidebarSelection = nil
                }
            } catch {
                remotes = []
                location = nil
                items = []
                sidebarSelection = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    func selectRemote(_ remote: String) {
        guard remotes.contains(remote) else { return }
        if location?.remote == remote { return }
        if let current = location { remotePaths[current.remote] = current.components }
        UserDefaults.standard.set(remote, forKey: "selectedRemote")
        let components = remotePaths[remote] ?? []
        history = [components]
        historyIndex = 0
        location = RemoteLocation(remote: remote, components: components)
        selection = []
        items = []
        refresh()
    }

    func select(_ item: SidebarItem) {
        sidebarSelection = item
        if case .remote(let remote) = item { selectRemote(remote) }
    }

    func openSelected() {
        guard selectedItems.count == 1, let item = selectedItems.first, item.isDirectory else {
            NSSound.beep()
            return
        }
        open(item)
    }

    func open(_ item: RemoteItem) {
        guard item.isDirectory, let location else { return }
        navigate(to: location.components + [item.name])
    }

    func goUp() {
        guard var components = location?.components, !components.isEmpty else { return }
        components.removeLast()
        navigate(to: components)
    }

    func goBack() {
        guard canGoBack else { return }
        moveTo(historyIndex - 1)
    }

    func goForward() {
        guard canGoForward else { return }
        moveTo(historyIndex + 1)
    }

    private func moveTo(_ index: Int) {
        guard let remote = location?.remote, history.indices.contains(index) else { return }
        historyIndex = index
        location = RemoteLocation(remote: remote, components: history[index])
        selection = []
        items = []
        refresh()
    }

    func refresh() {
        guard let location else { return }
        refreshTask?.cancel()
        let token = UUID()
        loadToken = token
        isLoading = true
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            await self?.load(location, token: token)
        }
    }

    private func load(_ location: RemoteLocation, token: UUID) async {
        do {
            let loaded = try await service.listItems(at: location)
            guard loadToken == token, self.location == location else { return }
            items = loaded
            selection.formIntersection(Set(loaded.map(\.id)))
            errorMessage = nil
        } catch {
            guard loadToken == token else { return }
            errorMessage = error.localizedDescription
        }
        if loadToken == token { isLoading = false }
    }

    func createFolder(named name: String) {
        guard let location else { return }
        Task {
            do {
                try await service.createFolder(at: location.appending(name))
                refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func rename(_ item: RemoteItem, to name: String) {
        guard let location else { return }
        Task {
            do {
                try await service.rename(item, at: location, to: name)
                selection = [name]
                refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func delete(_ selectedItems: [RemoteItem]) {
        guard let location, !selectedItems.isEmpty else { return }
        Task {
            do {
                for item in selectedItems {
                    try await service.delete(item, at: location)
                }
                selection = []
            } catch {
                errorMessage = error.localizedDescription
            }
            refresh()
        }
    }

    func upload(_ urls: [URL]) {
        guard let location else { return }
        transfers.upload(urls, to: location)
    }

    func download(_ selectedItems: [RemoteItem], to directory: URL) {
        guard let location, !selectedItems.isEmpty else { return }
        transfers.download(selectedItems, from: location, to: directory)
    }

    private func navigate(to components: [String]) {
        guard let location, components != location.components else { return }
        if historyIndex < history.count - 1 {
            history.removeSubrange((historyIndex + 1)..<history.count)
        }
        history.append(components)
        historyIndex = history.count - 1
        self.location = RemoteLocation(remote: location.remote, components: components)
        selection = []
        items = []
        refresh()
    }
}
