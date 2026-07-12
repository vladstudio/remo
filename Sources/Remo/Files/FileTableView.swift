import SwiftUI
@preconcurrency import AppKit
import UniformTypeIdentifiers

// MARK: - Table row

enum FileTableRow: Hashable {
    case up
    case item(RemoteItem)
}

// MARK: - NSViewRepresentable

struct FileTableView: NSViewRepresentable {
    @Bindable var model: FilesBrowserModel
    let onActivate: (FileTableRow) -> Void
    let transferManager: TransferManager?
    let rcloneClient: RcloneClient?

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, client: rcloneClient, manager: transferManager, onActivate: onActivate)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let tv = NSTableView()
        tv.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tv.allowsMultipleSelection = true
        tv.allowsColumnSelection = false
        tv.headerView = nil
        tv.rowHeight = 22
        tv.intercellSpacing = NSSize(width: 0, height: 1)
        tv.selectionHighlightStyle = .regular
        tv.backgroundColor = .clear
        tv.target = context.coordinator
        tv.doubleAction = #selector(Coordinator.doubleClick(_:))
        tv.setDraggingSourceOperationMask(.copy, forLocal: false)
        tv.registerForDraggedTypes([.fileURL, .init("NSFilenamesPboardType")])

        let nameCol = NSTableColumn(identifier: .init("name"))
        nameCol.title = "Name"
        nameCol.resizingMask = .autoresizingMask
        nameCol.width = 300
        nameCol.minWidth = 100
        tv.addTableColumn(nameCol)

        let sizeCol = NSTableColumn(identifier: .init("size"))
        sizeCol.title = "Size"
        sizeCol.resizingMask = .autoresizingMask
        sizeCol.width = 80
        sizeCol.minWidth = 50
        sizeCol.maxWidth = 120
        tv.addTableColumn(sizeCol)

        let dateCol = NSTableColumn(identifier: .init("date"))
        dateCol.title = "Modified"
        dateCol.resizingMask = .autoresizingMask
        dateCol.width = 150
        dateCol.minWidth = 80
        tv.addTableColumn(dateCol)

        scroll.documentView = tv
        tv.dataSource = context.coordinator
        tv.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTableView else { return }
        context.coordinator.model = model
        tv.reloadData()
        let desired = selectedRowIndexes()
        if tv.selectedRowIndexes != desired {
            context.coordinator.isUpdatingSelection = true
            tv.selectRowIndexes(desired, byExtendingSelection: false)
            context.coordinator.isUpdatingSelection = false
        }
    }

    private func selectedRowIndexes() -> IndexSet {
        var set = IndexSet()
        for (i, item) in model.items.enumerated() {
            if model.selectedItemIDs.contains(item.id) {
                set.insert(model.isRoot ? i : i + 1)
            }
        }
        return set
    }
}

// MARK: - Coordinator

extension FileTableView {
    @MainActor
    final class Coordinator: NSObject {
        var model: FilesBrowserModel
        let onActivate: (FileTableRow) -> Void
        var isUpdatingSelection = false
        let rcloneClient: RcloneClient?
        let transferManager: TransferManager?
        /// Retains active DragPromiseDelegates while their NSFilePromiseProvider is alive.
        /// Uses weak-to-strong map table so entries auto-remove when the provider is deallocated.
        private let promiseDelegates = NSMapTable<NSFilePromiseProvider, DragPromiseDelegate>(
            keyOptions: .weakMemory, valueOptions: .strongMemory
        )

        init(model: FilesBrowserModel, client: RcloneClient?, manager: TransferManager?, onActivate: @escaping (FileTableRow) -> Void) {
            self.model = model
            self.rcloneClient = client
            self.transferManager = manager
            self.onActivate = onActivate
        }

        func tableRow(at row: Int) -> FileTableRow? {
            if model.isRoot {
                guard row < model.items.count else { return nil }
                return .item(model.items[row])
            } else {
                if row == 0 { return .up }
                let idx = row - 1
                guard idx < model.items.count else { return nil }
                return .item(model.items[idx])
            }
        }

        @objc func doubleClick(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard row >= 0, let tr = tableRow(at: row) else { return }
            onActivate(tr)
        }
    }
}

// MARK: - Drag Source (Remo → Finder)

extension FileTableView.Coordinator {
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard case .item(let item) = tableRow(at: row) else { return nil }
        guard let client = rcloneClient else { return nil }
        let fileType = item.isDirectory ? UTType.folder.identifier : UTType.data.identifier
        let delegate = DragPromiseDelegate(
            client: client, item: item, sourcePath: model.currentPath,
            transferManager: transferManager
        )
        let provider = NSFilePromiseProvider(fileType: fileType, delegate: delegate)
        promiseDelegates.setObject(delegate, forKey: provider)
        return provider
    }
}

// MARK: - Drag Destination (Finder → Remo)

extension FileTableView.Coordinator {
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard model.error == nil, !model.isMutating, !model.isLoading else { return [] }
        let pb = info.draggingPasteboard
        guard pb.canReadObject(forClasses: [NSURL.self], options: nil) else { return [] }
        tableView.setDropRow(-1, dropOperation: .on)
        return .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> Bool {
        guard let manager = transferManager else { return false }
        let pb = info.draggingPasteboard
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty else { return false }
        model.upload(urls: urls, using: manager)
        return true
    }
}

// MARK: - File Promise Delegate

/// Fulfils a file promise when Finder drops a remote item onto a local directory.
/// Uses the macOS 15+ async variant of the promise API.
/// Registers with TransferManager so the Activity window shows the transfer.
private final class DragPromiseDelegate: NSObject, NSFilePromiseProviderDelegate {
    let client: RcloneClient
    let item: RemoteItem
    let sourcePath: RemotePath
    weak var transferManager: TransferManager?

    init(client: RcloneClient, item: RemoteItem, sourcePath: RemotePath, transferManager: TransferManager?) {
        self.client = client
        self.item = item
        self.sourcePath = sourcePath
        self.transferManager = transferManager
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        item.name
    }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL) async throws {
        let remote = sourcePath.appending(item.name)
        let args = [item.isDirectory ? "copy" : "copyto", remote.rcloneArgument, url.path]
        // Register in Activity window
        let id = await MainActor.run { [weak tm = transferManager] in
            tm?.registerPromiseDownload(source: remote.rcloneArgument, destination: url.path)
        }
        do {
            let stream = await client.startTransfer(args: args + ["--stats=1s", "--stats-one-line"])
            for try await progress in stream {
                // Check for user-initiated cancellation on each progress tick
                if let id, await MainActor.run(resultType: Bool.self, body: { [weak tm = transferManager] in tm?.isCancelledTransfer(id: id) ?? false }) {
                    throw CancellationError()
                }
                guard let id else { continue }
                await MainActor.run { [weak tm = transferManager] in
                    tm?.updatePromiseProgress(
                        id: id, bytesTransferred: progress.bytesTransferred,
                        totalBytes: progress.totalBytes, speed: progress.speed, eta: progress.eta
                    )
                }
            }
            if let id { await MainActor.run { [weak tm = transferManager] in
                tm?.completePromiseTransfer(id: id, error: nil)
            }}
        } catch {
            if let id { await MainActor.run { [weak tm = transferManager] in
                tm?.completePromiseTransfer(id: id, error: error)
            }}
            throw error
        }
    }
}

// MARK: - NSTableViewDataSource / Delegate

extension FileTableView.Coordinator: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        model.isRoot ? model.items.count : model.items.count + 1
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colId = tableColumn?.identifier.rawValue else { return nil }
        guard let tr = tableRow(at: row) else { return nil }

        switch tr {
        case .up:
            guard colId == "name" else { return nil }
            let cell = tableView.makeView(withIdentifier: .init("UpCell"), owner: nil)
                as? NSTableCellView ?? NSTableCellView()
            cell.identifier = .init("UpCell")
            if cell.imageView == nil {
                let iv = NSImageView(frame: NSRect(x: 4, y: 2, width: 18, height: 18))
                cell.addSubview(iv)
                cell.imageView = iv
            }
            if cell.textField == nil {
                let tf = NSTextField(labelWithString: "")
                tf.frame = NSRect(x: 26, y: 2, width: 200, height: 18)
                tf.font = .systemFont(ofSize: 13)
                tf.cell?.lineBreakMode = .byTruncatingTail
                cell.addSubview(tf)
                cell.textField = tf
            }
            cell.imageView?.image = NSImage(systemSymbolName: "arrow.up.doc", accessibilityDescription: "Parent folder")
            cell.imageView?.contentTintColor = .secondaryLabelColor
            cell.textField?.stringValue = ".."
            cell.textField?.textColor = .secondaryLabelColor
            return cell

        case .item(let item):
            switch colId {
            case "name":
                let cell = tableView.makeView(withIdentifier: .init("ItemCell"), owner: nil)
                    as? NSTableCellView ?? NSTableCellView()
                cell.identifier = .init("ItemCell")
                if cell.imageView == nil {
                    let iv = NSImageView(frame: NSRect(x: 4, y: 2, width: 18, height: 18))
                    cell.addSubview(iv)
                    cell.imageView = iv
                }
                if cell.textField == nil {
                    let tf = NSTextField(labelWithString: "")
                    tf.frame = NSRect(x: 26, y: 2, width: 500, height: 18)
                    tf.font = .systemFont(ofSize: 13)
                    tf.cell?.lineBreakMode = .byTruncatingTail
                    cell.addSubview(tf)
                    cell.textField = tf
                }
                let icon = item.isDirectory ? "folder.fill" : "doc.fill"
                cell.imageView?.image = NSImage(systemSymbolName: icon, accessibilityDescription: item.isDirectory ? "Folder" : "File")
                cell.imageView?.contentTintColor = item.isDirectory ? .systemBlue : .secondaryLabelColor
                cell.textField?.stringValue = item.name
                cell.textField?.textColor = .labelColor
                return cell

            case "size":
                guard !item.isDirectory, let size = item.size else { return nil }
                let cell = tableView.makeView(withIdentifier: .init("SizeCell"), owner: nil)
                    as? NSTextField ?? NSTextField(labelWithString: "")
                cell.identifier = .init("SizeCell")
                cell.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                cell.stringValue = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                cell.textColor = .secondaryLabelColor
                cell.alignment = .right
                return cell

            case "date":
                guard let date = item.modifiedAt else { return nil }
                let cell = tableView.makeView(withIdentifier: .init("DateCell"), owner: nil)
                    as? NSTextField ?? NSTextField(labelWithString: "")
                cell.identifier = .init("DateCell")
                cell.font = .systemFont(ofSize: 12)
                cell.stringValue = date.formatted(date: .abbreviated, time: .shortened)
                cell.textColor = .tertiaryLabelColor
                return cell

            default: return nil
            }
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard let tr = tableRow(at: row) else { return false }
        if case .up = tr { return false }
        return true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingSelection else { return }
        guard let tv = notification.object as? NSTableView else { return }
        var ids = Set<String>()
        for row in tv.selectedRowIndexes {
            if case .item(let item) = tableRow(at: row) { ids.insert(item.id) }
        }
        model.selectedItemIDs = ids
    }
}
