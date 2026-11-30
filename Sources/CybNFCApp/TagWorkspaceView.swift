import SwiftUI

struct TagWorkspaceView: View {
    @EnvironmentObject private var model: AppModel
    let panel: Panel
    let detectionSession: TagDetectionSession
    let doorSession: DoorAccessSession
    let editorSession: NtagEditorSession
    let openWorkspace: (Panel) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(panel.rawValue)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-1.1)
                        .accessibilityAddTraits(.isHeader)
                    if panel == .detection {
                        Text("Identify the frequencies your fob or sticker responds to.")
                            .foregroundStyle(.secondary)
                    } else if panel == .door {
                        Text("Check your fobs before enrolling a new one in the door system.")
                            .foregroundStyle(.secondary)
                    } else if panel == .ntag {
                        Text("Write a link, text, or Wi-Fi settings to an NTAG213, NTAG215, or NTAG216 sticker.")
                            .foregroundStyle(.secondary)
                    } else if panel == .sticker {
                        Text("Copy text and links between NTAG213, NTAG215, and NTAG216 stickers.")
                            .foregroundStyle(.secondary)
                    }
                }
                if !model.connected && panel != .detection { connectionNotice }

                switch panel {
                case .detection: TagDetectionView(session: detectionSession, openWorkspace: openWorkspace)
                case .door: DoorAccessView(session: doorSession)
                case .sticker: StickerTransferView()
                case .ntag:
                    NtagView(session: editorSession) { source in
                        if model.beginStickerClone(from: source) { openWorkspace(.sticker) }
                    }
                default: EmptyView()
                }
            }
            .frame(maxWidth: 1000, alignment: .leading)
            .padding(.horizontal, 30)
            .padding(.top, 19)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WorkspaceStyle.canvas)
    }

    private var connectionNotice: some View {
        HStack(spacing: 12) {
            Image(systemName: "cable.connector")
                .font(.title2)
                .foregroundStyle(WorkspaceStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.connecting ? "Connecting to your reader…" : "Connect your USB reader")
                    .font(.headline)
                if let error = model.connectionError {
                    Text(verbatim: error).font(.callout).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            if model.connecting {
                ProgressView().controlSize(.small)
            } else {
                Button("Connect", action: model.connect).disabled(model.busy)
            }
        }
        .padding(14)
        .background(WorkspaceStyle.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}
