import Foundation

@MainActor
@Observable
final class FilesBrowserModel {
    private(set) var currentPath: RemotePath
    private(set) var items: [RemoteItem] = []
    private(set) var isLoading = false
    private(set) var error: String?

    private var backStack: [RemotePath] = []
    private var forwardStack: [RemotePath] = []
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private let client: RcloneClient

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var isRoot: Bool { currentPath.components.isEmpty }

    init(remoteName: String, client: RcloneClient) {
        self.currentPath = RemotePath(remoteName: remoteName)
        self.client = client
    }

    func reload() async { await loadCurrent() }

    func navigateInto(_ item: RemoteItem) {
        guard item.isDirectory else { return }
        backStack.append(currentPath)
        currentPath = currentPath.appending(item.name)
        forwardStack.removeAll()
        startLoad()
    }

    func goUp() {
        guard let parent = currentPath.parent else { return }
        backStack.append(currentPath)
        currentPath = parent
        forwardStack.removeAll()
        startLoad()
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(currentPath)
        currentPath = prev
        startLoad()
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentPath)
        currentPath = next
        startLoad()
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
