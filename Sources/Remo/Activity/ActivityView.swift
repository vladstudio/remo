import SwiftUI

struct ActivityView: View {
    @Environment(\.transferManager) private var transferManager

    var body: some View {
        Group {
            if let tm = transferManager {
                if tm.transfers.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(tm.transfers) { transfer in
                            TransferRowView(transfer: transfer)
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
        .toolbar {
            ToolbarItem {
                Button("Clear Completed", systemImage: "clear") { transferManager?.clearCompleted() }
                    .disabled(transferManager?.transfers.allSatisfy { t in
                        switch t.state { case .completed, .failed, .cancelled: false; default: true }
                    } ?? true)
                    .help("Remove completed transfers from the list")
            }
        }
        .frame(minWidth: 400, minHeight: 300)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
            Text("No active transfers").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

            VStack(alignment: .leading, spacing: 2) {
                Text(transfer.source)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)

                Text("→ \(transfer.destination)")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)

                ProgressInfo(transfer: transfer)
            }

            Spacer()

            statusIcon
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch transfer.state {
        case .queued: EmptyView()
        case .running: EmptyView()
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
    }
}

// MARK: - Progress

private struct ProgressInfo: View {
    let transfer: Transfer

    var body: some View {
        switch transfer.state {
        case .queued:
            Text("Queued").foregroundStyle(.tertiary)
        case .running:
            VStack(alignment: .leading, spacing: 2) {
                if let fraction = progressFraction {
                    ProgressView(value: fraction, total: 1.0)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 200)
                }
                HStack(spacing: 4) {
                    if let bytes = transfer.bytesTransferred {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    if let total = transfer.totalBytes {
                        Text("/ \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    if let speed = transfer.speed {
                        Text("• \(speed)").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    if let eta = transfer.eta {
                        Text("• ETA \(eta)").font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                }
            }
        case .completed:
            Text("Completed").foregroundStyle(.green)
        case .failed(let error):
            Text(error)
                .foregroundStyle(.red)
                .font(.system(size: 10))
                .textSelection(.enabled)
                .lineLimit(3)
        case .cancelled:
            Text("Cancelled").foregroundStyle(.tertiary)
        }
    }

    private var progressFraction: Double? {
        guard let bytes = transfer.bytesTransferred, let total = transfer.totalBytes, total > 0 else { return nil }
        return min(Double(bytes) / Double(total), 1.0)
    }
}
