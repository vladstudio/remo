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

    @Published var preflight: PreflightRequest?
    @Published var pendingResume: [PersistedTransfer]?
    @Published var startupDiagnostic: StartupDiagnostic?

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
        transfers.onBatchComplete = { [weak self] summary in
            self?.presentBatchSummary(summary)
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

    // MARK: - Startup / remotes

    func loadRemotes() {
        startupDiagnostic = nil
        if !service.isInstalled {
            remotes = []
            location = nil
            items = []
            sidebarSelection = nil
            startupDiagnostic = StartupDiagnostic(
                title: "rclone not found",
                message: "Remo needs the `rclone` command in /opt/homebrew/bin, /usr/local/bin, or your PATH.",
                suggestion: "Install it from rclone.org or with `brew install rclone`, then choose Refresh Remotes."
            )
            return
        }

        Task {
            do {
                let loaded = try await service.listRemotes()
                remotes = loaded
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

    func requestUpload(_ urls: [URL]) {
        guard let location else { return }
        let plan = buildUploadPlan(urls: urls, to: location)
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

    private func buildUploadPlan(urls: [URL], to location: RemoteLocation) -> [PlannedTransfer] {
        let destByName: [String: RemoteItem] = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
        var plan: [PlannedTransfer] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            let name = url.lastPathComponent
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value
            let modTime = attrs?[.modificationDate] as? Date
            let dest = destByName[name]
            plan.append(PlannedTransfer(
                title: name,
                direction: .upload,
                sourcePath: url.path,
                destinationPath: location.appending(name).target,
                isDirectory: isDirectory.boolValue,
                size: size,
                modTime: modTime,
                destinationExists: dest != nil,
                destinationSize: dest?.size,
                destinationModTime: dest?.modTime
            ))
        }
        return plan
    }

    private func buildDownloadPlan(items: [RemoteItem], from location: RemoteLocation, to directory: URL) -> [PlannedTransfer] {
        var plan: [PlannedTransfer] = []
        for item in items {
            let destURL = directory.appendingPathComponent(item.name)
            var destExists = false
            var destSize: Int64?
            var destModTime: Date?
            if FileManager.default.fileExists(atPath: destURL.path) {
                destExists = true
                let attrs = try? FileManager.default.attributesOfItem(atPath: destURL.path)
                destSize = (attrs?[.size] as? NSNumber)?.int64Value
                destModTime = attrs?[.modificationDate] as? Date
            }
            let source = location.appending(item.name).target
            plan.append(PlannedTransfer(
                title: item.name,
                direction: .download,
                sourcePath: source,
                destinationPath: destURL.path,
                isDirectory: item.isDirectory,
                size: item.size < 0 ? nil : item.size,
                modTime: item.modTime,
                destinationExists: destExists,
                destinationSize: destSize,
                destinationModTime: destModTime
            ))
        }
        return plan
    }

    // MARK: - Batch summary

    @Published var batchSummary: BatchSummary?

    private func presentBatchSummary(_ summary: BatchSummary) {
        batchSummary = summary
    }

    func dismissBatchSummary() {
        batchSummary = nil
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
        self.location = RemoteLocation(remote: location.remote, components: components)
        selection = []
        items = []
        refresh()
    }
}