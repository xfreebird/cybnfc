import SwiftUI
import CybNFCKit

struct FobCloneView: View {
    @EnvironmentObject private var model: AppModel
    @State private var writeConfirmation: FobTransfer?

    private var transfer: FobTransfer { model.fobTransfer }
    private var readerUnavailable: Bool { !model.connected || model.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkspaceStep(number: 1, title: "Read the source fob",
                          status: transfer.source == nil ? .active : .complete) {
                if let source = transfer.source {
                    preview(source, title: "Captured fob")
                } else {
                    readerAction("Place the 125 kHz door fob you want to clone flat in the center of the reader.",
                                 title: "Read source fob", icon: "wave.3.right",
                                 action: model.readFobSource)
                }
            }

            WorkspaceStep(number: 2, title: "Check the destination", status: destinationStatus) {
                if transfer.destinationChecked {
                    VStack(alignment: .leading, spacing: 10) {
                        if let destination = transfer.destination {
                            preview(destination, title: transfer.verified ? "ID read back" : "Destination at last check")
                        } else {
                            instruction(destinationSummary(nil))
                        }
                        if !transfer.verified {
                            HStack {
                                Button("Check again", action: model.checkFobDestination)
                                Button("Change destination", action: model.useAnotherFobDestination)
                            }
                            .buttonStyle(.bordered)
                            .disabled(readerUnavailable)
                        }
                    }
                } else if transfer.source != nil {
                    readerAction("Remove the source fob. Place a writable T5577 or EM4305 blank on the reader and check it.",
                                 title: "Check destination", icon: "key",
                                 action: model.checkFobDestination)
                } else {
                    instruction("Swap fobs after reading the source.")
                }
            }

            WorkspaceStep(number: 3, title: "Write and verify the fob ID", status: writeStatus) {
                if transfer.verified {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Fob ID matched", systemImage: "checkmark.seal.fill")
                            .font(.body.weight(.medium))
                            .foregroundStyle(WorkspaceStyle.success)
                        HStack {
                            Button("Clone another blank", action: model.useAnotherFobDestination)
                                .buttonStyle(.borderedProminent)
                                .tint(WorkspaceStyle.actionFill)
                            Button("Start over", action: model.resetFobTransfer)
                        }
                        .disabled(readerUnavailable)
                    }
                } else if transfer.destinationChecked, transfer.source != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        if let activity = transfer.activity {
                            activityRow(activity)
                        } else {
                            instruction("Keep the blank on the reader until the app reads back and verifies its ID.")
                            HStack {
                                Button("Clone and verify") { writeConfirmation = transfer }
                                    .buttonStyle(.borderedProminent)
                                    .tint(WorkspaceStyle.actionFill)
                                Button("Change destination", action: model.useAnotherFobDestination)
                            }
                            .disabled(readerUnavailable)
                        }
                    }
                } else {
                    instruction("Writing becomes available after the destination check.")
                }
            }

            if transfer.source != nil && !transfer.verified {
                Button("Start over", action: model.resetFobTransfer)
                    .buttonStyle(.link)
                    .disabled(model.busy)
            }
            Text("Only clone fobs you own or are explicitly authorised to copy. The blank must be a writable T5577 or EM4305 tag.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onChange(of: transfer.verified ? nil : transfer.destinationCheckID) { _, _ in writeConfirmation = nil }
        .alert("Write the source ID to this blank?", isPresented: Binding(
            get: { writeConfirmation != nil },
            set: { if !$0 { writeConfirmation = nil } }
        ), presenting: writeConfirmation) { reviewed in
            Button("Cancel", role: .cancel) {}
            Button("Clone and verify", role: .destructive) {
                model.writeFobDestination(reviewed: reviewed)
            }
        } message: { reviewed in
            if let source = reviewed.source {
                Text(verbatim: "Source \(source.kind.label) ID \(source.idHex)\n\n\(destinationSummary(reviewed.destination))\n\nThe write overwrites whatever is on the blank. Only a writable T5577 or EM4305 blank can be programmed.")
            }
        }
    }

    private func destinationSummary(_ destination: DoorFob?) -> String {
        if let destination {
            return "Last destination scan found \(destination.kind.label) ID \(destination.idHex)."
        }
        return "No fob responded. The reader could not confirm a destination is present."
    }

    private var destinationStatus: WorkspaceStepStatus {
        if transfer.destinationChecked { return .complete }
        return transfer.source == nil ? .upcoming : .active
    }

    private var writeStatus: WorkspaceStepStatus {
        if transfer.verified { return .complete }
        return transfer.destinationChecked ? .active : .upcoming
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

    private func preview(_ fob: DoorFob, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(title, systemImage: "key")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 12)
                Text(verbatim: "\(fob.kind.label) · 125 kHz")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Fob ID").foregroundStyle(.secondary)
                Text(verbatim: fob.idHex)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            HStack(spacing: 16) {
                Text(verbatim: fob.kind == .em4100 ? "Customer \(fob.customer)" : "Facility \(fob.customer)")
                Text(verbatim: "Card number \(fob.number)")
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            DisclosureGroup("Raw scan record") {
                Text(verbatim: monoHex(fob.record))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
            .font(.callout)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(WorkspaceStyle.stroke) }
    }
}
