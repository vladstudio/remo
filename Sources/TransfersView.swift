import AppKit
import SwiftUI

@MainActor
struct TransfersView: View {
    @ObservedObject var manager: TransferManager
    @State private var filter: TransferFilter = .active
    @State private var selection: UUID?
    @State private var cacheUsage: Int64 = 0

    private var visibleTransfers: [TransferRecord] {
        manager.transfers.filter { $0.status.filter == filter }.reversed()
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Filter", selection: $filter) {
                ForEach(TransferFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .padding(12)

            NavigationSplitView {
                List(visibleTransfers, selection: $selection) { transfer in
                    TransferCenterRow(transfer: transfer, manager: manager)
                        .tag(transfer.id)
                }
                .overlay {
                    if visibleTransfers.isEmpty {
                        ContentUnavailableView("No \(filter.title.lowercased()) transfers", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .navigationSplitViewColumnWidth(min: 260, ideal: 320)
            } detail: {
                if let id = selection, let transfer = manager.transfers.first(where: { $0.id == id }) {
                    TransferCenterDetail(transfer: transfer, manager: manager)
                } else {
                    ContentUnavailableView("Select a Transfer", systemImage: "doc.text.magnifyingglass")
                }
            }

            Divider()
            HStack(spacing: 12) {
                Label("Cache \(TransferFormat.bytes(cacheUsage)) / \(TransferFormat.bytes(DownloadCache.limitBytes))", systemImage: "internaldrive")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Clear Cache") {
                    DownloadCache.clear()
                    cacheUsage = DownloadCache.usageBytes
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("Retry All Failed") { manager.retryAllFailed() }
                    .disabled(!manager.transfers.contains { if case .failed = $0.status { true } else { false } })
                Button("Clear History", role: .destructive) { manager.clearFinished() }
                    .disabled(!manager.transfers.contains(where: \.status.isTerminal))
            }
            .padding(10)
        }
        .frame(minWidth: 640, minHeight: 400)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Settings…", systemImage: "gear") {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }
            }
        }
        .onAppear { cacheUsage = DownloadCache.usageBytes }
    }
}

private struct TransferCenterRow: View {
    @ObservedObject var transfer: TransferRecord
    let manager: TransferManager

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: transfer.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                    .foregroundStyle(color)
                Text(transfer.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                action
            }
            HStack {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let bytes = transfer.bytes { Text(TransferFormat.bytes(bytes)).font(.caption).foregroundStyle(.secondary) }
            }
            if case .running = transfer.status {
                ProgressView(value: transfer.progress)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var action: some View {
        switch transfer.status {
        case .queued, .running:
            Button { manager.cancel(transfer) } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Cancel transfer")
                .help("Cancel")
        case .failed:
            Button { manager.retry(transfer) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Retry transfer")
                .help("Retry")
        default:
            EmptyView()
        }
    }

    private var color: Color {
        switch transfer.status {
        case .completed: .green
        case .failed: .red
        case .cancelled: .secondary
        default: .accentColor
        }
    }

    private var statusText: String {
        switch transfer.status {
        case .queued: "Queued"
        case .running: "Transferring"
        case .completed: "Completed"
        case .cancelled: "Cancelled"
        case .failed(let reason): reason
        }
    }
}

private struct TransferCenterDetail: View {
    @ObservedObject var transfer: TransferRecord
    let manager: TransferManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(transfer.title, systemImage: transfer.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                    .font(.headline)
                Spacer()
                if case .failed = transfer.status {
                    Button("Retry") { manager.retry(transfer) }
                }
                if transfer.status == .completed, let url = transfer.localDestinationURL {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Open") { NSWorkspace.shared.open(url) }
                }
            }
            if let reason = failureReason {
                Text(reason).foregroundStyle(.red)
            }
            if case .running = transfer.status {
                ProgressView(value: transfer.progress)
            }
            ScrollView {
                Text(transfer.log.isEmpty ? "(no output)" : transfer.log)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(16)
    }

    private var failureReason: String? {
        if case .failed(let reason) = transfer.status { return reason }
        return nil
    }
}

struct TransferSettingsView: View {
    @AppStorage(RcloneSettings.executableKey) private var executablePath = ""
    @AppStorage(RcloneSettings.configKey) private var configPath = ""
    @AppStorage(TransferSettings.concurrencyKey) private var concurrency = 1
    @AppStorage("conflictPolicy") private var conflictPolicy = ConflictPolicy.ask.rawValue
    @AppStorage(TransferSettings.notificationsKey) private var notifications = false
    @AppStorage(TransferSettings.retentionKey) private var retentionDays = TransferSettings.defaultRetentionDays
    @AppStorage("remo.cacheLimitBytes") private var cacheLimit = Double(DownloadCache.defaultLimit)
    @State private var cacheUsage: Int64 = 0

    var body: some View {
        Form {
            Section("rclone") {
                pathRow("Executable", path: $executablePath, prompt: "Choose rclone") {
                    chooseFile { executablePath = $0.path }
                }
                pathRow("Config file", path: $configPath, prompt: "Choose config") {
                    chooseFile { configPath = $0.path }
                }
                HStack {
                    Button("Use Automatic Executable") { executablePath = "" }
                    Button("Use Default Config") { configPath = "" }
                }
                Text("Changes apply to new operations. Use Refresh Remotes in the browser to reload the remote list.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Transfers") {
                Stepper(value: $concurrency, in: 1...8) {
                    LabeledContent("Concurrent transfers", value: concurrency == 1 ? "1 (safe default)" : "\(concurrency)")
                }
                Picker("Conflict policy", selection: $conflictPolicy) {
                    ForEach(ConflictPolicy.allCases, id: \.rawValue) { policy in
                        Text(policy.displayName).tag(policy.rawValue)
                    }
                }
                Toggle("Completion notifications", isOn: $notifications)
                Picker("History retention", selection: $retentionDays) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("Keep indefinitely").tag(-1)
                }
                Text("Completed, failed, and cancelled transfers older than this are removed on the next launch.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Download cache") {
                LabeledContent("Location", value: DownloadCache.directoryURL.path)
                    .textSelection(.enabled)
                LabeledContent("Used", value: TransferFormat.bytes(cacheUsage))
                HStack {
                    Text("Limit")
                    Slider(value: $cacheLimit, in: 100 * 1024 * 1024...20 * 1024 * 1024 * 1024, step: 100 * 1024 * 1024)
                    Text(TransferFormat.bytes(Int64(cacheLimit)))
                        .monospacedDigit()
                        .frame(width: 75, alignment: .trailing)
                }
                Button("Clean Up Cache") {
                    DownloadCache.cleanup()
                    cacheUsage = DownloadCache.usageBytes
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .padding()
        .onAppear { cacheUsage = DownloadCache.usageBytes }
    }

    private func pathRow(_ title: String, path: Binding<String>, prompt: String, choose: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            TextField(prompt, text: path)
                .textFieldStyle(.roundedBorder)
                .truncationMode(.middle)
            Button("Choose…", action: choose)
        }
    }

    private func chooseFile(_ completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { response in
            if response == .OK, let url = panel.url { completion(url) }
        }
    }
}
