import AppKit
import Combine
import SwiftUI

@MainActor
struct RemoRootView: View {
    @EnvironmentObject private var commands: RemoCommandState
    @Environment(\.openWindow) private var openWindow
    @StateObject private var model: BrowserModel
    @ObservedObject private var transfers: TransferManager
    @State private var namingAction: NamingAction?
    @State private var pendingDelete: [RemoteItem]?
    @State private var copiedPath = false
    @State private var addressText = ""
    @State private var showInspector = false

    init(service: RcloneService, transfers: TransferManager) {
        _model = StateObject(wrappedValue: BrowserModel(service: service, transfers: transfers))
        _transfers = ObservedObject(wrappedValue: transfers)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .searchable(
            text: Binding(get: { model.filterText }, set: { model.updateFilter($0) }),
            placement: .toolbar,
            prompt: "Search this folder"
        )
        .frame(minWidth: 720, minHeight: 460)
        .toolbar { toolbar }
        .sheet(item: $namingAction) { action in
            NamingSheet(
                title: action.title,
                initialName: action.initialName,
                validate: { validateName($0, renaming: action.item) },
                onSubmit: { name in
                    switch action.kind {
                    case .newFolder:
                        model.createFolder(named: name)
                    case .rename(let item):
                        model.rename(item, to: name)
                    }
                }
            )
        }
        .alert(deleteTitle, isPresented: deletePresented) {
            Button("Cancel", role: .cancel) { pendingDelete = nil }
                .keyboardShortcut(.cancelAction)
            Button("Delete", role: .destructive) {
                if let pendingDelete { model.delete(pendingDelete) }
                pendingDelete = nil
            }
            .keyboardShortcut(.defaultAction)
        } message: {
            Text(deleteMessage)
        }
        .sheet(item: $model.preflight) { request in
            PreflightSheet(
                request: request,
                onCancel: { model.cancelPreflight() },
                onConfirm: { model.confirmPreflight(policy: $0) }
            )
        }
        .sheet(item: $transfers.batchSummary) { summary in
            BatchSummarySheet(summary: summary)
        }
        .alert(resumeTitle, isPresented: resumePresented) {
            Button("Discard", role: .destructive) { model.discardPersistedQueue() }
            Button("Resume") { model.resumePersistedQueue() }
                .keyboardShortcut(.defaultAction)
        } message: {
            Text(resumeMessage)
        }
        .onAppear {
            model.loadRemotes()
            model.loadPersistedQueue()
        }
        .onChange(of: model.location) { _, location in
            addressText = location?.displayPath ?? ""
        }
        .onReceive(commands.$command.compactMap { $0 }) { command in
            handle(command)
            commands.command = nil
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: sidebarSelection) {
                Section("Remotes") {
                    ForEach(model.remotes, id: \.self) { remote in
                        Label(remote.dropLastColon, systemImage: "externaldrive.connected.to.line.below")
                            .tag(SidebarItem.remote(remote))
                    }
                }
                if !model.favorites.isEmpty {
                    Section("Favorites") {
                        ForEach(model.favorites, id: \.self) { location in
                            Label(location.displayPath, systemImage: "star.fill")
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .tag(SidebarItem.location(location))
                                .contextMenu {
                                    Button("Remove Favorite") { model.removeFavorite(location) }
                                }
                        }
                    }
                }
                let recentLocations = model.recentLocations.filter { !model.favorites.contains($0) }
                if !recentLocations.isEmpty {
                    Section("Recent") {
                        ForEach(recentLocations, id: \.self) { location in
                            Label(location.displayPath, systemImage: "clock")
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .tag(SidebarItem.location(location))
                        }
                    }
                }
                if !transfers.transfers.isEmpty {
                    Section("Transfers") {
                        Button {
                            openWindow(id: "transfers")
                        } label: {
                            Label("Open Transfer Center", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            Text(activeTransferCount > 0 ? "\(activeTransferCount) active" : "\(transfers.transfers.count)")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .help("Open Transfer Center (⇧⌘T)")
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            if model.configurationChanged {
                Label("rclone config changed", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }
            HStack(spacing: 4) {
                Button {
                    model.reloadRemotes()
                } label: {
                    Label("Refresh Remotes", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help("Reload remotes from rclone")

                if transfers.transfers.contains(where: { $0.status.isTerminal }) {
                    Button {
                        model.clearFinished()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("Clear finished transfers")
                }
            }
            .padding(10)
        }
    }

    private var activeTransferCount: Int {
        transfers.transfers.filter { !$0.status.isTerminal }.count
    }

    private var sidebarSelection: Binding<SidebarItem?> {
        Binding(
            get: { model.sidebarSelection },
            set: { if let item = $0 { model.select(item) } }
        )
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if let location = model.location {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                        .foregroundStyle(.secondary)
                    TextField("Remote path", text: $addressText)
                        .font(.system(.body, design: .monospaced))
                        .textFieldStyle(.plain)
                        .lineLimit(1)
                        .onSubmit { model.navigateToAddress(addressText) }
                        .accessibilityLabel("Remote path")
                    Button {
                        copyPath(location.displayPath)
                    } label: {
                        Image(systemName: copiedPath ? "checkmark.circle.fill" : "doc.on.doc")
                            .foregroundStyle(copiedPath ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Copy remote path")
                    Button {
                        model.toggleFavorite()
                    } label: {
                        Image(systemName: model.isFavorite(location) ? "star.fill" : "star")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.isFavorite(location) ? .yellow : .secondary)
                    .help(model.isFavorite(location) ? "Remove Favorite" : "Add Favorite")
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(.bar)

                if let error = model.errorMessage {
                    ErrorBanner(message: error) {
                        model.refresh()
                    } dismiss: {
                        model.errorMessage = nil
                    }
                }

                ZStack {
                    BrowserTable(
                        items: model.displayedItems,
                        selection: $model.selection,
                        location: model.location,
                        transfers: model.transfers,
                        onOpen: model.open,
                        onPreview: model.preview,
                        onReveal: model.revealInFinder,
                        onOpenWith: model.openWith,
                        onUpload: model.requestUpload,
                        onDownload: chooseDownloadDestination,
                        onRename: showRename,
                        onDelete: confirmDelete,
                        onCopyPaths: copySelectedPaths,
                        onNewFolder: { namingAction = NamingAction(kind: .newFolder) },
                        sortKey: model.sortKey,
                        sortAscending: model.sortAscending,
                        onSort: model.setSort
                    )

                    if model.isLoading && model.items.isEmpty {
                        ProgressView("Loading…")
                            .padding()
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    } else if model.items.isEmpty && model.errorMessage == nil {
                        ContentUnavailableView(
                            "Empty Folder",
                            systemImage: "folder",
                            description: Text("Drop files here or choose Upload.")
                        )
                        .allowsHitTesting(false)
                    }
                }
            } else {
                ContentUnavailableView {
                    Label(diagnosticTitle, systemImage: "externaldrive")
                } description: {
                    Text(diagnosticDescription)
                } actions: {
                    if let suggestion = model.startupDiagnostic?.suggestion {
                        Text(suggestion).font(.callout).foregroundStyle(.secondary)
                    }
                    Button("Refresh Remotes") { model.reloadRemotes() }
                }
            }

        }
        .inspector(isPresented: $showInspector) {
            ItemInspector(
                items: model.selectedItems,
                location: model.location,
                onCopyPaths: copySelectedPaths,
                onDownload: chooseDownloadDestination,
                onOpen: model.downloadAndOpen,
                onPreview: model.preview,
                onReveal: model.revealInFinder,
                onOpenWith: model.openWith,
                onDelete: confirmDelete
            )
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if model.isBrowsing {
        ToolbarItemGroup(placement: .navigation) {
            Button(action: model.goBack) {
                Label("Back", systemImage: "chevron.left")
            }
            .disabled(!model.canGoBack)
            .help("Back (⌘[)")

            Button(action: model.goForward) {
                Label("Forward", systemImage: "chevron.right")
            }
            .disabled(!model.canGoForward)
            .help("Forward (⌘])")

            Button(action: model.goUp) {
                Label("Go Up", systemImage: "arrow.up")
            }
            .disabled(!model.canGoUp)
            .help("Go Up (⌘↑)")

            Button(action: model.refresh) {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(model.location == nil)
            .help("Refresh (⌘R)")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                openWindow(id: "transfers")
            } label: {
                Label("Transfers", systemImage: "arrow.triangle.2.circlepath")
            }
            .help("Open Transfer Center (⇧⌘T)")

            Button(action: chooseUploadItems) {
                Label("Upload", systemImage: "square.and.arrow.up")
            }
            .disabled(model.location == nil)
            .help("Upload… (⇧⌘U)")

            Button(action: chooseDownloadDestination) {
                Label("Download", systemImage: "square.and.arrow.down")
            }
            .disabled(model.selectedItems.isEmpty)
            .help("Download… (⇧⌘D)")

            Button(action: copySelectedPaths) {
                Label("Copy Paths", systemImage: "doc.on.doc")
            }
            .disabled(model.selectedItems.isEmpty)
            .help("Copy selected remote paths")

            Button {
                showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help("Show Inspector")

            Button {
                namingAction = NamingAction(kind: .newFolder)
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .disabled(model.location == nil)
            .help("New Folder… (⇧⌘N)")

            Button(action: showRename) {
                Label("Rename", systemImage: "pencil")
            }
            .disabled(model.selectedItems.count != 1)
            .help("Rename… (Return)")

            Button(role: .destructive, action: confirmDelete) {
                Label("Delete", systemImage: "trash")
            }
            .disabled(model.selectedItems.isEmpty)
            .help("Delete… (⌘Delete)")
        }
        }
    }

    private var resumePresented: Binding<Bool> {
        Binding(
            get: { model.pendingResume != nil },
            set: { if !$0 { model.pendingResume = nil } }
        )
    }

    private var deletePresented: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )
    }

    private var deleteTitle: String {
        let count = pendingDelete?.count ?? 0
        return count == 1 ? "Delete “\(pendingDelete?.first?.name ?? "")”?" : "Delete \(count) Items?"
    }

    private var deleteMessage: String {
        let summary = DestructiveOperationSummary(items: pendingDelete ?? [])
        if summary.includesRecursiveDeletion {
            return "\(summary.total) item(s), including \(summary.directories) folder(s), and all folder contents will be permanently deleted from the remote. This cannot be undone."
        }
        return "\(summary.total) item(s) will be permanently deleted from the remote. This cannot be undone."
    }

    private var resumeTitle: String { "Resume Pending Transfers?" }

    private var diagnosticTitle: String {
        model.startupDiagnostic?.title ?? (model.remotes.isEmpty ? "No Remotes" : "Select a Remote")
    }
    private var diagnosticDescription: String {
        model.startupDiagnostic?.message
            ?? model.errorMessage
            ?? "Choose an existing rclone remote in the sidebar."
    }
    private var resumeMessage: String {
        let count = model.pendingResume?.count ?? 0
        if count == 1 {
            return "1 transfer from the last session was interrupted. Resume it now or discard."
        }
        return String(count) + " transfers from the last session were interrupted. Resume them now or discard."
    }

    private func validateName(_ name: String, renaming item: RemoteItem?) -> String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a name."
        }
        if name == "." || name == ".." || name.contains("/") || name.contains("\0") {
            return "The name cannot contain “/” or be “.” or “..”."
        }
        if name != item?.name && model.items.contains(where: { $0.name == name }) {
            return "An item with this name already exists."
        }
        if name == item?.name {
            return "Enter a different name."
        }
        return nil
    }

    private func showRename() {
        guard model.selectedItems.count == 1, let item = model.selectedItems.first else {
            NSSound.beep()
            return
        }
        namingAction = NamingAction(kind: .rename(item))
    }

    private func confirmDelete() {
        guard !model.selectedItems.isEmpty else {
            NSSound.beep()
            return
        }
        pendingDelete = model.selectedItems
    }

    private func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        withAnimation { copiedPath = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copiedPath = false } }
    }

    private func copySelectedPaths() {
        guard let location = model.location, !model.selectedItems.isEmpty else {
            NSSound.beep()
            return
        }
        let paths = model.selectedItems.map { location.appending($0.name).displayPath }
        copyPath(paths.joined(separator: "\n"))
    }

    private func chooseUploadItems() {
        guard model.location != nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Upload to Remo"
        panel.prompt = "Upload"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.begin { response in
            if response == .OK { model.requestUpload(panel.urls) }
        }
    }

    private func chooseDownloadDestination() {
        let selected = model.selectedItems
        guard !selected.isEmpty else {
            NSSound.beep()
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose Download Destination"
        panel.prompt = "Download"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { response in
            if response == .OK, let directory = panel.url {
                model.requestDownload(selected, to: directory)
            }
        }
    }

    private func handle(_ command: RemoCommand) {
        switch command {
        case .back: model.goBack()
        case .forward: model.goForward()
        case .goUp: model.goUp()
        case .open: model.openSelected()
        case .refresh: model.location == nil ? model.reloadRemotes() : model.refresh()
        case .upload: chooseUploadItems()
        case .download: chooseDownloadDestination()
        case .newFolder:
            if model.location != nil { namingAction = NamingAction(kind: .newFolder) } else { NSSound.beep() }
        case .rename: showRename()
        case .delete: confirmDelete()
        case .cancelTransfer: transfers.cancelActive()
        case .showTransfers: openWindow(id: "transfers")
        }
    }
}

private struct NamingAction: Identifiable {
    enum Kind { case newFolder, rename(RemoteItem) }
    let id = UUID()
    let kind: Kind

    var title: String {
        switch kind {
        case .newFolder: "New Folder"
        case .rename: "Rename Item"
        }
    }

    var initialName: String {
        switch kind {
        case .newFolder: "untitled folder"
        case .rename(let item): item.name
        }
    }

    var item: RemoteItem? {
        if case .rename(let item) = kind { return item }
        return nil
    }
}

private struct NamingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var name: String
    let title: String
    let validate: (String) -> String?
    let onSubmit: (String) -> Void

    init(title: String, initialName: String, validate: @escaping (String) -> String?, onSubmit: @escaping (String) -> Void) {
        self.title = title
        _name = State(initialValue: initialName)
        self.validate = validate
        self.onSubmit = onSubmit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            TextField("Name", text: $name)
                .focused($nameFocused)
                .onSubmit(submit)
            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(title.replacingOccurrences(of: " Item", with: ""), action: submit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validationError != nil)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { nameFocused = true }
    }

    private var validationError: String? { validate(name) }

    private func submit() {
        guard validationError == nil else { return }
        onSubmit(name)
        dismiss()
    }
}

private struct ErrorBanner: View {
    let message: String
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message).lineLimit(2)
            Spacer()
            Button("Retry", action: retry)
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }
}

private struct TransferSidebarRow: View {
    @ObservedObject var transfer: TransferRecord
    let manager: TransferManager

    var body: some View {
        HStack(spacing: 6) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(transfer.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if case .running = transfer.status, let metrics = metricsLine {
                    Text(metrics)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            action
        }
        .help(helpText)
    }

    private var metricsLine: String? {
        guard let speed = transfer.speed else { return nil }
        var parts = [TransferFormat.speed(speed)]
        if let eta = transfer.eta { parts.append(TransferFormat.eta(eta)) }
        return parts.joined(separator: " · ")
    }

    private var helpText: String {
        if let reason = transfer.status.errorMessage { return reason }
        if let bytes = transfer.bytes, let speed = transfer.speed {
            return TransferFormat.bytes(bytes) + " at " + TransferFormat.speed(speed)
        }
        return "Click to view rclone output"
    }

    @ViewBuilder
    private var icon: some View {
        switch transfer.status {
        case .queued:
            Image(systemName: transfer.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                .foregroundStyle(.secondary)
        case .running:
            ProgressView().controlSize(.small)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch transfer.status {
        case .queued, .running:
            Button { manager.cancel(transfer) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Cancel transfer")
                .help("Cancel")
        case .failed:
            Button { manager.retry(transfer) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Retry transfer")
                .help("Retry")
        default:
            EmptyView()
        }
    }
}

private struct LogBody: View {
    @ObservedObject var record: TransferRecord

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
                Text(record.title)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                Spacer()
                if let reason = record.status.errorMessage {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if let line = metricsLine {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.bar)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    Text(record.log.isEmpty ? "(waiting for output…)" : record.log)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                        .id("end")
                }
                .onChange(of: record.log) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private var metricsLine: String? {
        guard case .running = record.status else { return nil }
        var parts: [String] = []
        if let bytes = record.bytes { parts.append(TransferFormat.bytes(bytes)) }
        if let speed = record.speed { parts.append(TransferFormat.speed(speed)) }
        if let eta = record.eta { parts.append(TransferFormat.eta(eta)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private extension TransferStatus {
    var errorMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

private extension String {
    var dropLastColon: String {
        hasSuffix(":") ? String(dropLast()) : self
    }
}
