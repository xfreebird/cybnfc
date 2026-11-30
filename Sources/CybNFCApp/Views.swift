import SwiftUI
import CybNFCKit
import UniformTypeIdentifiers

// MARK: shared

struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(WorkspaceStyle.stroke) }
    }
}

struct ConnectedGate<Content: View>: View {
    @EnvironmentObject var model: AppModel
    @ViewBuilder var content: Content
    var body: some View {
        if model.connected { content }
        else { ContentUnavailableView("Reader not connected", systemImage: "cable.connector", description: Text("Connect the NFC-X reader from the bottom-left button.")) }
    }
}

func monoHex(_ d: Data, bytesPerRow: Int = 16) -> String {
    stride(from: 0, to: d.count, by: bytesPerRow).map { i in
        let row = d[d.index(d.startIndex, offsetBy: i) ..< d.index(d.startIndex, offsetBy: min(i + bytesPerRow, d.count))]
        return String(format: "%04X  ", i) + row.map { String(format: "%02X", $0) }.joined(separator: " ")
    }.joined(separator: "\n")
}

// MARK: Device

struct DeviceView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ConnectedGate {
            VStack(alignment: .leading, spacing: 16) {
                Card(title: "Reader") {
                    if let v = model.version {
                        LabeledContent("Model", value: v.model)
                        LabeledContent("Family", value: v.family)
                        LabeledContent("Raw version", value: hex(v.raw))
                        LabeledContent("CPU-card / APDU (ISO 14443-4)", value: v.supportsCPUCard ? "supported" : "not on this hardware")
                        if !v.supportsCPUCard {
                            Text("This H00 reader cannot exchange smartcard APDUs (no contact/CPU-card path). Those tabs are disabled.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button("Beep / find") { model.beep() }
                        Button("Self-check") { model.run("Self-check") { try model.device.selfCheck() } then: { model.append(.info, "self-check: \(hex($0))") } }
                    }.disabled(model.busy)
                }
                Card(title: "Activity log") { LogView() }
                Spacer()
            }
        }
    }
}

struct LogView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Trace wire frames (tx/rx)", isOn: $model.traceWire).font(.caption)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.log) { line in
                            Text(line.text).font(.system(.caption, design: .monospaced))
                                .foregroundStyle(color(line.kind)).textSelection(.enabled).id(line.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 200)
                .onChange(of: model.log.count) { if let l = model.log.last { proxy.scrollTo(l.id) } }
            }
        }
    }
    func color(_ k: LogLine.Kind) -> Color {
        switch k { case .tx: return .blue; case .rx: return .green; case .error: return .red; case .info: return .primary }
    }
}

// MARK: MIFARE

struct MifareView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ConnectedGate {
            VStack(alignment: .leading, spacing: 16) {
                Card(title: "Card") {
                    HStack {
                        Button("Identify") { model.identify() }
                        Button("Read full card") { model.readCard() }.disabled(model.cardInfo == nil)
                        if model.progress > 0 && model.progress < 1 { ProgressView(value: model.progress).frame(width: 140) }
                        Spacer()
                        Button("Export .mfd") { export() }.disabled(model.dump.blocks.isEmpty)
                    }.disabled(model.busy)
                    if let c = model.cardInfo {
                        LabeledContent("UID", value: hex(c.uid))
                        LabeledContent("ATQA / SAK", value: String(format: "%04X / %02X", c.atqa, c.sak))
                        LabeledContent("Type", value: c.kind)
                    }
                }
                Card(title: "Blocks") {
                    if model.dump.blocks.isEmpty { Text("Read a card to populate blocks.").foregroundStyle(.secondary) }
                    else { DumpTable(dump: model.dump) }
                }
                Spacer()
            }
        }
    }

    func export() {
        let p = NSSavePanel(); p.nameFieldStringValue = "dump.mfd"
        if p.runModal() == .OK, let url = p.url { try? model.dump.binary().write(to: url) }
    }
}

struct DumpTable: View {
    let dump: MifareDump
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(dump.blocks) { b in
                    HStack(spacing: 10) {
                        Text(String(format: "%3d", b.index)).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        Text(b.data.isEmpty ? "—— unread ——" : hex(b.data))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(b.isSectorTrailer ? .orange : .primary)
                            .textSelection(.enabled)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: 320)
    }
}

// MARK: NTAG / NDEF

@MainActor
final class NtagEditorSession: ObservableObject {
    @Published fileprivate var draft = NtagView.Draft()
    @Published fileprivate var destination: Type2Sticker?
    @Published fileprivate var phase: Phase = .idle

    fileprivate enum Phase: Equatable {
        case idle, inspecting, writing, verified
        case inspectionError(String), writeError(String)
    }

    func clearInspection() {
        destination = nil
        phase = .idle
    }
}

struct NtagView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: NtagEditorSession
    var cloneSticker: (Type2Sticker) -> Void
    @State private var replacement: ProposedWrite?

    private struct ProposedWrite {
        let message: Data
        let destination: Type2Sticker
    }

    fileprivate enum ContentKind: String, CaseIterable {
        case link = "URL", text = "Text", wifi = "Wi-Fi"
    }

    fileprivate struct Draft: Equatable {
        var kind = ContentKind.link
        var url = ""
        var text = ""
        var ssid = ""
        var password = ""

        struct InputError: LocalizedError {
            let errorDescription: String?
            init(_ message: String) { errorDescription = message }
        }

        func message() throws -> Data {
            switch kind {
            case .link:
                let link = url.trimmingCharacters(in: .whitespacesAndNewlines)
                guard link.utf8.count <= 1024 else { throw InputError("This link is too long for an NTAG sticker.") }
                guard let parsed = URL(string: link, encodingInvalidCharacters: false),
                      let scheme = parsed.scheme, !scheme.isEmpty,
                      let colon = link.firstIndex(of: ":"), link.index(after: colon) < link.endIndex,
                      !(["http", "https"].contains(scheme.lowercased()) && (parsed.host ?? "").isEmpty)
                else { throw InputError("Enter a complete URL, such as https://example.com.") }
                return NDEF.uri(link)
            case .text:
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw InputError("Enter the text to write.")
                }
                guard text.utf8.count <= 872 else { throw InputError("This text is too long for an NTAG sticker.") }
                return NDEF.text(text)
            case .wifi:
                guard NDEF.validWiFiCredentials(ssid: ssid, password: password) else {
                    throw InputError("Enter a network name of 1–32 bytes and a WPA2 password of 8–63 bytes or 64 hexadecimal digits.")
                }
                return NDEF.wifi(ssid: ssid, password: password)
            }
        }
    }

    private var readerUnavailable: Bool { !model.connected || model.busy }
    private var draftMessage: Data? { try? session.draft.message() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkspaceStep(number: 1, title: "Choose what to write", status: draftMessage == nil ? .active : .complete) {
                Picker("Content type", selection: $session.draft.kind) {
                    ForEach(ContentKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .tint(WorkspaceStyle.actionFill)
                .labelsHidden()
                .frame(maxWidth: 295)
                .disabled(model.connected && model.busy)

                VStack(alignment: .leading, spacing: 6) {
                    switch session.draft.kind {
                    case .link:
                        TextField("https://example.com", text: $session.draft.url)
                            .accessibilityLabel("URL to write")
                    case .text:
                        TextField("Message", text: $session.draft.text, axis: .vertical)
                            .lineLimit(1...5)
                            .accessibilityLabel("Text to write")
                    case .wifi:
                        TextField("Network name (SSID)", text: $session.draft.ssid)
                        SecureField("WPA2 password", text: $session.draft.password)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .disabled(model.connected && model.busy)
                if let issue = draftIssue {
                    Text(verbatim: issue).font(.callout).foregroundStyle(.secondary)
                }
            }

            WorkspaceStep(number: 2, title: "Inspect the destination", status: inspectionStatus) {
                if let destination = session.destination {
                    destinationDetails(destination)
                } else if session.phase != .inspecting && session.phase != .writing {
                    Text("Place one writable NFC sticker on the reader to check its capacity and current content.")
                        .foregroundStyle(.secondary)
                }
                if session.phase == .inspecting {
                    ProgressView("Reading sticker…").controlSize(.small)
                } else if session.phase != .writing {
                    HStack {
                        Button("Inspect sticker", action: inspect)
                        if let sticker = session.destination, sticker.hasCopyableContent, sticker.message != nil {
                            Button {
                                guard !readerUnavailable, session.destination == sticker else { return }
                                cloneSticker(sticker)
                            } label: {
                                Label("Clone this sticker", systemImage: "doc.on.doc")
                            }
                            .help("Use this text or link as the source for another sticker.")
                            .accessibilityHint("Use this text or link as the source for another sticker.")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(readerUnavailable)
                }
                if case .inspectionError(let error) = session.phase { errorRow(error) }
            }

            WorkspaceStep(number: 3, title: "Write and verify", status: writeStatus) {
                if session.phase == .writing {
                    ProgressView("Writing and reading back the sticker…").controlSize(.small)
                } else if session.phase == .verified {
                    Label("Write verified. You can remove the sticker.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(WorkspaceStyle.success)
                    Button("Inspect another sticker", action: inspect).disabled(readerUnavailable)
                } else {
                    if case .writeError(let error) = session.phase { errorRow(error) }
                    if let destination = session.destination, destination.canWrite, draftMessage != nil {
                        Text("Keep the sticker on the reader until the app confirms the content.")
                            .foregroundStyle(.secondary)
                        Button(destination.requiresReplacement ? "Replace content…" : "Write and verify", action: prepareWrite)
                            .buttonStyle(.borderedProminent)
                            .tint(WorkspaceStyle.actionFill)
                            .controlSize(.large)
                            .disabled(readerUnavailable)
                    } else {
                        Text(session.destination == nil
                             ? "Inspect the destination before writing."
                             : (session.destination?.canWrite == true ? "Enter the content you want to write." : "Inspect a writable destination to continue."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onChange(of: model.connected) { _, connected in
            if !connected {
                session.clearInspection()
                replacement = nil
            }
        }
        .onChange(of: session.draft) {
            if session.phase == .verified { session.phase = .idle }
            if case .writeError = session.phase { session.phase = .idle }
        }
        .alert("Replace the destination content?", isPresented: Binding(
            get: { replacement != nil },
            set: { if !$0 { replacement = nil } }
        ), presenting: replacement) { proposed in
            Button("Cancel", role: .cancel) {}
            Button("Replace and verify", role: .destructive) { write(proposed) }
        } message: { proposed in
            let preview = proposed.destination.preview ?? "Existing NDEF message"
            let line = preview.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let excerpt = line.count > 120 ? String(line.prefix(120)) + "…" : line
            Text(verbatim: "The new \(session.draft.kind.rawValue) record will replace the current content on \(proposed.destination.model).\n\n\(excerpt)")
        }
    }

    private var draftIssue: String? {
        let draft = session.draft
        switch draft.kind {
        case .link where draft.url.isEmpty, .text where draft.text.isEmpty: return nil
        case .wifi where draft.ssid.isEmpty && draft.password.isEmpty: return nil
        default: break
        }
        do { _ = try draft.message(); return nil }
        catch { return error.localizedDescription }
    }

    private var inspectionStatus: WorkspaceStepStatus {
        if session.destination != nil || session.phase == .writing { return .complete }
        return draftMessage != nil || session.phase == .inspecting ? .active : .upcoming
    }

    private var writeStatus: WorkspaceStepStatus {
        if session.phase == .verified { return .complete }
        if session.phase == .writing || (session.destination?.canWrite == true && draftMessage != nil) { return .active }
        return .upcoming
    }

    private func errorRow(_ error: String) -> some View {
        Label(error, systemImage: "exclamationmark.triangle")
            .font(.callout).textSelection(.enabled)
    }

    private func destinationDetails(_ destination: Type2Sticker) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(destination.model, systemImage: "tag").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(destination.capacity) bytes capacity").font(.caption).foregroundStyle(.secondary)
            }
            Text(verbatim: destination.preview ?? "Empty sticker").textSelection(.enabled)
            if let reason = destination.writeRestriction { Label(reason, systemImage: "lock").font(.callout) }
            if destination.hasCopyableContent, let bytes = destination.message {
                DisclosureGroup("NDEF message bytes") {
                    ScrollView {
                        Text(verbatim: monoHex(bytes))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 150)
                }
                .font(.callout)
            }
        }
    }

    private func inspect() {
        guard model.connected, !model.busy else { return }
        let reader = model.device
        session.destination = nil
        session.phase = .inspecting
        model.run("Inspect sticker") { try reader.readType2Sticker() } then: { sticker in
            session.destination = sticker
            session.phase = .idle
        } onFailure: { error in
            session.phase = .inspectionError((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    private func prepareWrite() {
        guard model.connected, !model.busy, let destination = session.destination else { return }
        do {
            let message = try session.draft.message()
            _ = try destination.pagesForWriting(message)
            let proposed = ProposedWrite(message: message, destination: destination)
            if destination.requiresReplacement { replacement = proposed }
            else { write(proposed) }
        } catch {
            session.phase = .writeError((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    private func write(_ proposed: ProposedWrite) {
        guard model.connected, !model.busy, session.destination == proposed.destination,
              (try? session.draft.message()) == proposed.message else { return }
        let appModel = model
        session.destination = nil
        session.phase = .writing
        model.run("Write and verify sticker") {
            try appModel.writeAndVerifySticker(proposed.message, to: proposed.destination)
        } then: { readBack in
            session.destination = readBack
            session.phase = .verified
        } onFailure: { error in
            session.phase = .writeError((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }
}

// MARK: LF

struct LFView: View {
    @EnvironmentObject var model: AppModel
    @State private var captured = Data()
    @State private var info = ""
    var body: some View {
        ConnectedGate {
            VStack(alignment: .leading, spacing: 16) {
                Card(title: "125 kHz (EM4100 / HID Prox)") {
                    HStack {
                        Button("Read tag") { read() }
                        Button("Clone to blank (T5577/EM4305)") { write() }.disabled(captured.isEmpty)
                    }.disabled(model.busy)
                    if !info.isEmpty { Text(info).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                }
                Text("Place the source tag, Read, then swap to a writable tag and Clone. Only clone credentials you are authorised to copy.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
    func read() {
        model.run("LF read") { try model.device.lfRead() } then: { c in captured = c.raw; info = "captured: \(c.idHex)" }
    }
    func write() {
        model.run("LF clone") { try model.device.lfWrite(record: captured) } then: { r in info = "clone reply: \(hex(r))" }
    }
}

// MARK: Attacks

struct AttackView: View {
    @EnvironmentObject var model: AppModel
    @State private var out = ""
    var body: some View {
        ConnectedGate {
            VStack(alignment: .leading, spacing: 16) {
                Card(title: "MIFARE Classic key recovery") {
                    Text("Recovers sector keys you don't have. Use only on cards and systems you own or are explicitly authorised to test.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Dictionary / reader scan (0x62)") { run { try model.device.mifareReaderScan() } }
                        Button("Darkside / MFOC (0x61)") { run { try model.device.mifareDarkside() } }
                    }.disabled(model.busy)
                    Text("These run on the reader and can take up to ~2 minutes.").font(.caption2).foregroundStyle(.secondary)
                    if !out.isEmpty {
                        ScrollView { Text(out).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }.frame(height: 200)
                    }
                }
                Spacer()
            }
        }
    }
    func run(_ work: @escaping () throws -> CybDevice.Reply) {
        model.run("Attack") { try work() } then: { r in
            out = "status=\(r.status.map(String.init) ?? "?")\n" + monoHex(r.raw)
        }
    }
}

// MARK: Raw console

struct RawConsoleView: View {
    @EnvironmentObject var model: AppModel
    @State private var cmd = "54"
    @State private var data = "00"
    @State private var timeout = 5.0
    @State private var result = ""
    var body: some View {
        ConnectedGate {
            VStack(alignment: .leading, spacing: 16) {
                Card(title: "Raw command") {
                    Text("Send any firmware command frame and see the decoded reply. This is the ground truth: it uses the verified 55/cmd/len/data/checksum framing, so it reaches every device capability even where a typed helper's field layout is unconfirmed.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField("cmd (hex)", text: $cmd).frame(width: 90)
                        TextField("data (hex)", text: $data)
                    }.textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                    HStack {
                        Text("timeout \(Int(timeout))s"); Slider(value: $timeout, in: 1...125).frame(width: 180)
                        Spacer()
                        Button("Send") { send() }.disabled(model.busy).keyboardShortcut(.return)
                    }
                    if !result.isEmpty {
                        ScrollView { Text(result).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }.frame(height: 220)
                    }
                }
                Card(title: "Command reference") { CommandReference() }
                Spacer()
            }
        }
    }
    func send() { model.sendRaw(cmdHex: cmd, dataHex: data, timeout: timeout) { result = $0 } }
}

struct CommandReference: View {
    let rows: [(String, String)] = [
        ("54", "Get version"), ("55", "Beep / LED"), ("52", "Find device"), ("AB", "Self-check"),
        ("69", "MIFARE identify"), ("62", "MIFARE read/crack"), ("6C", "Read block"), ("6A", "Write block"),
        ("68", "Check keys"), ("64", "Nested attack"), ("61", "MFOC/darkside"),
        ("81", "NTAG read"), ("82", "NTAG write"), ("72", "LF read"), ("73", "LF write"),
    ]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(rows, id: \.0) { r in
                HStack { Text(r.0).font(.system(.caption, design: .monospaced)).foregroundStyle(.blue); Text(r.1).font(.caption) }
            }
        }
    }
}
