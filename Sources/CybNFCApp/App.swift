import SwiftUI
import CybNFCKit

@main
struct CybNFCApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("CybNFC") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 940, minHeight: 620)
        }
        .defaultSize(width: 1100, height: 750)
        .windowToolbarStyle(.unified(showsTitle: false))
    }
}

enum Panel: String, Identifiable {
    case detection = "Tag detection", fob = "Clone door fob", sticker = "Clone NFC sticker"
    case device = "Device", ntag = "Write a sticker"
    case mifare = "MIFARE Classic", lf = "125 kHz", attacks = "Key recovery", console = "Raw console"

    var id: Self { self }
    var icon: String {
        switch self {
        case .detection: "viewfinder"
        case .fob: "key"
        case .sticker: "square.on.square"
        case .device: "externaldrive"
        case .ntag: "square.and.pencil"
        case .mifare: "creditcard"
        case .lf: "dot.radiowaves.left.and.right"
        case .attacks: "key.horizontal"
        case .console: "terminal"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var detectionSession = TagDetectionSession()
    @StateObject private var editorSession = NtagEditorSession()
    @State private var panel: Panel = .detection
    @State private var showAdvanced = false

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 33, height: 33)
                        .background(LinearGradient(colors: [Color(red: 0.47, green: 0.34, blue: 0.88),
                                                            Color(red: 0.30, green: 0.20, blue: 0.65)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    Text("CybNFC").font(.system(size: 20, weight: .bold)).tracking(-0.7)
                    Spacer()
                }
                .padding(.horizontal, 17)
                .padding(.top, 9)
                .padding(.bottom, 18)

                List(selection: $panel) {
                    Section("Tag workspace") {
                        routes([.detection, .fob, .sticker, .ntag])
                    }
                    Section("Reader tools") {
                        routes([.device])
                    }
                    Section("Advanced tools", isExpanded: $showAdvanced) {
                        routes([.mifare, .lf, .attacks, .console])
                    }
                }
                .listStyle(.sidebar)
                connectionBar
            }
            .navigationSplitViewColumnWidth(min: 185, ideal: 214, max: 270)
        } detail: {
            switch panel {
            case .detection, .fob, .sticker, .ntag:
                TagWorkspaceView(panel: panel, detectionSession: detectionSession,
                                 editorSession: editorSession, openWorkspace: { panel = $0 })
                    .id(panel)
            default:
                VStack(alignment: .leading, spacing: 18) {
                    Text(panel.rawValue)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    switch panel {
                    case .device: DeviceView()
                    case .mifare: MifareView()
                    case .lf: LFView()
                    case .attacks: AttackView()
                    case .console: RawConsoleView()
                    default: EmptyView()
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(WorkspaceStyle.canvas)
            }
        }
        .tint(WorkspaceStyle.accent)
        .task { model.connectOnLaunch() }
        .onChange(of: model.connected) { _, connected in
            if !connected {
                detectionSession.reset()
                editorSession.clearInspection()
            }
        }
    }

    private func routes(_ panels: [Panel]) -> some View {
        ForEach(panels) { item in
            Label(item.rawValue, systemImage: item.icon)
                .font(.system(size: 13, weight: .medium))
                .padding(.vertical, 4)
                .tag(item)
        }
    }

    private var connectionBar: some View {
        VStack(alignment: .leading, spacing: 9) {
            Divider()
            HStack(spacing: 7) {
                Circle()
                    .fill(model.connected ? WorkspaceStyle.success : Color.secondary)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(model.connected ? "Reader connected" : model.connecting ? "Connecting…" : "Reader offline")
                    .font(.callout.weight(.semibold))
            }
            if let version = model.version {
                Text(verbatim: "\(version.family) · \(version.model)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let activity = model.activityLabel {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(verbatim: activity).font(.caption)
                }
            }
            Button(model.connected ? "Disconnect" : "Connect reader") {
                if model.connected { model.disconnect() } else { model.connect() }
            }
            .disabled(model.busy)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
}
