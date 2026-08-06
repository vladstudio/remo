import AppKit
import Foundation

@MainActor
final class BrowserModel: ObservableObject {
    @Published private(set) var remotes: [String] = []
    @Published private(set) var location: RemoteLocation?
    @Published private(set) var items: [RemoteItem] = []
    @Published var selection: Set<RemoteItem.ID> = []
    @Published var filterText = ""
    @Published private(set) var favorites: [RemoteLocation] = []
    @Published private(set) var recentLocations: [RemoteLocation] = []
    @Published private(set) var sortKey: RemoteSortKey
    @Published private(set) var sortAscending: Bool
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var sidebarSelection: SidebarItem?

    @Published var preflight: PreflightRequest?
    @Published var pendingResume: [PersistedTransfer]?
    @Published var startupDiagnostic: StartupDiagnostic?
    @Published private(set) var configurationChanged = false

    let transfers: TransferManager
    private let service: RcloneService
    private var history: [[String]] = []
    private var historyIndex = -1
    private var loadToken = UUID()
    private var refreshTask: Task<Void, Never>?
    private var remotePaths: [String: [String]] = [:]
    private var lastConfigurationSignature: String?

    init(service: RcloneService, transfers: TransferManager) {
        self.service = service
        self.transfers = transfers
        let navigationState = NavigationPersistence.load()
        favorites = navigationState.favorites
        recentLocations = navigationState.recents
        remotePaths = navigationState.lastLocations
        sortKey = RemoteSortKey(rawValue: UserDefaults.standard.string(forKey: "sortKey") ?? "") ?? .name
        sortAscending = UserDefaults.standard.object(forKey: "sortAscending") as? Bool ?? true
        lastConfigurationSignature = service.configurationSignature
        transfers.onComplete = { [weak self] record in
            if record.direction == .upload { self?.refresh() }
        }
    }

    var selectedItems: [RemoteItem] {
        items.filter { selection.contains($0.id) }
    }

    var displayedItems: [RemoteItem] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty
            ? items
            : items.filter { $0.name.localizedCaseInsensitiveContains(query) }
        return filtered.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            switch sortKey {
            case .name:
                let result = lhs.name.localizedStandardCompare(rhs.name)
                if result != .orderedSame { return sortAscending ? result == .orderedAscending : result == .orderedDescending }
            case .size:
                if lhs.size != rhs.size {
                    if lhs.size < 0 { return false }
                    if rhs.size < 0 { return true }
                    return sortAscending ? lhs.size < rhs.size : lhs.size > rhs.size
                }
            case .modified:
                if lhs.modTime != rhs.modTime {
                    if lhs.modTime == nil { return false }
                    if rhs.modTime == nil { return true }
                    return sortAscending ? lhs.modTime! < rhs.modTime! : lhs.modTime! > rhs.modTime!
                }
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    var isBrowsing: Bool {
        switch sidebarSelection {
        case .remote(_), .location(_): true
        default: false
        }
    }

    func updateFilter(_ text: String) {
        filterText = text
        selection.formIntersection(Set(displayedItems.map(\.id)))
    }

    func setSort(_ key: RemoteSortKey, ascending: Bool) {
        sortKey = key
        sortAscending = ascending
        UserDefaults.standard.set(key.rawValue, forKey: "sortKey")
        UserDefaults.standard.set(ascending, forKey: "sortAscending")
    }

    func toggleFavorite() {
        guard let location else { return }
        if let index = favorites.firstIndex(of: location) {
            favorites.remove(at: index)
        } else {
            favorites.insert(location, at: 0)
        }
        saveNavigationState()
    }

    func removeFavorite(_ location: RemoteLocation) {
        favorites.removeAll { $0 == location }
        saveNavigationState()
    }

    func isFavorite(_ location: RemoteLocation) -> Bool {
        favorites.contains(location)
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

    // MARK: - Startup / remotes

    func loadRemotes() {
        startupDiagnostic = nil
        let signature = service.configurationSignature
        configurationChanged = lastConfigurationSignature.map { $0 != signature } ?? false
        lastConfigurationSignature = signature

        if let diagnostic = service.executableDiagnostic {
            showStartupDiagnostic(title: "Invalid rclone executable", message: diagnostic, suggestion: "Choose a working executable in Settings, then reload remotes.")
            return
        }
        if !service.isInstalled {
            showStartupDiagnostic(
                title: "rclone not found",
                message: "Remo needs the `rclone` command in /opt/homebrew/bin, /usr/local/bin, or your PATH.",
                suggestion: "Install it from rclone.org or with `brew install rclone`, then choose Refresh Remotes."
            )
            return
        }
        if let diagnostic = service.configurationDiagnostic {
            showStartupDiagnostic(title: "rclone configuration unavailable", message: diagnostic, suggestion: "Choose a readable config file in Settings, then reload remotes.")
            return
        }

        Task {
            do {
                let loaded = try await service.listRemotes()
                remotes = loaded
                favorites.removeAll { !loaded.contains($0.remote) }
                recentLocations.removeAll { !loaded.contains($0.remote) }
                remotePaths = remotePaths.filter { loaded.contains($0.key) }
                saveNavigationState()
                errorMessage = nil
                if loaded.isEmpty {
                    location = nil
                    items = []
                    sidebarSelection = nil
                    startupDiagnostic = StartupDiagnostic(
                        title: "No remotes configured",
                        message: "rclone has no remotes to browse.",
                        suggestion: "Run `rclone config` to add one, then choose Refresh Remotes."
                    )
                    return
                }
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
                let message = error.localizedDescription
                let suggestion = Self.credentialsHint(for: message)
                startupDiagnostic = StartupDiagnostic(
                    title: "Could not read rclone configuration",
                    message: message,
                    suggestion: suggestion
                )
            }
        }
    }

    /// Reload the configured executable and remote list after changing rclone settings.
    func reloadRemotes() {
        loadRemotes()
    }

    private func showStartupDiagnostic(title: String, message: String, suggestion: String?) {
        remotes = []
        location = nil
        items = []
        sidebarSelection = nil
        startupDiagnostic = StartupDiagnostic(title: title, message: message, suggestion: suggestion)
    }

    /// Offer to resume transfers persisted from the previous session.
    func loadPersistedQueue() {
        let pending = TransferPersistence.load()
        guard !pending.isEmpty else { return }
        pendingResume = pending
    }

    func resumePersistedQueue() {
        if let pending = pendingResume { transfers.restore(pending) }
        pendingResume = nil
        TransferPersistence.clear()
    }

    func discardPersistedQueue() {
        pendingResume = nil
        TransferPersistence.clear()
    }

    func selectRemote(_ remote: String) {
        guard remotes.contains(remote) else { return }
        if location?.remote == remote {
            if location?.components.isEmpty == true {
                sidebarSelection = .remote(remote)
            } else {
                navigate(to: [])
            }
            return
        }
        if let current = location { remotePaths[current.remote] = current.components }
        UserDefaults.standard.set(remote, forKey: "selectedRemote")
        let components = remotePaths[remote] ?? []
        history = [components]
        historyIndex = 0
        let next = RemoteLocation(remote: remote, components: components)
        location = next
        sidebarSelection = .remote(remote)
        recordRecent(next)
        selection = []
        items = []
        saveNavigationState()
        refresh()
    }

    func selectLocation(_ target: RemoteLocation) {
        guard remotes.contains(target.remote) else { return }
        if location?.remote == target.remote {
            navigate(to: target.components)
            sidebarSelection = .location(target)
            return
        }
        if let current = location { remotePaths[current.remote] = current.components }
        UserDefaults.standard.set(target.remote, forKey: "selectedRemote")
        remotePaths[target.remote] = target.components
        history = [target.components]
        historyIndex = 0
        location = target
        sidebarSelection = .location(target)
        recordRecent(target)
        selection = []
        items = []
        saveNavigationState()
        refresh()
    }

    func select(_ item: SidebarItem) {
        switch item {
        case .remote(let remote): selectRemote(remote)
        case .location(let location): selectLocation(location)
        case .transfer: sidebarSelection = item
        }
    }

    func openSelected() {
        guard selectedItems.count == 1, let item = selectedItems.first, item.isDirectory else {
            NSSound.beep()
            return
        }
        open(item)
    }

    func open(_ item: RemoteItem) {
        guard let location else { return }
        if item.isDirectory {
            navigate(to: location.components + [item.name])
        } else {
            downloadToCache(item, action: { url in
                NSWorkspace.shared.open(url)
            })
        }
    }

    func downloadAndOpen(_ item: RemoteItem) {
        downloadToCache(item) { url in
            NSWorkspace.shared.open(url)
        }
    }

    func revealInFinder(_ item: RemoteItem) {
        downloadToCache(item) { url in
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func preview(_ item: RemoteItem) {
        guard !item.isDirectory else { NSSound.beep(); return }
        downloadToCache(item) { url in
            QuickLookPreview.shared.show(url: url)
        }
    }

    func openWith(_ item: RemoteItem) {
        guard !item.isDirectory else { NSSound.beep(); return }
        let panel = NSOpenPanel()
        panel.title = "Choose Application"
        panel.prompt = "Open With"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.begin { response in
            guard response == .OK, let application = panel.url else { return }
            self.downloadToCache(item) { url in
                NSWorkspace.shared.open(
                    [url],
                    withApplicationAt: application,
                    configuration: NSWorkspace.OpenConfiguration()
                )
            }
        }
    }

    private func downloadToCache(_ item: RemoteItem, action: @escaping (URL) -> Void) {
        guard let location else { return }
        let destination = DownloadCache.destination(for: item.name)
        let folder = destination.deletingLastPathComponent()
        let plan = buildDownloadPlan(items: [item], from: location, to: folder)
        transfers.enqueuePlan(plan, policy: .overwrite) { record in
            guard record.status == .completed else { return }
            action(destination)
        }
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
        let next = RemoteLocation(remote: remote, components: history[index])
        location = next
        remotePaths[remote] = next.components
        recordRecent(next)
        selection = []
        items = []
        saveNavigationState()
        refresh()
    }

    func navigateToAddress(_ address: String) {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let remote = remotes.sorted(by: { $0.count > $1.count }).first(where: { input.hasPrefix($0) }) else {
            errorMessage = "Enter a path beginning with a configured remote, such as remote:/folder."
            return
        }
        let suffix = String(input.dropFirst(remote.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let components = suffix.isEmpty ? [] : suffix.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !components.contains(where: { $0 == "." || $0 == ".." }) else {
            errorMessage = "Remote paths cannot contain “.” or “..” components."
            return
        }
        selectLocation(RemoteLocation(remote: remote, components: components))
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
            startupDiagnostic = nil
        } catch {
            guard loadToken == token else { return }
            let message = error.localizedDescription
            errorMessage = message
            startupDiagnostic = StartupDiagnostic(
                title: "Could not list “\(location.displayPath)”",
                message: message,
                suggestion: Self.credentialsHint(for: message)
            )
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

    // MARK: - Transfers (preflight)

    var defaultConflictPolicy: ConflictPolicy {
        get {
            ConflictPolicy(rawValue: UserDefaults.standard.string(forKey: "conflictPolicy") ?? "") ?? .ask
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "conflictPolicy") }
    }

    /// Build an upload plan against a freshly listed destination so conflict detection
    /// (and therefore `rename` policy) is based on current remote contents, not the
    /// possibly-stale browsing listing.
    func requestUpload(_ urls: [URL]) {
        guard let location else { return }
        Task {
            let destItems: [RemoteItem]
            do {
                destItems = try await service.listItems(at: location)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            let plan = buildUploadPlan(urls: urls, to: location, destItems: destItems)
            guard !plan.isEmpty else { return }
            if plan.count == 1, !plan[0].hasConflict {
                transfers.enqueuePlan(plan, policy: defaultConflictPolicy)
                return
            }
            preflight = PreflightRequest(
                plan: plan,
                destinationLabel: location.displayPath,
                defaultPolicy: defaultConflictPolicy
            )
        }
    }

    func requestDownload(_ selectedItems: [RemoteItem], to directory: URL) {
        guard let location, !selectedItems.isEmpty else { return }
        let plan = buildDownloadPlan(items: selectedItems, from: location, to: directory)
        guard !plan.isEmpty else { return }
        if plan.count == 1, !plan[0].hasConflict {
            transfers.enqueuePlan(plan, policy: defaultConflictPolicy)
            return
        }
        preflight = PreflightRequest(
            plan: plan,
            destinationLabel: directory.path,
            defaultPolicy: defaultConflictPolicy
        )
    }

    func confirmPreflight(policy: ConflictPolicy) {
        guard let request = preflight else { return }
        defaultConflictPolicy = policy
        transfers.enqueuePlan(request.plan, policy: policy)
        preflight = nil
    }

    func cancelPreflight() {
        preflight = nil
    }

    private func buildUploadPlan(urls: [URL], to location: RemoteLocation, destItems: [RemoteItem]) -> [PlannedTransfer] {
        let destByName: [String: RemoteItem] = Dictionary(uniqueKeysWithValues: destItems.map { ($0.name, $0) })
        var plan: [PlannedTransfer] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            let name = url.lastPathComponent
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value
            let dest = destByName[name]
            plan.append(PlannedTransfer(
                title: name,
                direction: .upload,
                sourcePath: url.path,
                destinationPath: location.appending(name).target,
                isDirectory: isDirectory.boolValue,
                size: size,
                destinationExists: dest != nil
            ))
        }
        return plan
    }

    private func buildDownloadPlan(items: [RemoteItem], from location: RemoteLocation, to directory: URL) -> [PlannedTransfer] {
        var plan: [PlannedTransfer] = []
        for item in items {
            let destURL = directory.appendingPathComponent(item.name)
            let destExists = FileManager.default.fileExists(atPath: destURL.path)
            let source = location.appending(item.name).target
            plan.append(PlannedTransfer(
                title: item.name,
                direction: .download,
                sourcePath: source,
                destinationPath: destURL.path,
                isDirectory: item.isDirectory,
                size: item.size < 0 ? nil : item.size,
                destinationExists: destExists
            ))
        }
        return plan
    }

    // MARK: - Diagnostics helpers

    private static func credentialsHint(for message: String) -> String? {
        let lower = message.lowercased()
        let keywords = ["expired", "token", "credential", "unauthorized", "auth", "permission", "forbidden", "oauth"]
        guard keywords.contains(where: { lower.contains($0) }) || message.contains("401") || message.contains("403") else {
            return "Check that the remote is reachable and try again."
        }
        return "Credentials may have expired. Re-authorize the remote with `rclone config`."
    }

    private func navigate(to components: [String]) {
        guard let location, components != location.components else { return }
        if historyIndex < history.count - 1 {
            history.removeSubrange((historyIndex + 1)..<history.count)
        }
        history.append(components)
        historyIndex = history.count - 1
        let next = RemoteLocation(remote: location.remote, components: components)
        self.location = next
        remotePaths[next.remote] = next.components
        recordRecent(next)
        sidebarSelection = .remote(next.remote)
        selection = []
        items = []
        saveNavigationState()
        refresh()
    }

    private func recordRecent(_ location: RemoteLocation) {
        recentLocations.removeAll { $0 == location }
        recentLocations.insert(location, at: 0)
        if recentLocations.count > 20 { recentLocations.removeLast(recentLocations.count - 20) }
    }

    private func saveNavigationState() {
        NavigationPersistence.save(NavigationState(
            favorites: favorites,
            recents: recentLocations,
            lastLocations: remotePaths
        ))
    }
}