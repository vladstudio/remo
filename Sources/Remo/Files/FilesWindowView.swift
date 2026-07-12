import SwiftUI
import UniformTypeIdentifiers

// MARK: - Window title modifier

extension View {
    /// Sets the window title dynamically. Works reliably even when the `NSWindow`
    /// hasn't been assigned yet at the time of the first title update.
    func windowTitle(_ title: String) -> some View {
        modifier(_WindowTitleModifier(title: title))
    }
}

/// Captures the hosting `NSWindow` and keeps its `.title` in sync.
struct _WindowTitleModifier: ViewModifier {
    let title: String
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            .background(WindowDetector(window: $window))
            // Handles the race: onChange(of: title) may fire before window is set.
            // When window finally arrives, this catches it.
            .onChange(of: window) { _, w in w?.title = title }
            // Handles subsequent navigation: path changes while window is known.
            .onChange(of: title) { _, new in window?.title = new }
    }
}

/// NSViewRepresentable that detects and exposes the enclosing `NSWindow`.
struct WindowDetector: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { [weak v] in
            if let w = v?.window { window = w }
        }
        return v
    }

    func updateNSView(_: NSView, context: Context) {}
}

// MARK: - Files window

struct FilesWindowView: View {
    let remoteName: String
    @Environment(AppModel.self) private var appModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.transferManager) private var transferManager
    @State private var model: FilesBrowserModel?
    @State private var windowID = UUID()
    @State private var isWindowRegistered = false

    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showRename = false
    @State private var renameItem: RemoteItem?
    @State private var renameName = ""
    @State private var showUpload = false
    @State private var showDeleteConfirm = false
    @State private var showDownloadError = false
    @State private var downloadErrorMessage = ""

    var body: some View {
        Group {
            if let model {
                VStack(spacing: 0) {
                    content(model)
                    statusBar(model)
                }
                .toolbar { toolbarItems(model) }
                .windowTitle(model.currentPath.components.last ?? remoteName)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Opening \(remoteName)…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: appModel.rcloneClientExecutable) {
            guard let client = appModel.rcloneClient, model == nil else { return }
            let m = FilesBrowserModel(remoteName: remoteName, client: client)
            model = m
            await m.reload()
        }
        .onAppear {
            guard !isWindowRegistered else { return }
            isWindowRegistered = true
            appModel.registerFileWindow(windowID)
        }
        .onDisappear {
            guard isWindowRegistered else { return }
            isWindowRegistered = false
            if appModel.unregisterFileWindow(windowID) {
                openWindow(id: "connections")
            }
        }
        .fileImporter(isPresented: $showUpload, allowedContentTypes: [.data, .folder],
                     allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, let tm = transferManager else { return }
            model?.upload(urls: urls, using: tm)
        }
        .sheet(isPresented: $showNewFolder) {
            NewFolderView(
                name: $newFolderName,
                onCreate: { name in
                    Task { await model?.createFolder(named: name) }
                    newFolderName = ""
                },
                onCancel: { newFolderName = "" }
            )
        }
        .sheet(isPresented: $showRename) {
            if let item = renameItem {
                RenameView(name: $renameName, itemName: item.name, onRename: { newName in
                    Task { await model?.rename(item, to: newName) }
                    renameName = ""
                    renameItem = nil
                }, onCancel: {
                    renameName = ""
                    renameItem = nil
                })
            }
        }
        .alert("Delete", isPresented: $showDeleteConfirm) {
            Button("Cancel", role: .cancel) { }
                .keyboardShortcut(.cancelAction)
            Button("Delete", role: .destructive) { Task { await model?.deleteSelection() } }
                .keyboardShortcut(.defaultAction)
        } message: {
            let count = model?.selectedItems.count ?? 0
            Text(count == 1
                 ? "Delete \(model?.selectedItems.first?.name ?? "")? Folders are removed recursively."
                 : "Delete \(count) items? Folders are removed recursively.")
        }
        .alert("Download Error", isPresented: $showDownloadError) {
            Button("OK") { }.keyboardShortcut(.defaultAction)
        } message: { Text(downloadErrorMessage) }
    }

    // MARK: - Native toolbar

    @ToolbarContentBuilder
    private func toolbarItems(_ m: FilesBrowserModel) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 2) {
                Button { m.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                    .disabled(!m.canGoBack).keyboardShortcut("[", modifiers: .command).help("Back")
                Button { m.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                    .disabled(!m.canGoForward).keyboardShortcut("]", modifiers: .command).help("Forward")
                Button { m.goUp() } label: { Label("Up", systemImage: "chevron.up") }
                    .disabled(m.isRoot).keyboardShortcut(.upArrow, modifiers: .command).help("Up")
            }
        }

        ToolbarItem {
            ProgressView()
                .scaleEffect(0.7)
                .controlSize(.small)
                .opacity(m.isLoading ? 1 : 0)
                .frame(width: 16, height: 16)
                .accessibilityHidden(!m.isLoading)
        }

        if m.showCancel {
            ToolbarItem {
                Button("Cancel", systemImage: "xmark.circle") { m.cancelLoading() }
                    .keyboardShortcut(.cancelAction)
                    .help("Cancel navigation")
            }
        }

        ToolbarItem {
            Button { Task { await m.reload() } } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .disabled(!m.canNavigate || m.isMutating)
            .keyboardShortcut("r", modifiers: .command)
            .help("Reload")
        }

        ToolbarItem {
            Button { showNewFolder = true } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .disabled(!m.canCreateFolder)
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .help("Create new folder")
        }

        ToolbarItem {
            Button { showUpload = true } label: {
                Label("Upload", systemImage: "square.and.arrow.up")
            }
            .disabled(!m.canUpload)
            .keyboardShortcut("u", modifiers: .command)
            .help("Upload files or folders")
        }

        ToolbarItem {
            Button { downloadSelected(m) } label: {
                Label("Download", systemImage: "square.and.arrow.down")
            }
            .disabled(!m.canDownload)
            .keyboardShortcut("d", modifiers: .command)
            .help("Download selected items")
        }

        ToolbarItem {
            Button { showDeleteConfirm = true } label: {
                Label("Delete", systemImage: "trash")
            }.disabled(!m.canDelete).help("Delete selected items")
        }

        ToolbarItem {
            let activeCount = transferManager?.activeCount ?? 0
            Button { openWindow(id: "activity") } label: {
                Label("Activity", systemImage: "tray.full")
                    .foregroundStyle(.primary)
                    .overlay(alignment: .topTrailing) {
                        if activeCount > 0 {
                            Text("\(activeCount)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .background(Color.accentColor, in: Capsule())
                                .offset(x: 5, y: -5)
                        }
                    }
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .help("Active transfers")
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func content(_ m: FilesBrowserModel) -> some View {
        if m.items.isEmpty, !m.isLoading {
            if let error = m.error {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "exclamationmark.circle").font(.largeTitle).foregroundStyle(.red)
                    Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Retry") { Task { await m.reload() } }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
                    Text("This folder is empty").foregroundStyle(.secondary)
                    Spacer()
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                if let error = m.error {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                        Text(error).lineLimit(1).foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry") { Task { await m.reload() } }
                    }
                    .padding(8)
                    .background(.red.opacity(0.08))
                }
                if m.items.count > 4 || !m.searchText.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.tertiary).font(.caption)
                        TextField("Filter…", text: Binding(get: { m.searchText }, set: { m.searchText = $0 }))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !m.searchText.isEmpty {
                            Button { m.searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                FileTableView(model: m, onActivate: { [weak tm = transferManager] row in
                    guard let tm else { return }
                    m.activate(row, using: tm)
                }, onDelete: {
                    if m.canDelete { showDeleteConfirm = true }
                }, onRename: { item in
                    renameItem = item
                    renameName = item.name
                    showRename = true
                }, onDownload: { [weak tm = transferManager] item in
                    guard let tm else { return }
                    if item.isDirectory { m.navigateInto(item) }
                    else { m.downloadItemToDownloads(item, using: tm) }
                }, onOpenIn: { [weak tm = transferManager, weak model = model] item in
                    guard let tm, let model else { return }
                    openInDefaultApp(item, from: model.currentPath, using: tm)
                }, transferManager: transferManager, rcloneClient: appModel.rcloneClient)
            }
        }
    }

    // MARK: - Status bar

    private func statusBar(_ m: FilesBrowserModel) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
            Text(m.currentPath.rcloneArgument)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Text(m.searchText.isEmpty ? "\(m.items.count) item\(m.items.count == 1 ? "" : "s")" : "\(m.filteredItems.count) of \(m.items.count)")
            if !m.selectedItemIDs.isEmpty {
                Text(verbatim: "·")
                Text("\(m.selectedItemIDs.count) selected")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) {
            Divider()
        }
    }

    // MARK: - Helpers

    private func downloadSelected(_ m: FilesBrowserModel) {
        guard let downloads = try? FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else {
            downloadErrorMessage = "Cannot locate the Downloads folder"
            showDownloadError = true
            return
        }
        guard let tm = transferManager else { return }
        m.downloadSelection(to: downloads, using: tm)
    }

    private func openInDefaultApp(_ item: RemoteItem, from path: RemotePath, using manager: TransferManager) {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("remo-open", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dest = tempDir.appendingPathComponent(item.name)
        // Remove stale copy if present
        try? FileManager.default.removeItem(at: dest)

        manager.enqueueDownload(item: item, from: path, to: tempDir)
        // Poll until download completes, then open
        Task {
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                if FileManager.default.fileExists(atPath: dest.path) {
                    NSWorkspace.shared.open(dest)
                    return
                }
            }
        }
    }
}

// MARK: - Rename Dialog

private struct RenameView: View {
    @Binding var name: String
    let itemName: String
    let onRename: (String) -> Void
    let onCancel: () -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Text("Rename").font(.headline)
            TextField("New name", text: $name)
                .focused($isFocused)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onAppear { isFocused = true }
                .onSubmit {
                    submit()
                    dismiss()
                }
            HStack(spacing: 12) {
                Button("Cancel") {
                    onCancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Rename") {
                    submit()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!RemotePath.validateName(name) || name == itemName)
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    private func submit() {
        guard RemotePath.validateName(name), name != itemName else { return }
        onRename(name)
    }
}

// MARK: - New Folder Dialog

private struct NewFolderView: View {
    @Binding var name: String
    let onCreate: (String) -> Void
    let onCancel: () -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Text("New Folder").font(.headline)
            TextField("Folder name", text: $name)
                .focused($isFocused)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onAppear { isFocused = true }
                .onSubmit {
                    submit()
                    dismiss()
                }
            HStack(spacing: 12) {
                Button("Cancel") {
                    onCancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Create") {
                    submit()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!RemotePath.validateName(name))
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    private func submit() {
        guard RemotePath.validateName(name) else { return }
        onCreate(name)
    }
}
