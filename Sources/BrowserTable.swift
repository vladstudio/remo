import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct BrowserTable: NSViewRepresentable {
    let items: [RemoteItem]
    @Binding var selection: Set<RemoteItem.ID>
    let location: RemoteLocation?
    let transfers: TransferManager
    let onOpen: (RemoteItem) -> Void
    let onPreview: (RemoteItem) -> Void
    let onReveal: (RemoteItem) -> Void
    let onOpenWith: (RemoteItem) -> Void
    let onUpload: ([URL]) -> Void
    let onDownload: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let onCopyPaths: () -> Void
    let onNewFolder: () -> Void
    let sortKey: RemoteSortKey
    let sortAscending: Bool
    let onSort: (RemoteSortKey, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = DropTableView()
        table.setAccessibilityLabel("Remote files")
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.rowHeight = 24
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openSelection)
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.menu = context.coordinator.makeMenu()

        let name = NSTableColumn(identifier: .name)
        name.title = "Name"
        name.minWidth = 180
        name.width = savedWidth(for: .name, default: 220)
        name.sortDescriptorPrototype = NSSortDescriptor(key: RemoteSortKey.name.rawValue, ascending: true)
        table.addTableColumn(name)

        let size = NSTableColumn(identifier: .size)
        size.title = "Size"
        size.headerCell.alignment = .right
        size.minWidth = 80
        size.maxWidth = 130
        size.width = savedWidth(for: .size, default: 100)
        size.sortDescriptorPrototype = NSSortDescriptor(key: RemoteSortKey.size.rawValue, ascending: true)
        table.addTableColumn(size)

        let modified = NSTableColumn(identifier: .modified)
        modified.title = "Modified"
        modified.minWidth = 150
        modified.width = savedWidth(for: .modified, default: 180)
        modified.sortDescriptorPrototype = NSSortDescriptor(key: RemoteSortKey.modified.rawValue, ascending: true)
        table.addTableColumn(modified)
        table.sortDescriptors = [NSSortDescriptor(key: sortKey.rawValue, ascending: sortAscending)]

        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let table = scrollView.documentView as? NSTableView else { return }
        context.coordinator.parent = self
        context.coordinator.promiseDelegates.removeAll { $0.done }
        let sortDescriptor = NSSortDescriptor(key: sortKey.rawValue, ascending: sortAscending)
        if table.sortDescriptors.first?.key != sortDescriptor.key || table.sortDescriptors.first?.ascending != sortDescriptor.ascending {
            table.sortDescriptors = [sortDescriptor]
        }
        if context.coordinator.items != items {
            context.coordinator.items = items
            table.reloadData()
        }

        let indexes = IndexSet(items.indices.filter { selection.contains(items[$0].id) })
        context.coordinator.selectedIDs = selection
        if table.selectedRowIndexes != indexes {
            table.selectRowIndexes(indexes, byExtendingSelection: false)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var parent: BrowserTable
        var items: [RemoteItem]
        var selectedIDs: Set<RemoteItem.ID>
        fileprivate var promiseDelegates: [FilePromiseDelegate] = []

        init(_ parent: BrowserTable) {
            self.parent = parent
            items = parent.items
            selectedIDs = parent.selection
        }

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard items.indices.contains(row), let tableColumn else { return nil }
            let item = items[row]
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? NSTableCellView
                ?? makeCell(for: tableColumn.identifier)

            switch tableColumn.identifier {
            case .name:
                cell.textField?.setAccessibilityLabel("Name")
                cell.textField?.stringValue = item.name
                cell.imageView?.image = NSImage(systemSymbolName: item.systemImage, accessibilityDescription: nil)
                cell.imageView?.contentTintColor = item.isDirectory ? .controlAccentColor : .secondaryLabelColor
            case .size:
                cell.textField?.setAccessibilityLabel("Size")
                cell.textField?.stringValue = item.isDirectory || item.size < 0
                    ? "—"
                    : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
            case .modified:
                cell.textField?.setAccessibilityLabel("Modified")
                cell.textField?.stringValue = item.modTime.map { Self.dateFormatter.string(from: $0) } ?? "—"
            default:
                break
            }
            return cell
        }

        private func makeCell(for identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier

            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingMiddle
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text

            if identifier == .name {
                let image = NSImageView()
                image.symbolConfiguration = .init(pointSize: 14, weight: .regular)
                image.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(image)
                cell.imageView = image
                NSLayoutConstraint.activate([
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    image.widthAnchor.constraint(equalToConstant: 18),
                    image.heightAnchor.constraint(equalToConstant: 18),
                    text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                    text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                    text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            } else {
                text.alignment = identifier == .size ? .right : .left
                NSLayoutConstraint.activate([
                    text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                    text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                    text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            }
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard let table = notification.object as? NSTableView else { return }
            let selected = Set(table.selectedRowIndexes.compactMap { index in
                items.indices.contains(index) ? items[index].id : nil
            })
            selectedIDs = selected
            DispatchQueue.main.async { self.parent.selection = selected }
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard items.indices.contains(row), let location = parent.location else { return nil }
            let item = items[row]
            let delegate = FilePromiseDelegate(
                item: item,
                location: location,
                transfers: parent.transfers
            )
            promiseDelegates.append(delegate)
            let type = item.isDirectory
                ? UTType.folder
                : (UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data)
            return NSFilePromiseProvider(fileType: type.identifier, delegate: delegate)
        }

        func tableView(
            _ tableView: NSTableView,
            validateDrop info: NSDraggingInfo,
            proposedRow row: Int,
            proposedDropOperation dropOperation: NSTableView.DropOperation
        ) -> NSDragOperation {
            tableView.setDropRow(-1, dropOperation: .on)
            return info.draggingPasteboard.canReadObject(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) ? .copy : []
        }

        func tableView(
            _ tableView: NSTableView,
            acceptDrop info: NSDraggingInfo,
            row: Int,
            dropOperation: NSTableView.DropOperation
        ) -> Bool {
            guard let urls = info.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL], !urls.isEmpty else { return false }
            parent.onUpload(urls)
            return true
        }

        func makeMenu() -> NSMenu {
            let menu = NSMenu()
            menu.delegate = self
            menu.addItem(withTitle: "Open", action: #selector(openSelection), keyEquivalent: "")
            menu.addItem(withTitle: "Quick Look", action: #selector(previewSelection), keyEquivalent: "")
            menu.addItem(withTitle: "Reveal in Finder", action: #selector(revealSelection), keyEquivalent: "")
            menu.addItem(withTitle: "Open With…", action: #selector(openWithSelection), keyEquivalent: "")
            menu.addItem(withTitle: "Download…", action: #selector(downloadSelection), keyEquivalent: "")
            menu.addItem(withTitle: "Copy Paths", action: #selector(copyPaths), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Rename…", action: #selector(renameSelection), keyEquivalent: "")
            menu.addItem(withTitle: "New Folder…", action: #selector(newFolder), keyEquivalent: "")
            menu.addItem(withTitle: "Delete…", action: #selector(deleteSelection), keyEquivalent: "")
            for item in menu.items { item.target = self }
            return menu
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            let count = selectedIDs.count
            menu.item(withTitle: "Open")?.isEnabled = count == 1
            menu.item(withTitle: "Quick Look")?.isEnabled = count == 1 && selectedItem?.isDirectory == false
            menu.item(withTitle: "Reveal in Finder")?.isEnabled = count == 1 && selectedItem?.isDirectory == false
            menu.item(withTitle: "Open With…")?.isEnabled = count == 1 && selectedItem?.isDirectory == false
            menu.item(withTitle: "Download…")?.isEnabled = count > 0
            menu.item(withTitle: "Copy Paths")?.isEnabled = count > 0
            menu.item(withTitle: "Rename…")?.isEnabled = count == 1
            menu.item(withTitle: "Delete…")?.isEnabled = count > 0
        }

        @objc func openSelection() {
            guard let item = selectedItem else { return }
            parent.onOpen(item)
        }

        @objc private func previewSelection() {
            guard let item = selectedItem, !item.isDirectory else { return }
            parent.onPreview(item)
        }

        @objc private func revealSelection() {
            guard let item = selectedItem, !item.isDirectory else { return }
            parent.onReveal(item)
        }

        @objc private func openWithSelection() {
            guard let item = selectedItem, !item.isDirectory else { return }
            parent.onOpenWith(item)
        }

        @objc private func downloadSelection() { syncSelection(); parent.onDownload() }
        @objc private func copyPaths() { syncSelection(); parent.onCopyPaths() }
        @objc private func renameSelection() { syncSelection(); parent.onRename() }
        @objc private func deleteSelection() { syncSelection(); parent.onDelete() }
        @objc private func newFolder() { parent.onNewFolder() }

        private func syncSelection() {
            parent.selection = selectedIDs
        }

        private var selectedItem: RemoteItem? {
            guard selectedIDs.count == 1, let id = selectedIDs.first else { return nil }
            return items.first { $0.id == id }
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn else { return }
            UserDefaults.standard.set(column.width, forKey: "remo.columnWidth.\(column.identifier.rawValue)")
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key.flatMap(RemoteSortKey.init(rawValue:)) else { return }
            parent.onSort(key, descriptor.ascending)
        }

        private static let dateFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter
        }()
    }
}

private func savedWidth(for key: RemoteSortKey, default value: CGFloat) -> CGFloat {
    let stored = UserDefaults.standard.double(forKey: "remo.columnWidth.\(key.rawValue)")
    return stored > 0 ? stored : value
}

@MainActor
private final class DropTableView: NSTableView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return super.menu(for: event)
    }
}

private final class FilePromiseDelegate: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    let item: RemoteItem
    let location: RemoteLocation
    let transfers: TransferManager
    fileprivate var done = false

    init(item: RemoteItem, location: RemoteLocation, transfers: TransferManager) {
        self.item = item
        self.location = location
        self.transfers = transfers
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        item.name
    }

    func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let completion = SendableCallback(completionHandler)
        DispatchQueue.main.async {
            self.transfers.download(self.item, from: self.location, to: url) { error in
                self.done = true
                completion.value(error)
            }
        }
    }
}

private final class SendableCallback: @unchecked Sendable {
    let value: (Error?) -> Void

    init(_ value: @escaping (Error?) -> Void) {
        self.value = value
    }
}

private extension NSUserInterfaceItemIdentifier {
    static let name = NSUserInterfaceItemIdentifier("name")
    static let size = NSUserInterfaceItemIdentifier("size")
    static let modified = NSUserInterfaceItemIdentifier("modified")
}
