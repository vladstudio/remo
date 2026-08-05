import SwiftUI

struct ItemInspector: View {
    let items: [RemoteItem]
    let location: RemoteLocation?
    let onCopyPaths: () -> Void
    let onDownload: () -> Void
    let onOpen: (RemoteItem) -> Void
    let onPreview: (RemoteItem) -> Void
    let onReveal: (RemoteItem) -> Void
    let onOpenWith: (RemoteItem) -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Inspector")
                .font(.headline)

            if items.isEmpty {
                ContentUnavailableView("No Selection", systemImage: "cursorarrow.rays")
            } else if items.count == 1, let item = items.first {
                singleItem(item)
            } else {
                multiSelection
            }

            Spacer()
        }
        .padding(16)
        .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
    }

    private func singleItem(_ item: RemoteItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Path") {
                Text(path(for: item))
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            LabeledContent("Type", value: item.isDirectory ? "Folder" : "File")
            LabeledContent("Size", value: item.isDirectory || item.size < 0 ? "—" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
            LabeledContent("Modified", value: item.modTime.map(Self.dateFormatter.string) ?? "—")
            actions(for: item)
        }
    }

    private var multiSelection: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Items", value: "\(items.count)")
            LabeledContent("Known Size", value: knownSize)
            Divider()
            ForEach(items) { item in
                Label(item.name, systemImage: item.systemImage)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxHeight: 180, alignment: .top)
            actions()
        }
    }

    private func actions(for item: RemoteItem? = nil) -> some View {
        VStack(spacing: 8) {
            Button("Copy Paths", systemImage: "doc.on.doc", action: onCopyPaths)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Download…", systemImage: "square.and.arrow.down", action: onDownload)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let item, !item.isDirectory {
                Button("Download & Open", systemImage: "arrow.up.forward.square") { onOpen(item) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Quick Look", systemImage: "eye") { onPreview(item) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Reveal in Finder", systemImage: "magnifyingglass") { onReveal(item) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Open With…", systemImage: "app.badge") { onOpenWith(item) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Delete…", systemImage: "trash", role: .destructive, action: onDelete)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless)
    }

    private var knownSize: String {
        let sizes = items.compactMap { $0.size >= 0 ? $0.size : nil }
        guard !sizes.isEmpty else { return "—" }
        return ByteCountFormatter.string(fromByteCount: sizes.reduce(0, +), countStyle: .file)
    }

    private func path(for item: RemoteItem) -> String {
        location?.appending(item.name).displayPath ?? item.name
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
