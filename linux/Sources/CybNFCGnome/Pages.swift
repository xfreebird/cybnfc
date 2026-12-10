import CAdwaita
import CybNFCKit
import Foundation

/// Hex dump, 16 bytes per row with an offset column.
func monoHex(_ d: Data, bytesPerRow: Int = 16) -> String {
    let bytes = [UInt8](d)
    return stride(from: 0, to: bytes.count, by: bytesPerRow).map { i in
        let row = bytes[i ..< min(i + bytesPerRow, bytes.count)]
        return String(format: "%04X  ", i) + row.map { String(format: "%02X", $0) }.joined(separator: " ")
    }.joined(separator: "\n")
}

/// Shared page scaffolding: a scrolled, clamped vertical content column and a registry of controls
/// that follow the connected/idle state.
class BasePage: Page {
    let controller: ReaderController
    let toast: (String) -> Void
    let title: String
    let icon: String
    let content: Widget
    let root: Widget
    private var gatedWidgets: [Widget] = []

    init(controller: ReaderController, toast: @escaping (String) -> Void, title: String, icon: String) {
        self.controller = controller
        self.toast = toast
        self.title = title
        self.icon = icon
        content = vbox(spacing: 18)
        root = scrolledPage(content)
    }

    /// Register a control that should be active only with a connected, idle reader.
    @discardableResult
    func gated(_ w: Widget) -> Widget { gatedWidgets.append(w); return w }

    func refresh() { applyGate() }

    /// Enable the registered controls only with a connected, idle reader.
    func applyGate() {
        let ready = controller.connected && !controller.busy
        for w in gatedWidgets { setSensitive(w, ready) }
    }

    /// Rebuild a section whose controls are recreated on every render. The previous registrations
    /// are dropped first (GTK destroys those widgets with the old section, so their pointers must
    /// not be touched again) and the gate is applied to the new controls afterwards.
    func rebuildGated(_ build: () -> Void) {
        gatedWidgets.removeAll()
        build()
        applyGate()
    }

    func resultLabel() -> Widget {
        label("", classes: ["mono", "caption"], wrap: true, selectable: true)
    }
}

// MARK: - Device

final class DevicePage: BasePage {
    private let modelRow = actionRow(title: "Model", subtitle: "—")
    private let familyRow = actionRow(title: "Family", subtitle: "—")
    private let rawRow = actionRow(title: "Raw version", subtitle: "—", subtitleSelectable: true)
    private let cpuRow = actionRow(title: "CPU-card / APDU (ISO 14443-4)", subtitle: "—")
    private let result: Widget
    private let logLabel: Widget
    private let traceCheck = checkButton("Trace wire frames (tx/rx)")

    init(controller: ReaderController, toast: @escaping (String) -> Void) {
        result = label("", classes: ["mono", "caption"], wrap: true, selectable: true)
        logLabel = label("", classes: ["mono", "caption"], selectable: true)
        super.init(controller: controller, toast: toast, title: "Device", icon: "drive-harddisk-symbolic")

        let info = preferencesGroup(title: "Reader")
        for row in [modelRow, familyRow, rawRow, cpuRow] { groupAdd(info, row) }

        let beep = gated(button("Beep / find") { [weak self] in self?.beep() })
        let selfCheck = gated(button("Self-check") { [weak self] in self?.selfCheck() })
        setVisible(result, false)
        let actions = card("Actions", [hbox(spacing: 8, [beep, selfCheck]), result])

        onSignal(traceCheck, "toggled") { [weak self] in
            guard let self else { return }
            self.controller.traceWire = checkButtonActive(self.traceCheck)
        }
        controller.onLog = { [weak self] in self?.refreshLog() }
        let logCard = card("Activity log", [traceCheck, scrollBox(logLabel, height: 240)])

        append(content, info)
        append(content, actions)
        append(content, logCard)
    }

    private func beep() {
        controller.run("Beep / find") { try self.controller.device.beep() } then: { _ in self.toast("Sent beep / find") }
    }

    private func selfCheck() {
        controller.run("Self-check") { try self.controller.device.selfCheck() } then: { data in
            setLabel(self.result, "self-check: \(hex(data))")
            setVisible(self.result, true)
        }
    }

    private func refreshLog() {
        let text = controller.log.suffix(400).map { line -> String in
            let tag: String
            switch line.kind { case .tx: tag = "tx"; case .rx: tag = "rx"; case .error: tag = "!!"; case .info: tag = "··" }
            return "\(tag)  \(line.text)"
        }.joined(separator: "\n")
        setLabel(logLabel, text)
    }

    override func refresh() {
        super.refresh()
        if let v = controller.version {
            setRowSubtitle(modelRow, v.model)
            setRowSubtitle(familyRow, v.family)
            setRowSubtitle(rawRow, hex(v.raw))
            setRowSubtitle(cpuRow, v.supportsCPUCard ? "supported" : "not on this hardware")
        } else {
            for row in [modelRow, familyRow, rawRow, cpuRow] { setRowSubtitle(row, "—") }
        }
    }
}

// MARK: - 125 kHz

final class LFPage: BasePage {
    private var captured = Data()
    private let info: Widget
    private let cloneButton: Widget

    init(controller: ReaderController, toast: @escaping (String) -> Void) {
        info = label("", classes: ["mono", "caption"], wrap: true, selectable: true)
        cloneButton = button("Clone to blank (T5577 / EM4305)") { }
        super.init(controller: controller, toast: toast, title: "125 kHz", icon: "network-wireless-symbolic")

        let read = gated(button("Read tag") { [weak self] in self?.read() })
        gated(cloneButton)
        onSignal(cloneButton, "clicked") { [weak self] in self?.write() }

        let card1 = card("125 kHz (EM4100 / HID Prox)", [hbox(spacing: 8, [read, cloneButton]), info])
        let note = label("Place the source tag and Read, then swap to a writable tag and Clone. Only clone credentials you are authorised to copy.",
                         classes: ["caption", "dim-label"], wrap: true)
        append(content, card1)
        append(content, note)
    }

    private func read() {
        controller.run("LF read") { try self.controller.device.lfRead() } then: { c in
            self.captured = c.raw
            setLabel(self.info, "captured: \(c.idHex)")
            self.refresh()
        }
    }

    private func write() {
        guard !captured.isEmpty else { return }
        let record = captured
        controller.run("LF clone") { try self.controller.device.lfWrite(record: record) } then: { reply in
            setLabel(self.info, "clone reply: \(hex(reply))")
        }
    }

    override func refresh() {
        super.refresh()
        setSensitive(cloneButton, controller.connected && !controller.busy && !captured.isEmpty)
    }
}

// MARK: - Key recovery

final class KeyRecoveryPage: BasePage {
    private let output: Widget

    init(controller: ReaderController, toast: @escaping (String) -> Void) {
        output = label("", classes: ["mono", "caption"], wrap: true, selectable: true)
        super.init(controller: controller, toast: toast, title: "Key recovery", icon: "security-high-symbolic")

        let warning = label("Recovers MIFARE Classic sector keys you don't have. Use only on cards and systems you own or are explicitly authorised to test. These run on the reader and can take up to ~2 minutes.",
                            classes: ["caption", "dim-label"], wrap: true)
        let dictionary = gated(button("Dictionary / reader scan (0x62)") { [weak self] in
            self?.attack("Reader scan") { try self!.controller.device.mifareReaderScan() }
        })
        let darkside = gated(button("Darkside / MFOC (0x61)") { [weak self] in
            self?.attack("Darkside") { try self!.controller.device.mifareDarkside() }
        })
        let card1 = card("MIFARE Classic key recovery", [
            warning,
            hbox(spacing: 8, [dictionary, darkside]),
            scrollBox(output, height: 220),
        ])
        append(content, card1)
    }

    private func attack(_ label: String, _ work: @escaping () throws -> CybDevice.Reply) {
        controller.run(label) { try work() } then: { reply in
            setLabel(self.output, "status=\(reply.status.map(String.init) ?? "?")\n" + monoHex(reply.raw))
        }
    }
}

// MARK: - Raw console

final class RawConsolePage: BasePage {
    private let cmdEntry = entry(placeholder: "cmd hex", text: "54")
    private let dataEntry = entry(placeholder: "data hex", text: "00")
    private let timeoutEntry = entry(placeholder: "timeout s", text: "5")
    private let output: Widget

    init(controller: ReaderController, toast: @escaping (String) -> Void) {
        output = label("", classes: ["mono", "caption"], wrap: true, selectable: true)
        super.init(controller: controller, toast: toast, title: "Raw console", icon: "utilities-terminal-symbolic")

        gtk_widget_set_size_request(cmdEntry, 90, -1)
        gtk_widget_set_hexpand(cmdEntry, 0)
        gtk_widget_set_size_request(timeoutEntry, 70, -1)
        gtk_widget_set_hexpand(timeoutEntry, 0)

        let note = label("Send any firmware command frame and see the decoded reply. This is the ground truth: it uses the verified 55/cmd/len/data/checksum framing, so it reaches every device capability even where a typed helper's field layout is unconfirmed.",
                         classes: ["caption", "dim-label"], wrap: true)
        let send = gated(button("Send", classes: ["suggested-action"]) { [weak self] in self?.send() })
        let row = hbox(spacing: 8, [label("cmd"), cmdEntry, label("data"), dataEntry, label("timeout"), timeoutEntry, send])
        let card1 = card("Raw command", [note, row, scrollBox(output, height: 260)])
        append(content, card1)
        append(content, commandReference())
    }

    private func send() {
        let cmdHex = entryText(cmdEntry).replacingOccurrences(of: "0x", with: "")
        guard let cmd = UInt16(cmdHex, radix: 16) else { setLabel(output, "bad command hex"); return }
        let data = Data(bytesFromHex(entryText(dataEntry)))
        let timeout = max(1.0, min(125.0, Double(entryText(timeoutEntry)) ?? 5))
        controller.run("Raw 0x\(String(cmd, radix: 16))") {
            try self.controller.device.request(cmd, data, timeout: timeout)
        } then: { reply in
            setLabel(self.output, String(format: "cmd=0x%04X → %d bytes\n", cmd, reply.count) + monoHex(reply))
        }
    }

    private func commandReference() -> Widget {
        let rows: [(String, String)] = [
            ("54", "Get version"), ("55", "Beep / LED"), ("52", "Find device"), ("AB", "Self-check"),
            ("69", "MIFARE identify"), ("62", "MIFARE read/crack"), ("6C", "Read block"), ("6A", "Write block"),
            ("68", "Check keys"), ("64", "Nested attack"), ("61", "MFOC/darkside"),
            ("81", "NTAG read"), ("82", "NTAG write"), ("72", "LF read"), ("73", "LF write"),
        ]
        let list = vbox(spacing: 4, rows.map { r in
            hbox(spacing: 10, [label(r.0, classes: ["mono", "accent"]), label(r.1, classes: ["caption"])])
        })
        return card("Command reference", [list])
    }
}

// MARK: - MIFARE Classic

final class MifarePage: BasePage {
    private var cardInfo: MifareCardInfo?
    private var dump = MifareDump()
    private let infoRows: Widget
    private let uidRow = actionRow(title: "UID", subtitle: "—", subtitleSelectable: true)
    private let atqaRow = actionRow(title: "ATQA / SAK", subtitle: "—")
    private let typeRow = actionRow(title: "Type", subtitle: "—")
    private let blocksLabel: Widget
    private let readButton: Widget
    private let saveButton: Widget
    private let cloneButton: Widget

    init(controller: ReaderController, toast: @escaping (String) -> Void) {
        blocksLabel = label("Read a card to populate blocks.", classes: ["mono", "caption"], selectable: true)
        readButton = button("Read full card") { }
        saveButton = button("Save .mfd") { }
        cloneButton = button("Clone to magic card") { }
        infoRows = preferencesGroup(title: "Card")
        super.init(controller: controller, toast: toast, title: "MIFARE Classic", icon: "application-certificate-symbolic")

        for row in [uidRow, atqaRow, typeRow] { groupAdd(infoRows, row) }

        let identify = gated(button("Identify") { [weak self] in self?.identify() })
        onSignal(readButton, "clicked") { [weak self] in self?.readCard() }
        onSignal(saveButton, "clicked") { [weak self] in self?.save() }
        onSignal(cloneButton, "clicked") { [weak self] in self?.clone() }

        let actions = card("Card", [
            hbox(spacing: 8, [identify, readButton, saveButton, cloneButton]),
            infoRows,
        ])
        let warning = label("Cloning writes the captured dump onto a blank or “magic” card. Use only on cards you own or are authorised to copy.",
                            classes: ["caption", "dim-label"], wrap: true)
        let blocks = card("Blocks", [scrollBox(blocksLabel, height: 320)])
        append(content, actions)
        append(content, warning)
        append(content, blocks)
    }

    private func identify() {
        controller.run("Identify") { try self.controller.device.mifareIdentify() } then: { info in
            self.cardInfo = info
            self.controller.append(.info, "Card UID \(hex(info.uid)) · \(info.kind) · SAK \(String(format: "%02X", info.sak))")
            self.refresh()
        }
    }

    private func readCard() {
        guard let info = cardInfo else { toast("Identify a card first"); return }
        controller.run("Read card") {
            try self.controller.device.mifareReadCard(info: info)
        } then: { dump in
            self.dump = dump
            let read = dump.blocks.filter { !$0.data.isEmpty }.count
            self.controller.append(.info, "Read \(read)/\(dump.blocks.count) blocks")
            setLabel(self.blocksLabel, self.renderBlocks(dump))
            self.refresh()
        }
    }

    private func save() {
        guard !dump.blocks.isEmpty else { return }
        let path = NSHomeDirectory() + "/cybnfc-dump.mfd"
        do {
            try dump.binary().write(to: URL(fileURLWithPath: path))
            toast("Saved dump to \(path)")
        } catch {
            toast("Could not save dump: \(error)")
        }
    }

    private func clone() {
        guard !dump.blocks.isEmpty else { toast("Read a card first"); return }
        let dump = self.dump
        controller.run("Clone to magic card") {
            try self.controller.device.mifareClone(dump, keyFor: { block in
                dump.blocks[block].keyA.map { [UInt8]($0) } ?? [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
            })
        } then: { _ in self.toast("Clone written — verify by reading the card again") }
    }

    private func renderBlocks(_ dump: MifareDump) -> String {
        dump.blocks.map { b in
            let value = b.data.isEmpty ? "—— unread ——" : hex(b.data)
            return String(format: "%3d  ", b.index) + value + (b.isSectorTrailer ? "   (trailer)" : "")
        }.joined(separator: "\n")
    }

    override func refresh() {
        super.refresh()
        let ready = controller.connected && !controller.busy
        setSensitive(readButton, ready && cardInfo != nil)
        setSensitive(saveButton, !dump.blocks.isEmpty)
        setSensitive(cloneButton, ready && !dump.blocks.isEmpty)
        if let c = cardInfo {
            setRowSubtitle(uidRow, hex(c.uid))
            setRowSubtitle(atqaRow, String(format: "%04X / %02X", c.atqa, c.sak))
            setRowSubtitle(typeRow, c.kind)
        }
    }
}
