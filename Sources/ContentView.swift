import AppKit
import Combine
import SwiftUI

@MainActor
struct RemoRootView: View {
    @EnvironmentObject private var commands: RemoCommandState
    @StateObject private var model: BrowserModel
    @State private var namingAction: NamingAction?
    @State private var pendingDelete: [RemoteItem]?
    @State private var transferPanelExpanded = true

    init() {
        let service = RcloneService()
        let transfers = TransferManager(service: service)
        _model = StateObject(wrappedValue: BrowserModel(service: service, transfers: transfers))
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 720, minHeight: 460)
        .toolbar { toolbar }
        .sheet(item: $namingAction) { action in
            NamingSheet(
                title: action.title,
                initialName: action.initialName,
                validate: { validateName($0, renaming: action.item) },
                onSubmit: { name in
                    switch action {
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
        .onAppear { model.loadRemotes() }
        .onReceive(commands.$serial.dropFirst()) { _ in
            guard let command = commands.consume() else { return }
            handle(command)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: remoteSelection) {
                Section("Remotes") {
                    ForEach(model.remotes, id: \.self) { remote in
                        Label(remote.dropLastColon, systemImage: "externaldrive.connected.to.line.below")
                            .tag(remote)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            Button {
                model.loadRemotes()
            } label: {
                Label("Refresh Remotes", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(10)
            .help("Reload remotes from rclone")
        }
    }

    private var remoteSelection: Binding<String?> {
        Binding(
            get: { model.location?.remote },
            set: { if let remote = $0 { model.selectRemote(remote) } }
        )
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if let location = model.location {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                        .foregroundStyle(.secondary)
                    Text(location.displayPath)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("Current remote path: \(location.displayPath)")
                    Spacer()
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
                        items: model.items,
                        selection: $model.selection,
                        location: model.location,
                        transfers: model.transfers,
                        onOpen: model.open,
                        onUpload: model.upload,
                        onDownload: chooseDownloadDestination,
                        onRename: showRename,
                        onDelete: confirmDelete,
                        onNewFolder: { namingAction = .newFolder }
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
                    Label(model.remotes.isEmpty ? "No Remotes" : "Select a Remote", systemImage: "externaldrive")
                } description: {
                    Text(model.errorMessage ?? "Choose an existing rclone remote in the sidebar.")
                } actions: {
                    Button("Refresh Remotes") { model.loadRemotes() }
                }
            }

            if !model.transfers.transfers.isEmpty {
                TransferPanel(manager: model.transfers, isExpanded: $transferPanelExpanded)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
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

            Button {
                namingAction = .newFolder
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
        if pendingDelete?.contains(where: \.isDirectory) == true {
            return "Folders and all of their contents will be permanently deleted from the remote. This cannot be undone."
        }
        return "The selected remote items will be permanently deleted. This cannot be undone."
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
        namingAction = .rename(item)
    }

    private func confirmDelete() {
        guard !model.selectedItems.isEmpty else {
            NSSound.beep()
            return
        }
        pendingDelete = model.selectedItems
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
            if response == .OK { model.upload(panel.urls) }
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
                model.download(selected, to: directory)
            }
        }
    }

    private func handle(_ command: RemoCommand) {
        switch command {
        case .back: model.goBack()
        case .forward: model.goForward()
        case .goUp: model.goUp()
        case .open: model.openSelected()
        case .refresh: model.location == nil ? model.loadRemotes() : model.refresh()
        case .upload: chooseUploadItems()
        case .download: chooseDownloadDestination()
        case .newFolder:
            if model.location != nil { namingAction = .newFolder } else { NSSound.beep() }
        case .rename: showRename()
        case .delete: confirmDelete()
        case .cancelTransfer: model.transfers.cancelActive()
        }
    }
}

private enum NamingAction: Identifiable {
    case newFolder
    case rename(RemoteItem)

    var id: String {
        switch self {
        case .newFolder: "new-folder"
        case .rename(let item): "rename-\(item.id)"
        }
    }

    var title: String {
        switch self {
        case .newFolder: "New Folder"
        case .rename: "Rename Item"
        }
    }

    var initialName: String {
        switch self {
        case .newFolder: "untitled folder"
        case .rename(let item): item.name
        }
    }

    var item: RemoteItem? {
        if case .rename(let item) = self { return item }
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
        .onAppear {
            nameFocused = true
            if title == "Rename Item" {
                DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
            }
        }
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

private struct TransferPanel: View {
    @ObservedObject var manager: TransferManager
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Button {
                    isExpanded.toggle()
                } label: {
                    Label("Transfers (\(manager.transfers.count))", systemImage: isExpanded ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.plain)
                Spacer()
                Button("Clear Finished") { manager.clearFinished() }
                    .disabled(!manager.transfers.contains(where: { $0.status.isFinished }))
            }
            .padding(.horizontal, 12)
            .frame(height: 32)

            if isExpanded {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(manager.transfers.reversed()) { transfer in
                            TransferRow(transfer: transfer, manager: manager)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 130)
            }
        }
        .background(.bar)
    }
}

private struct TransferRow: View {
    @ObservedObject var transfer: TransferRecord
    let manager: TransferManager

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: transfer.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                .foregroundStyle(.secondary)
            Text(transfer.title).lineLimit(1)
            Spacer()
            statusView
                .frame(width: 180, alignment: .trailing)
            actionButton
        }
        .frame(height: 24)
        .help(transfer.status.errorMessage ?? "")
    }

    @ViewBuilder
    private var statusView: some View {
        switch transfer.status {
        case .queued:
            Text("Queued").foregroundStyle(.secondary)
        case .running:
            if let progress = transfer.progress {
                ProgressView(value: progress)
            } else {
                ProgressView().controlSize(.small)
            }
        case .completed:
            Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message):
            Label {
                Text(message).lineLimit(1)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            .foregroundStyle(.red)
        case .cancelled:
            Text("Cancelled").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        switch transfer.status {
        case .queued, .running:
            Button { manager.cancel(transfer) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Cancel")
        case .failed:
            Button { manager.retry(transfer) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Retry")
        default:
            Color.clear.frame(width: 16, height: 16)
        }
    }
}

private extension TransferStatus {
    var isFinished: Bool {
        switch self {
        case .completed, .failed, .cancelled: true
        default: false
        }
    }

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
