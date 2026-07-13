import SwiftUI

struct ConnectionsView: View {
    @Environment(AppModel.self) private var appModel
    @State private var model = ConnectionsModel()
    @State private var selectedRemote: String?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch appModel.rclone {
            case .checking:
                VStack(spacing: 12) {
                    ProgressView(); Text("Checking for rclone…").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable(let error):
                rcloneUnavailable(error)
            case .ready:
                content
            }
        }
        .task(id: appModel.rcloneClientExecutable) {
            guard case .ready(let client) = appModel.rclone else { return }
            await model.load(client: client)
        }
    }

    private func rcloneUnavailable(_ error: RcloneError) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
            Text("Remo requires rclone").font(.title2).bold()
            Text(error.localizedDescription).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { Task { await appModel.initialize() } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("r", modifiers: .command)
        }.padding(32).frame(maxWidth: .infinity, minHeight: 200)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            VStack(spacing: 12) {
                ProgressView(); Text("Loading remotes…").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 200)
        case .empty:
            VStack(spacing: 16) {
                Image(systemName: "externaldrive.badge.questionmark").font(.largeTitle).foregroundStyle(.secondary)
                Text("No remotes configured").font(.title3).bold()
                Text("Run `rclone config` in Terminal to add a remote, then refresh.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Refresh") { Task { await reload() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("r", modifiers: .command)
            }.padding(32).frame(maxWidth: .infinity, minHeight: 200)
        case .error(let msg):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle").font(.largeTitle).foregroundStyle(.red)
                Text("Failed to load remotes").font(.title3).bold()
                Text(msg).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button("Retry") { Task { await reload() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("r", modifiers: .command)
            }.padding(32).frame(maxWidth: .infinity, minHeight: 200)
        case .loaded(let remotes):
            remoteList(remotes)
        }
    }

    private func remoteList(_ remotes: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(remotes, id: \.self) { name in
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive.fill").foregroundStyle(.tint)
                    Text(name)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { selectedRemote = name }
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded { connect(name) }
                )
                .background(
                    name == selectedRemote
                        ? Color.accentColor.opacity(0.2)
                        : Color.clear
                )
                Divider().opacity(0.3)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .top)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Connect", action: connectSelected)
                    .disabled(selectedRemote == nil)
                    .keyboardShortcut(.defaultAction)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await reload() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
    }

    private func reload() async {
        guard case .ready(let client) = appModel.rclone else { return }
        await model.load(client: client)
    }

    private func connectSelected() {
        guard let name = selectedRemote else { return }
        connect(name)
    }

    private func connect(_ name: String) {
        openWindow(value: name)
        dismiss()
    }
}
