import SwiftUI
@preconcurrency import AppKit
import UniformTypeIdentifiers

// MARK: - Table row

enum FileTableRow: Hashable {
    case up
    case item(RemoteItem)
}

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

    init(onDelete: @escaping () -> Void, onActivate: @escaping (Int) -> Void) {
        self.onDelete = onDelete
        self.onActivate = onActivate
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
}

struct FileTableView: NSViewRepresentable {
    @Bindable var model: FilesBrowserModel
    let onActivate: (FileTableRow) -> Void
    let onDelete: () -> Void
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

        let tv = FilesTable(onDelete: onDelete) { row in
            guard let tableRow = context.coordinator.tableRow(at: row) else { return }
            onActivate(tableRow)
        }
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

        do {
            for try await progress in operation.progress {
                guard let id, let manager else { continue }
                await manager.updatePromiseProgress(
                    id: id, bytesTransferred: progress.bytesTransferred,
                    totalBytes: progress.totalBytes, speed: progress.speed, eta: progress.eta
                )
            }
            if let id, let manager { await manager.completePromiseTransfer(id: id, error: nil) }
        } catch {
            if let id, let manager { await manager.completePromiseTransfer(id: id, error: error) }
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
            let cell = makeNameCell(tableView, "UpCell")
            cell.imageView?.image = NSImage(systemSymbolName: "arrow.up.doc", accessibilityDescription: "Parent folder")
            cell.imageView?.contentTintColor = .secondaryLabelColor
            cell.textField?.stringValue = ".."
            cell.textField?.textColor = .secondaryLabelColor
            return cell

        case .item(let item):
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
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard let tr = tableRow(at: row) else { return false }
        return tr != .up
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
