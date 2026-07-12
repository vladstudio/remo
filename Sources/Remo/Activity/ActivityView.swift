import SwiftUI

struct ActivityView: View {
    @Environment(\.transferManager) private var transferManager
    @State private var selectedTransferIDs = Set<UUID>()
    @State private var outputTransferID: UUID?

    var body: some View {
        Group {
            if let tm = transferManager {
                if tm.transfers.isEmpty {
                    emptyState
                } else {
                    List(selection: $selectedTransferIDs) {
                        ForEach(tm.transfers) { transfer in
                            TransferRowView(transfer: transfer)
                                .tag(transfer.id)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if transfer.state == .queued || transfer.state == .running {
                                        Button("Cancel", role: .destructive) { tm.cancel(id: transfer.id) }
                                    }
                                    Button("Remove", role: .destructive) { tm.remove(id: transfer.id) }
                                }
                        }
                    }
                    .listStyle(.plain)
                }
            } else {
                emptyState
            }
        }
        .windowTitle("Activity")
        .sheet(isPresented: Binding(
            get: { outputTransferID != nil },
            set: { if !$0 { outputTransferID = nil } }
        )) {
            if let id = outputTransferID {
                TransferOutputView(transferID: id)
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Output", systemImage: "terminal") { outputTransferID = selectedActiveTransfer?.id }
                    .disabled(selectedActiveTransfer == nil)
                    .help("Show rclone output for the selected transfer")
            }
            ToolbarItem {
                Button("Cancel", systemImage: "xmark") { cancelSelection() }
                    .disabled(!canCancelSelection)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Cancel selected transfers")
            }
            ToolbarItem {
                Button("Remove", systemImage: "trash") { removeSelection() }
                    .disabled(selectedTransferIDs.isEmpty)
                    .keyboardShortcut(.delete, modifiers: .command)
                    .help("Remove selected transfers")
            }
            ToolbarItem {
                Button("Clear Completed", systemImage: "clear") { transferManager?.clearCompleted() }
                    .disabled(transferManager?.transfers.allSatisfy { t in
                        switch t.state { case .completed, .failed, .cancelled: false; default: true }
                    } ?? true)
                    .keyboardShortcut(.delete, modifiers: [.command, .shift])
                    .help("Remove completed transfers from the list")
            }
        }
        .frame(minWidth: 400, minHeight: 300)
    }

    private var selectedActiveTransfer: Transfer? {
        guard selectedTransferIDs.count == 1, let id = selectedTransferIDs.first,
              let transfer = transferManager?.transfers.first(where: { $0.id == id }) else { return nil }
        switch transfer.state {
        case .queued, .running: return transfer
        default: return nil
        }
    }

    private var canCancelSelection: Bool {
        transferManager?.transfers.contains {
            selectedTransferIDs.contains($0.id) && ($0.state == .queued || $0.state == .running)
        } ?? false
    }

    private func cancelSelection() {
        guard let tm = transferManager else { return }
        for transfer in tm.transfers where selectedTransferIDs.contains(transfer.id) && (transfer.state == .queued || transfer.state == .running) {
            tm.cancel(id: transfer.id)
        }
    }

    private func removeSelection() {
        guard let tm = transferManager else { return }
        selectedTransferIDs.forEach { tm.remove(id: $0) }
        selectedTransferIDs.removeAll()
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
            Text("No active transfers").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TransferOutputView: View {
    let transferID: UUID
    @Environment(\.transferManager) private var transferManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let transfer = transferManager?.transfers.first { $0.id == transferID }
        let output = transfer?.output ?? ""
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(output.isEmpty ? "Waiting for rclone output…" : output)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding()
                    Color.clear.frame(height: 1).id("end")
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: output) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .frame(minWidth: 640, minHeight: 360)
        .navigationTitle("rclone Output")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: - Row

private struct TransferRowView: View {
    let transfer: Transfer

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: transfer.direction == .upload
                  ? "arrow.up.doc" : "arrow.down.doc")
                .foregroundStyle(transfer.direction == .upload ? .blue : .green)
                .frame(width: 20)

            Text("\(transfer.source) → \(transfer.destination)")
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            status
                .fixedSize()
        }
        .font(.system(size: 13))
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var status: some View {
        switch transfer.state {
        case .queued:
            Text("Queued").foregroundStyle(.secondary)
        case .running:
            Text("Running").foregroundStyle(.tint)
        case .completed:
            Text("Completed").foregroundStyle(.green)
        case .failed(let error):
            Text("Failed").foregroundStyle(.red).help(error)
        case .cancelled:
            Text("Cancelled").foregroundStyle(.secondary)
        }
    }
}
