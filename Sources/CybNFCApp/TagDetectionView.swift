import SwiftUI
import CybNFCKit

enum TagBandComparison: Equatable {
    case bothDetected, firstOnly, secondOnly, neitherDetected, inconclusive

    init(_ first: TagBandResult, _ second: TagBandResult) {
        switch (first, second) {
        case (.detected, .detected): self = .bothDetected
        case (.detected, .notDetected): self = .firstOnly
        case (.notDetected, .detected): self = .secondOnly
        case (.notDetected, .notDetected): self = .neitherDetected
        case (.inconclusive, _), (_, .inconclusive): self = .inconclusive
        }
    }
}

@MainActor
final class TagDetectionSession: ObservableObject {
    @Published private(set) var current: TagFrequencyReport?
    @Published private(set) var reference: TagFrequencyReport?
    @Published private(set) var scanning = false
    private var scanID = UUID()

    func reset() {
        scanID = UUID()
        current = nil
        reference = nil
        scanning = false
    }

    func compare(_ enabled: Bool) {
        guard !scanning else { return }
        if enabled {
            guard reference == nil, let current else { return }
            reference = current
            self.current = nil
        } else if let reference {
            current = current ?? reference
            self.reference = nil
        }
    }

    func scan(using model: AppModel) {
        guard model.connected, !model.busy, !scanning else { return }
        let id = UUID()
        scanID = id
        current = nil
        scanning = true
        let reader = model.device
        model.run("Detect tag frequencies") { reader.detectTagFrequencies() } then: { [weak self] report in
            guard let self, self.scanID == id else { return }
            self.scanning = false
            if model.connected { self.current = report }
        }
    }
}

struct TagDetectionView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TagDetectionSession
    var openWorkspace: (Panel) -> Void

    private let ink = Color(red: 0.09, green: 0.095, blue: 0.15)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            scanner

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Frequency results")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if session.current != nil || session.reference != nil {
                        Toggle("Compare another tag", isOn: Binding(
                            get: { session.reference != nil },
                            set: { session.compare($0) }
                        ))
                        .toggleStyle(.checkbox)
                        .tint(WorkspaceStyle.accent)
                        .disabled(!model.connected || model.busy)
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    band("125 kHz", technology: "Low frequency", symbol: "dot.radiowaves.left.and.right",
                         first: session.reference?.lowFrequency, latest: session.current?.lowFrequency)
                    band("13.56 MHz", technology: "NFC-A", symbol: "tag",
                         first: session.reference?.nfcA, latest: session.current?.nfcA,
                         firstModel: session.reference?.nfcModel, latestModel: session.current?.nfcModel)
                }
                .fixedSize(horizontal: false, vertical: true)

                if let reference = session.reference, let current = session.current {
                    Label {
                        Text(verbatim: comparisonSummary(reference, current))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "arrow.left.arrow.right").foregroundStyle(WorkspaceStyle.accent)
                    }
                    .font(.subheadline)
                    .padding(.top, 2)
                }
                if model.connected, let current = session.current {
                    workspaceActions(for: current)
                }
            }
        }
    }

    private var scanner: some View {
        let copy = scannerCopy
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: copy.title)
                    .font(.system(size: 31, weight: .semibold))
                    .tracking(-0.7)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: copy.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.79))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                Button {
                    if model.connected { session.scan(using: model) }
                    else { model.connect() }
                } label: {
                    HStack(spacing: 8) {
                        if session.scanning || model.connecting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: model.connected ? "viewfinder" : "cable.connector")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text(verbatim: scanTitle).font(.system(size: 13, weight: .semibold))
                    }
                }
                .buttonStyle(ScannerButtonStyle())
                .disabled(model.busy || model.connecting || session.scanning)
                .padding(.top, 21)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 26)
            .padding(.vertical, 24)

            Color.clear
                .frame(maxWidth: .infinity)
                .overlay {
                    TagStillLife()
                        .padding(.vertical, 6)
                        .padding(.trailing, 8)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
        }
        .frame(maxWidth: .infinity, minHeight: 228, alignment: .leading)
        .background(ink)
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private var scannerCopy: (title: String, detail: String) {
        if !model.connected {
            if model.connecting {
                return ("Connecting to the reader", "Scanning will be available when the USB reader is ready.")
            }
            if let error = model.connectionError { return ("Reader unavailable", error) }
            return ("Connect your reader", "Plug the USB reader into your Mac, then connect to start scanning.")
        }
        if session.scanning {
            return ("Scanning the tag…", "Keep the tag still while the reader checks both frequencies.")
        }
        if model.busy { return ("Reader in use", "Wait for the current reader operation to finish.") }
        if session.reference != nil {
            return session.current == nil
                ? ("Place the second tag", "Remove the first tag and place the second one flat on the reader.")
                : ("Comparison complete", "The two readings are shown below. You can compare another tag with the first scan.")
        }
        guard let current = session.current else {
            return ("Place a tag on the reader", "Keep it flat and still until both frequency checks finish.")
        }
        switch (current.lowFrequency, current.nfcA) {
        case (.detected, _), (_, .detected):
            return ("Tag detected", "Review the frequencies below or compare a second tag with this one.")
        case (.notDetected, .notDetected):
            return ("No response detected", "Center one tag on the reader and scan again.")
        default:
            return ("Scan inconclusive", "Review the reader feedback below, then reposition the tag and retry.")
        }
    }

    private var scanTitle: String {
        if !model.connected {
            if model.connecting { return "Connecting…" }
            return model.connectionError == nil ? "Connect reader" : "Retry connection"
        }
        if session.scanning { return "Detecting…" }
        if session.reference != nil { return session.current == nil ? "Detect second tag" : "Scan another tag" }
        return session.current == nil ? "Detect tag" : "Detect again"
    }

    @ViewBuilder
    private func workspaceActions(for report: TagFrequencyReport) -> some View {
        let door = report.lowFrequency == .detected
        let sticker = report.nfcA == .detected && ["NTAG213", "NTAG215", "NTAG216"].contains(report.nfcModel ?? "")
        if door || sticker {
            HStack(spacing: 16) {
                if door {
                    Button("Check a door fob") { openWorkspace(.door) }
                }
                if sticker {
                    Button("Clone sticker content") { openWorkspace(.sticker) }
                    Button("Write new content") { openWorkspace(.ntag) }
                }
            }
            .buttonStyle(.link)
            .tint(WorkspaceStyle.accent)
            .disabled(model.busy)
        }
    }

    private func band(_ title: String, technology: String, symbol: String,
                      first: TagBandResult?, latest: TagBandResult?,
                      firstModel: String? = nil, latestModel: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(WorkspaceStyle.accent)
                    .frame(width: 37, height: 37)
                    .background(WorkspaceStyle.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.system(size: 19, weight: .semibold))
                    Text(verbatim: technology).font(.caption).foregroundStyle(.secondary)
                }
            }
            Rectangle().fill(WorkspaceStyle.stroke).frame(height: 1)
            if let first {
                reading(first, modelName: firstModel, tag: "First tag")
                reading(latest, modelName: latestModel, tag: "Second tag")
            } else {
                reading(latest, modelName: latestModel, tag: nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(WorkspaceStyle.stroke)
        }
        .accessibilityElement(children: .contain)
    }

    private func reading(_ result: TagBandResult?, modelName: String?, tag: String?) -> some View {
        let status: (title: String, icon: String, color: Color, detail: String?)
        switch result {
        case .detected:
            status = ("Detected", "checkmark.circle.fill", .green, modelName)
        case .notDetected:
            status = ("Not detected", "minus.circle", .secondary, nil)
        case .inconclusive(let reason):
            status = ("Inconclusive", "exclamationmark.triangle.fill", .orange, reason)
        case nil:
            status = session.scanning ? ("Scanning…", "waveform", WorkspaceStyle.accent, nil)
                                      : ("Awaiting scan", "clock", .secondary, nil)
        }

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let tag {
                    Text(verbatim: tag).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                Image(systemName: status.icon).foregroundStyle(status.color).accessibilityHidden(true)
                Text(verbatim: status.title).font(.subheadline.weight(.medium))
                    .foregroundStyle(result == nil ? Color.secondary : Color.primary)
            }
            if let detail = status.detail {
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func comparisonSummary(_ first: TagFrequencyReport, _ second: TagFrequencyReport) -> String {
        let bands = [("125 kHz", TagBandComparison(first.lowFrequency, second.lowFrequency)),
                     ("13.56 MHz NFC-A", TagBandComparison(first.nfcA, second.nfcA))]
        let shared = bands.filter { $0.1 == .bothDetected }.map { $0.0 }
        let unknown = bands.filter { $0.1 == .inconclusive }.map { $0.0 }
        let match = shared.isEmpty
            ? "No shared frequency was confirmed."
            : "Both tags responded on \(shared.joined(separator: " and "))."
        guard !unknown.isEmpty else { return match }
        return "\(match) The comparison is inconclusive for \(unknown.joined(separator: " and "))."
    }
}

private struct ScannerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .foregroundStyle(Color(red: 0.10, green: 0.09, blue: 0.19))
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(red: 0.86, green: 0.84, blue: 1.0))
            }
            .opacity(enabled ? (configuration.isPressed ? 0.80 : 1.0) : 0.65)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
