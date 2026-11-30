import SwiftUI
import CybNFCKit

struct StickerTransferView: View {
    @EnvironmentObject private var model: AppModel
    @State private var replacement: Replacement?

    private struct Replacement {
        let source: Type2Sticker
        let destination: Type2Sticker
    }

    private var transfer: StickerTransfer { model.stickerTransfer }
    private var readerUnavailable: Bool { !model.connected || model.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkspaceStep(number: 1, title: "Read the source sticker",
                          status: transfer.source == nil ? .active : .complete) {
                if let source = transfer.source {
                    preview(source, title: "Captured content")
                } else {
                    readerAction("Place the sticker containing the text or link you want to clone on the reader.",
                                 title: "Read source sticker", icon: "wave.3.right",
                                 action: model.readStickerSource)
                }
            }

            WorkspaceStep(number: 2, title: "Check the destination", status: destinationStatus) {
                if let destination = transfer.destination {
                    preview(destination, title: transfer.verified ? "Content read back" : "Current content")
                } else if transfer.source != nil {
                    readerAction("Remove the source and place the destination sticker on the reader.",
                                 title: "Check destination", icon: "tag",
                                 action: model.checkStickerDestination)
                } else {
                    instruction("Swap stickers after reading the source.")
                }
            }

            WorkspaceStep(number: 3, title: "Write and verify the clone", status: writeStatus) {
                if transfer.verified {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Clone verified", systemImage: "checkmark.seal.fill")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.green)
                        HStack {
                            Button("Clone to another sticker", action: model.useAnotherDestination)
                                .buttonStyle(.borderedProminent)
                                .tint(WorkspaceStyle.actionFill)
                            Button("Start over", action: model.resetStickerTransfer)
                        }
                        .disabled(readerUnavailable)
                    }
                } else if let destination = transfer.destination, let source = transfer.source {
                    VStack(alignment: .leading, spacing: 10) {
                        if let activity = transfer.activity {
                            activityRow(activity)
                        } else {
                            instruction("Keep the destination on the reader until the app reads back and verifies its content.")
                            HStack {
                                Button(destination.requiresReplacement ? "Replace content…" : "Clone and verify") {
                                    if destination.requiresReplacement {
                                        replacement = Replacement(source: source, destination: destination)
                                    } else {
                                        model.writeStickerDestination()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(WorkspaceStyle.actionFill)
                                Button("Change destination", action: model.useAnotherDestination)
                            }
                            .disabled(readerUnavailable)
                        }
                    }
                } else {
                    instruction("Writing becomes available after the destination check.")
                }
            }

            if transfer.source != nil && !transfer.verified {
                Button("Start over", action: model.resetStickerTransfer)
                    .buttonStyle(.link)
                    .disabled(model.busy)
            }
        }
        .alert("Replace the content on this sticker?", isPresented: Binding(
            get: { replacement != nil },
            set: { if !$0 { replacement = nil } }
        ), presenting: replacement) { confirmed in
            Button("Cancel", role: .cancel) {}
            Button("Replace and verify", role: .destructive) {
                guard !readerUnavailable, transfer.source == confirmed.source,
                      transfer.destination == confirmed.destination else { return }
                model.writeStickerDestination()
            }
        } message: { confirmed in
            Text(verbatim: "Current content on \(confirmed.destination.model)\n\(confirmationPreview(confirmed.destination))\n\nReplace with\n\(confirmationPreview(confirmed.source))")
        }
    }

    private var destinationStatus: WorkspaceStepStatus {
        if transfer.destination != nil { return .complete }
        return transfer.source == nil ? .upcoming : .active
    }

    private var writeStatus: WorkspaceStepStatus {
        if transfer.verified { return .complete }
        return transfer.destination == nil ? .upcoming : .active
    }

    private func instruction(_ text: String) -> some View {
        Text(verbatim: text)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func readerAction(_ hint: String, title: String, icon: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let activity = transfer.activity {
                activityRow(activity)
            } else {
                instruction(hint)
                if let error = transfer.error {
                    Label {
                        Text(verbatim: error).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: action) {
                    Label(title, systemImage: icon)
                }
                .buttonStyle(.borderedProminent)
                .tint(WorkspaceStyle.actionFill)
                .disabled(readerUnavailable)
            }
        }
    }

    private func activityRow(_ activity: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(verbatim: activity)
        }
    }

    private func preview(_ sticker: Type2Sticker, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(title, systemImage: "tag")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 12)
                Text(verbatim: "\(sticker.model) · \(sticker.message?.count ?? 0) bytes")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.secondary)
            Text(verbatim: sticker.preview ?? (sticker.message == nil ? "Empty sticker" : "Existing NDEF message"))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(WorkspaceStyle.stroke) }
    }

    private func confirmationPreview(_ sticker: Type2Sticker) -> String {
        let value = (sticker.preview ?? "Existing NDEF message")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return value.count > 120 ? String(value.prefix(120)) + "…" : value
    }
}
