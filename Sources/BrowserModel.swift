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

    let transfers: TransferManager
    private let service: RcloneService
    private var history: [[String]] = []
    private var historyIndex = -1
    private var loadToken = UUID()

    init(service: RcloneService, transfers: TransferManager) {
        self.service = service
        self.transfers = transfers
    }

    var selectedItems: [RemoteItem] {
        items.filter { selection.contains($0.id) }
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
                    selectRemote(remote)
                } else {
                    location = nil
                    items = []
                }
            } catch {
                remotes = []
                location = nil
                items = []
                errorMessage = error.localizedDescription
            }
        }
    }

    func selectRemote(_ remote: String) {
        guard remotes.contains(remote), location?.remote != remote else { return }
        UserDefaults.standard.set(remote, forKey: "selectedRemote")
        history = [[]]
        historyIndex = 0
        location = RemoteLocation(remote: remote, components: [])
        selection = []
        refresh()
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
        guard canGoBack, let location else { return }
        historyIndex -= 1
        self.location = RemoteLocation(remote: location.remote, components: history[historyIndex])
        selection = []
        refresh()
    }

    func goForward() {
        guard canGoForward, let location else { return }
        historyIndex += 1
        self.location = RemoteLocation(remote: location.remote, components: history[historyIndex])
        selection = []
        refresh()
    }

    func refresh() {
        guard let location else { return }
        let token = UUID()
        loadToken = token
        isLoading = true
        Task {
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
        transfers.upload(urls, to: location) { [weak self] in
            self?.refresh()
        }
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
        refresh()
    }
}
