import SwiftUI
import CybNFCKit

@MainActor
final class DoorAccessSession: ObservableObject {
    enum TagRole { case current, new }

    @Published private(set) var currentTag: DoorTagDetection?
    @Published private(set) var newTag: DoorTagDetection?
    @Published private(set) var skippedCurrent = false
    @Published private(set) var reading: TagRole?
    @Published private(set) var readError: String?

    var readyForNewTag: Bool { currentTag != nil || skippedCurrent }

    var currentStatus: WorkspaceStepStatus {
        if skippedCurrent { return .skipped }
        return currentTag == nil ? .active : .complete
    }

    var newStatus: WorkspaceStepStatus {
        if newTag != nil { return .complete }
        return readyForNewTag ? .active : .upcoming
    }

    func skipCurrent() {
        skippedCurrent = true
        readError = nil
    }

    func read(_ role: TagRole, using model: AppModel) {
        guard model.connected, !model.busy else { return }
        reading = role
        readError = nil
        let device = model.device
        model.run("Detect door tag") {
            try device.detectDoorTag()
        } then: { [self] detection in
            guard reading == role else { return }
            reading = nil
            switch role {
            case .current:
                currentTag = detection
            case .new:
                if case .publicID = detection, detection == currentTag {
                    readError = "This ID matches the current tag. Remove it and present the new tag by itself."
                } else {
                    newTag = detection
                }
            }
        } onFailure: { [self] error in
            guard reading == role else { return }
            reading = nil
            readError = String(describing: error)
        }
    }

    func reset() {
        currentTag = nil
        newTag = nil
        skippedCurrent = false
        reading = nil
        readError = nil
    }
}

struct DoorAccessView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: DoorAccessSession

    private var readerUnavailable: Bool { !model.connected || model.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkspaceStep(number: 1, title: "Read the current fob", status: session.currentStatus) {
                if let currentTag = session.currentTag {
                    result(for: currentTag, idLabel: "Current tag ID")
                } else if !session.skippedCurrent {
                    Text("Place the current fob flat in the center of the reader. Keep it still until the scan finishes.")
                        .foregroundStyle(.secondary)
                    scanControls(.current)
                }
            }

            WorkspaceStep(number: 2, title: "Check the new fob", status: session.newStatus) {
                if let newTag = session.newTag {
                    result(for: newTag, idLabel: "New tag ID")
                } else if session.readyForNewTag {
                    Text(session.skippedCurrent
                         ? "Place the new fob flat on the reader and keep it still."
                         : "Lift the current fob off the reader. Place the new fob in the same spot and keep it still.")
                        .foregroundStyle(.secondary)
                    scanControls(.new)
                } else {
                    Text("You’ll check the second fob here after reading or skipping the first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            WorkspaceStep(number: 3, title: "Enroll the new fob", status: session.newTag == nil ? .upcoming : .active) {
                Text("For an ELECTRA intercom, ask your building administrator or installer to enroll a compatible fob.")
                    .foregroundStyle(session.newTag == nil ? Color.secondary : Color.primary)
                DisclosureGroup("Enrollment details") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ELECTRA’s TAG.ELT.000 uses 125 kHz. Changing its factory code requires an ELECTRA programmer.")
                        if let url = URL(string: "https://www.electra.ro/en/produse/video-and-audio-door-phones/pass-digital-system/tag-elt-000-2") {
                            Link("ELECTRA fob specifications", destination: url)
                        }
                        Text("If you manage a cardholder-based system, use its enrollment reader to add the new fob to the cardholder’s record. Assign access, save, and try it at the door.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
                .font(.callout)
            }

            if session.readyForNewTag {
                Button(action: session.reset) {
                    Label("Start over", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.link)
                .disabled(model.busy)
                .accessibilityHint("Clears the current and new fob scans.")
            }
        }
        .tint(WorkspaceStyle.accent)
    }

    @ViewBuilder
    private func scanControls(_ role: DoorAccessSession.TagRole) -> some View {
        if session.reading == role {
            ProgressView(role == .current ? "Reading current tag…" : "Reading new tag…")
                .controlSize(.small)
        } else {
            HStack(spacing: 16) {
                Button(role == .current ? "Read current tag" : "Read new tag") { session.read(role, using: model) }
                    .buttonStyle(.borderedProminent)
                    .tint(WorkspaceStyle.actionFill)
                    .controlSize(.large)
                    .disabled(readerUnavailable)
                if role == .current {
                    Button("Skip current tag", action: session.skipCurrent)
                        .buttonStyle(.link)
                        .disabled(model.busy)
                        .help("Continue if you only have the new fob.")
                }
            }
        }
        if let readError = session.readError {
            Label(readError, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func result(for detection: DoorTagDetection, idLabel: String) -> some View {
        switch detection {
        case .publicID(let uid):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(idLabel).foregroundStyle(.secondary)
                Text(verbatim: hex(uid))
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
        case .fob125kHz:
            Label("125 kHz fob detected", systemImage: "wave.3.right")
                .font(.body.weight(.medium))
            Text("Use the door system’s enrollment reader to identify this individual fob.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
