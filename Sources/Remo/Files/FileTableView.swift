import SwiftUI
@preconcurrency import AppKit
import UniformTypeIdentifiers

/// Compact byte formatter: 123B, 123Kb, 1.23Mb, 123Mb, 1.23Gb
private func fmtSize(_ bytes: Int64) -> String {
    let units = ["B", "Kb", "Mb", "Gb", "Tb"]
    var v = Double(bytes), u = 0
    while abs(v) >= 1000 && u < units.count - 1 { v /= 1000; u += 1 }
    if u == 0 { return "\(bytes)B" }
    let s = v >= 100 ? "\(Int(v))" : v >= 10
        ? String(format: "%.1f", v).replacingOccurrences(of: "\\.0$", with: "", options: .regularExpression)
        : String(format: "%.2f", v).replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
    return "\(s)\(units[u])"
}

/// Dequeues or creates an NSTableCellView with image (18x18) + text field, ready to fill.
@MainActor private func makeNameCell(_ tv: NSTableView, _ id: String) -> NSTableCellView {
    let cell = tv.makeView(withIdentifier: .init(id), owner: nil) as? NSTableCellView ?? NSTableCellView()
    cell.identifier = .init(id)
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
    return cell
}

/// Dequeues or creates an NSTableCellView with just a text field (for size/date columns).
@MainActor private func makeFieldCell(_ tv: NSTableView, _ id: String, width: CGFloat = 72) -> NSTableCellView {
    let cell = tv.makeView(withIdentifier: .init(id), owner: nil) as? NSTableCellView ?? NSTableCellView()
    cell.identifier = .init(id)
    if cell.textField == nil {
        let tf = NSTextField(labelWithString: "")
        tf.frame = NSRect(x: 4, y: 2, width: width, height: 18)
        tf.autoresizingMask = [.minXMargin, .maxXMargin]
        cell.addSubview(tf)
        cell.textField = tf
    }
    return cell
}

// MARK: - NSViewRepresentable

private final class FilesTable: NSTableView {
    private static let hideDateBelow: CGFloat = 500
    private static let hideSizeBelow: CGFloat = 340

    let onDelete: () -> Void
    let onActivate: (Int) -> Void
    let onRename: (RemoteItem) -> Void
    let onDownload: (RemoteItem) -> Void
    let onOpenIn: (RemoteItem) -> Void
    var itemAtRow: ((Int) -> RemoteItem?)?

    init(onDelete: @escaping () -> Void, onActivate: @escaping (Int) -> Void,
         onRename: @escaping (RemoteItem) -> Void,
         onDownload: @escaping (RemoteItem) -> Void,
         onOpenIn: @escaping (RemoteItem) -> Void) {
        self.onDelete = onDelete
        self.onActivate = onActivate
        self.onRename = onRename
        self.onDownload = onDownload
        self.onOpenIn = onOpenIn
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        guard let clipView = enclosingScrollView?.contentView,
              let sizeColumn = tableColumn(withIdentifier: .init("size")),
              let dateColumn = tableColumn(withIdentifier: .init("date")) else { return }
        let width = clipView.bounds.width
        let hideSize = width < Self.hideSizeBelow
        let hideDate = width < Self.hideDateBelow
        if sizeColumn.isHidden != hideSize { sizeColumn.isHidden = hideSize }
        if dateColumn.isHidden != hideDate { dateColumn.isHidden = hideDate }
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else { return }
        switch event.keyCode {
        case 51, 117: // Delete / Forward Delete
            onDelete()
        case 36, 76: // Return / keypad Enter
            guard selectedRow >= 0 else { return }
            onActivate(selectedRow)
        default:
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        guard row >= 0, let item = itemAtRow?(row) else { return nil }
        selectRowIndexes([row], byExtendingSelection: false)

        let menu = NSMenu()

        if !item.isDirectory {
            let appName = Self.defaultAppName(for: item.name) ?? "Default App"
            let openItem = NSMenuItem(title: "Open in \(appName)", action: #selector(openInAction(_:)), keyEquivalent: "")
            openItem.target = self
            openItem.representedObject = item
            menu.addItem(openItem)
        }

        let renameItem = NSMenuItem(title: "Rename", action: #selector(renameAction(_:)), keyEquivalent: "")
        renameItem.target = self
        renameItem.representedObject = item
        menu.addItem(renameItem)

        menu.addItem(.separator())

        let downloadItem = NSMenuItem(title: "Download", action: #selector(downloadAction(_:)), keyEquivalent: "")
        downloadItem.target = self
        downloadItem.representedObject = item
        menu.addItem(downloadItem)

        let deleteItem = NSMenuItem(title: "Delete", action: #selector(deleteAction(_:)), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.representedObject = item
        menu.addItem(deleteItem)

        return menu
    }

    @objc private func openInAction(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? RemoteItem else { return }
        onOpenIn(item)
    }

    @objc private func renameAction(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? RemoteItem else { return }
        onRename(item)
    }

    @objc private func downloadAction(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? RemoteItem else { return }
        onDownload(item)
    }

    @objc private func deleteAction(_ sender: NSMenuItem) {
        onDelete()
    }

    private static func defaultAppName(for filename: String) -> String? {
        guard let utType = UTType(filenameExtension: (filename as NSString).pathExtension) else { return nil }
        guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: utType) else { return nil }
        return (try? appURL.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
    }
}

struct FileTableView: NSViewRepresentable {
    @Bindable var model: FilesBrowserModel
    let onActivate: (RemoteItem) -> Void
    let onDelete: () -> Void
    let onRename: (RemoteItem) -> Void
    let onDownload: (RemoteItem) -> Void
    let onOpenIn: (RemoteItem) -> Void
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

        let tv = FilesTable(onDelete: onDelete, onActivate: { row in
            guard let item = context.coordinator.item(at: row) else { return }
            onActivate(item)
        }, onRename: onRename, onDownload: onDownload, onOpenIn: onOpenIn)
        tv.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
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
        sizeCol.resizingMask = []
        sizeCol.width = 84
        sizeCol.minWidth = 84
        sizeCol.maxWidth = 84
        tv.addTableColumn(sizeCol)

        let dateCol = NSTableColumn(identifier: .init("date"))
        dateCol.title = "Modified"
        dateCol.resizingMask = []
        dateCol.width = 160
        dateCol.minWidth = 160
        dateCol.maxWidth = 160
        tv.addTableColumn(dateCol)

        scroll.documentView = tv
        tv.dataSource = context.coordinator
        tv.delegate = context.coordinator
        tv.itemAtRow = { [coordinator = context.coordinator] in coordinator.item(at: $0) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTableView else { return }
        context.coordinator.model = model
        tv.isEnabled = !model.isLoading
        tv.alphaValue = model.isLoading ? 0.5 : 1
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
        for (i, item) in model.filteredItems.enumerated() where model.selectedItemIDs.contains(item.id) {
            set.insert(i)
        }
        return set
    }
}

// MARK: - Coordinator

extension FileTableView {
    @MainActor
    final class Coordinator: NSObject {
        var model: FilesBrowserModel
        let onActivate: (RemoteItem) -> Void
        var isUpdatingSelection = false
        let rcloneClient: RcloneClient?
        let transferManager: TransferManager?
        /// Retains active DragPromiseDelegates while their NSFilePromiseProvider is alive.
        /// Uses weak-to-strong map table so entries auto-remove when the provider is deallocated.
        private let promiseDelegates = NSMapTable<NSFilePromiseProvider, DragPromiseDelegate>(
            keyOptions: .weakMemory, valueOptions: .strongMemory
        )

        init(model: FilesBrowserModel, client: RcloneClient?, manager: TransferManager?, onActivate: @escaping (RemoteItem) -> Void) {
            self.model = model
            self.rcloneClient = client
            self.transferManager = manager
            self.onActivate = onActivate
        }

        func item(at row: Int) -> RemoteItem? {
            guard row >= 0, row < model.filteredItems.count else { return nil }
            return model.filteredItems[row]
        }

        @objc func doubleClick(_ sender: NSTableView) {
            guard !model.isLoading, let item = item(at: sender.clickedRow) else { return }
            onActivate(item)
        }
    }
}

// MARK: - Drag Source (Remo → Finder)

extension FileTableView.Coordinator {
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard !model.isLoading, let item = item(at: row) else { return nil }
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

    func filePromiseProvider(_: NSFilePromiseProvider, fileNameForType: String) -> String { item.name }

    nonisolated func filePromiseProvider(_: NSFilePromiseProvider, writePromiseTo url: URL) async throws {
        let remote = sourcePath.appending(item.name)
        let args = [item.isDirectory ? "copy" : "copyto", remote.rcloneArgument, url.path]
        let manager = transferManager
        let id = await MainActor.run {
            manager?.registerPromiseDownload(source: remote.rcloneArgument, destination: url.path)
        }

        if let id, let manager {
            let canStart = await manager.beginPromiseTransfer(id: id)
            guard canStart else {
                await manager.completePromiseTransfer(id: id, error: CancellationError())
                throw CancellationError()
            }
        }

        guard !Task.isCancelled else {
            if let id, let manager { await manager.completePromiseTransfer(id: id, error: CancellationError()) }
            throw CancellationError()
        }

        let operation = await client.startTransfer(args: args)
        if let id, let manager {
            await manager.setPromiseCanceller(id: id, operation.cancel)
        }

        let outputTask = Task {
            for await chunk in operation.output {
                if let id, let manager { await manager.updatePromiseOutput(id: id, chunk: chunk) }
            }
        }
        do {
            for try await progress in operation.progress {
                guard let id, let manager else { continue }
                await manager.updatePromiseProgress(
                    id: id, bytesTransferred: progress.bytesTransferred,
                    totalBytes: progress.totalBytes, speed: progress.speed, eta: progress.eta
                )
            }
            await outputTask.value
            if let id, let manager { await manager.completePromiseTransfer(id: id, error: nil) }
        } catch {
            await outputTask.value
            if let id, let manager { await manager.completePromiseTransfer(id: id, error: error) }
            throw error
        }
    }
}

// MARK: - NSTableViewDataSource / Delegate

extension FileTableView.Coordinator: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        model.filteredItems.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colId = tableColumn?.identifier.rawValue, let item = item(at: row) else { return nil }

        switch colId {
        case "name":
            let cell = makeNameCell(tableView, "ItemCell")
            let icon = item.isDirectory ? "folder.fill" : "doc.fill"
            cell.imageView?.image = NSImage(systemSymbolName: icon, accessibilityDescription: item.isDirectory ? "Folder" : "File")
            cell.imageView?.contentTintColor = item.isDirectory ? .systemBlue : .secondaryLabelColor
            cell.textField?.stringValue = item.name
            cell.textField?.textColor = .labelColor
            return cell

        case "size":
            guard !item.isDirectory, let size = item.size else { return nil }
            let cell = makeFieldCell(tableView, "SizeCell")
            cell.textField?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            cell.textField?.stringValue = fmtSize(size)
            cell.textField?.textColor = .secondaryLabelColor
            cell.textField?.alignment = .right
            return cell

        case "date":
            guard let date = item.modifiedAt else { return nil }
            let cell = makeFieldCell(tableView, "DateCell", width: 142)
            cell.textField?.font = .systemFont(ofSize: 12)
            cell.textField?.stringValue = date.formatted(date: .abbreviated, time: .shortened)
            cell.textField?.textColor = .tertiaryLabelColor
            cell.textField?.alignment = .right
            return cell

        default: return nil
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        item(at: row) != nil
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingSelection else { return }
        guard let tv = notification.object as? NSTableView else { return }
        model.selectedItemIDs = Set(tv.selectedRowIndexes.compactMap { item(at: $0)?.id })
    }
}
