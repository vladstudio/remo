import SwiftUI

struct FilesWindowView: View {
    let remoteName: String
    @Environment(AppModel.self) private var appModel
    @State private var model: FilesBrowserModel?

    var body: some View {
        Group {
            if let model {
                VStack(spacing: 0) { toolbar(model); Divider(); fileList(model) }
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
    }

    private func toolbar(_ m: FilesBrowserModel) -> some View {
        HStack(spacing: 4) {
            Button("Back", systemImage: "chevron.left") { m.goBack() }.disabled(!m.canGoBack).help("Back")
            Button("Forward", systemImage: "chevron.right") { m.goForward() }.disabled(!m.canGoForward).help("Forward")
            Button("Up", systemImage: "arrow.up.doc") { m.goUp() }.disabled(m.isRoot).help("Parent folder")
            Divider().frame(height: 20)
            Text(m.isRoot ? m.currentPath.remoteName : m.currentPath.components.last!)
                .font(.subheadline).lineLimit(1).truncationMode(.middle)
                .help(m.currentPath.rcloneArgument).frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            if m.isLoading { ProgressView().scaleEffect(0.7).controlSize(.small) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6).background(.regularMaterial)
    }

    @ViewBuilder
    private func fileList(_ m: FilesBrowserModel) -> some View {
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
            List {
                if !m.isRoot {
                    Button { m.goUp() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.up.doc").foregroundStyle(.secondary)
                            Text("↑  ..").foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain).listRowBackground(Color.clear)
                }
                ForEach(m.items) { item in
                    Button {
                        if item.isDirectory { m.navigateInto(item) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                                .foregroundStyle(item.isDirectory ? .blue : .secondary)
                            Text(item.name).lineLimit(1)
                            Spacer()
                            if !item.isDirectory, let size = item.size {
                                Text(formattedSize(size)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            if let date = item.modifiedAt {
                                Text(date, style: .date).foregroundStyle(.tertiary).frame(width: 80, alignment: .trailing)
                            }
                        }.padding(.vertical, 1)
                    }.buttonStyle(.plain)
                }
            }.listStyle(.plain).alternatingRowBackgrounds()
        }
    }
}

private func formattedSize(_ bytes: Int64) -> String {
    let f = ByteCountFormatter(); f.countStyle = .file
    return f.string(fromByteCount: bytes)
}
