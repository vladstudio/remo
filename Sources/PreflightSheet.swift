import SwiftUI

private struct PlannedRow: View {
    let item: PlannedTransfer

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                if let size = item.size {
                    Text(TransferFormat.bytes(size))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("—")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if item.hasConflict {
                Label("Exists", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }
}

struct PreflightSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var policy: ConflictPolicy
    let request: PreflightRequest
    let onCancel: () -> Void
    let onConfirm: (ConflictPolicy) -> Void

    init(request: PreflightRequest, onCancel: @escaping () -> Void, onConfirm: @escaping (ConflictPolicy) -> Void) {
        self.request = request
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _policy = State(initialValue: request.defaultPolicy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Items", value: String(request.plan.count))
                LabeledContent("Known size", value: totalSize)
                LabeledContent("Destination", value: request.destinationLabel)
                LabeledContent("Conflicts", value: String(conflicts))
            }

            Picker("If a file already exists", selection: $policy) {
                ForEach(ConflictPolicy.allCases, id: \.self) { p in
                    Text(p.displayName).tag(p)
                }
            }
            Text(policy.help)
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(request.plan) { item in
                        PlannedRow(item: item)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 220)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onCancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(directionVerb) {
                    onConfirm(policy)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var title: String {
        request.plan.first?.direction == .upload ? "Upload Summary" : "Download Summary"
    }

    private var directionVerb: String {
        request.plan.first?.direction == .upload ? "Upload" : "Download"
    }

    private var totalSize: String {
        let known = request.plan.compactMap(\.size).reduce(Int64(0), +)
        let allKnown = request.plan.allSatisfy { $0.size != nil }
        return allKnown ? TransferFormat.bytes(known) : TransferFormat.bytes(known) + "+"
    }

    private var conflicts: Int {
        request.plan.filter(\.hasConflict).count
    }
}

struct BatchSummarySheet: View {
    @Environment(\.dismiss) private var dismiss
    let summary: BatchSummary
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Completed", value: String(summary.completed))
                if summary.skipped > 0 {
                    LabeledContent("Skipped", value: String(summary.skipped))
                }
                if summary.failed > 0 {
                    LabeledContent("Failed", value: String(summary.failed))
                }
                LabeledContent("Total", value: String(summary.total))
            }

            if !summary.failures.isEmpty {
                Divider()
                Text("Failures").font(.subheadline).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(summary.failures.enumerated()), id: \.offset) { _, failure in
                            HStack(alignment: .top) {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(failure.title).font(.callout)
                                    Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 180)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button("Done") {
                    onDismiss()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var title: String {
        summary.direction == .upload ? "Upload Complete" : "Download Complete"
    }
}