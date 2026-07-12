import SwiftUI
import UniformTypeIdentifiers

struct FilesWindowView: View {
    let remoteName: String
    @Environment(AppModel.self) private var appModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.transferManager) private var transferManager
    @State private var model: FilesBrowserModel?

    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showUpload = false
    @State private var showDeleteConfirm = false
    @State private var showDownloadError = false
    @State private var downloadErrorMessage = ""

    var body: some View {
        Group {
            if let model {
                VStack(spacing: 0) { toolbar(model); Divider(); content(model) }
            } else {
                VStack(spacing: 12) {
                    ProgressView(); Text("Opening \(remoteName)…").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: appModel.rcloneClientExecutable) {
            guard let client = appModel.rcloneClient, model == nil else { return }
            let m = FilesBrowserModel(remoteName: remoteName, client: client)
            model = m; await m.reload()
        }
        .alert("New Folder", isPresented: $showNewFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Cancel", role: .cancel) { newFolderName = "" }
            Button("Create") {
                let name = newFolderName
                newFolderName = ""
                Task { await model?.createFolder(named: name) }
            }.disabled(!RemotePath.validateName(newFolderName))
        } message: { Text("Enter a name for the new folder.") }
        .alert("Delete", isPresented: $showDeleteConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) { Task { await model?.deleteSelection() } }
        } message: {
            let count = model?.selectedItems.count ?? 0
            Text(count == 1
                 ? "Delete \(model?.selectedItems.first?.name ?? "")? Folders are removed recursively."
                 : "Delete \(count) items? Folders are removed recursively.")
        }
        .alert("Download Error", isPresented: $showDownloadError) {
            Button("OK") { }
        } message: { Text(downloadErrorMessage) }
    }

    // MARK: - Toolbar

    private func toolbar(_ m: FilesBrowserModel) -> some View {
        HStack(spacing: 4) {
            Button("Back", systemImage: "chevron.left") { m.goBack() }.disabled(!m.canGoBack).help("Back")
            Button("Forward", systemImage: "chevron.right") { m.goForward() }.disabled(!m.canGoForward).help("Forward")

            Divider().frame(height: 20)

            Text(m.isRoot ? m.currentPath.remoteName : m.currentPath.components.last!)
                .font(.subheadline).lineLimit(1).truncationMode(.middle)
                .help(m.currentPath.rcloneArgument).frame(maxWidth: .infinity, alignment: .leading)

            if m.isLoading { ProgressView().scaleEffect(0.7).controlSize(.small) }

            Divider().frame(height: 20)

            Button("New Folder", systemImage: "folder.badge.plus") { showNewFolder = true }
                .disabled(!m.canCreateFolder).help("Create new folder")
            Button("Upload", systemImage: "square.and.arrow.down") { showUpload = true }
                .disabled(!m.canUpload).help("Upload files or folders")
            Button("Download", systemImage: "square.and.arrow.up") { downloadSelected(m) }
                .disabled(!m.canDownload).help("Download selected items")
            Button("Delete", systemImage: "trash") { showDeleteConfirm = true }
                .disabled(!m.canDelete).help("Delete selected items")

            Divider().frame(height: 20)

            Button("Activity", systemImage: "tray.full") { openWindow(id: "activity") }
                .help("Active transfers")
        }
        .padding(.horizontal, 10).padding(.vertical, 6).background(.regularMaterial)
        .fileImporter(isPresented: $showUpload, allowedContentTypes: [.data, .folder],
                     allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, let tm = transferManager else { return }
            model?.upload(urls: urls, using: tm)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func content(_ m: FilesBrowserModel) -> some View {
        if let error = m.error {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "exclamationmark.circle").font(.largeTitle).foregroundStyle(.red)
                Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Retry") { Task { await m.reload() } }.buttonStyle(.borderedProminent)
                Spacer()
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if m.items.isEmpty, !m.isLoading {
            VStack(spacing: 12) {
                Spacer(); Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
                Text("This folder is empty").foregroundStyle(.secondary); Spacer()
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            FileTableView(model: m, onActivate: { [weak tm = transferManager] row in
                guard let tm else { return }
                m.activate(row, using: tm)
            }, transferManager: transferManager, rcloneClient: appModel.rcloneClient)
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
}
