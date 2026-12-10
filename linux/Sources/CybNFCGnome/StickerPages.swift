import CAdwaita
import CybNFCKit
import Foundation

struct StickerTransfer {
    var source: Type2Sticker?
    var destination: Type2Sticker?
    var verified = false
    var activity: String?
    var error: String?
}

/// Guided NTAG213/215/216 sticker clone: read source, check destination, write + verify. Reimplements
/// the macOS `StickerTransfer` orchestration on the Kit's `readType2Sticker` / `writeType2Sticker`.
final class StickerClonePage: BasePage {
    private var transfer = StickerTransfer()
    private var confirmingReplace = false
    private let steps = vbox(spacing: 12)

    init(controller: ReaderController, toast: @escaping (String) -> Void) {
        super.init(controller: controller, toast: toast, title: "Clone NFC sticker", icon: "edit-copy-symbolic")
        append(content, steps)
        render()
    }

    private func readSource() {
        guard controller.connected, !controller.busy else { return }
        transfer = StickerTransfer(activity: "Reading source sticker…")
        render()
        controller.run("Read source sticker") {
            let sticker = try self.controller.device.readType2Sticker()
            guard sticker.message != nil else {
                throw CloneError("No NDEF message was found. Place a sticker containing text or a link on the reader.")
            }
            guard sticker.hasCopyableContent else {
                throw CloneError("This sticker contains network settings. Choose a source with text or a link.")
            }
            return sticker
        } then: { sticker in
            self.transfer = StickerTransfer(source: sticker)
            self.render()
        } failure: { error in
            self.transfer = StickerTransfer(error: ReaderController.message(error))
            self.render()
        }
    }

    private func checkDestination() {
        guard controller.connected, !controller.busy, let source = transfer.source, let message = source.message else { return }
        confirmingReplace = false
        transfer = StickerTransfer(source: source, activity: "Checking destination sticker…")
        render()
        controller.run("Check destination sticker") {
            let destination = try self.controller.device.readType2Sticker()
            guard destination.uid != source.uid else {
                throw CloneError("The source sticker is still on the reader. Swap it for the destination and check again.")
            }
            _ = try destination.pagesForWriting(message)
            return destination
        } then: { destination in
            self.transfer = StickerTransfer(source: source, destination: destination)
            self.render()
        } failure: { error in
            self.transfer = StickerTransfer(source: source, error: ReaderController.message(error))
            self.render()
        }
    }

    private func write() {
        guard controller.connected, !controller.busy, !transfer.verified,
              let source = transfer.source, let message = source.message,
              let destination = transfer.destination, destination.uid != source.uid else { return }
        confirmingReplace = false
        transfer.activity = "Writing and reading back the destination…"
        transfer.error = nil
        render()
        controller.run("Write and verify sticker") {
            try self.controller.writeAndVerifySticker(message, to: destination)
        } then: { readBack in
            self.transfer = StickerTransfer(source: source, destination: readBack, verified: true)
            self.controller.append(.info, "Verified the NDEF message on the destination sticker.")
            self.render()
        } failure: { error in
            self.transfer = StickerTransfer(source: source, error: ReaderController.message(error))
            self.render()
        }
    }

    private func useAnotherDestination() {
        transfer = StickerTransfer(source: transfer.source)
        confirmingReplace = false
        render()
    }

    private func startOver() {
        transfer = StickerTransfer()
        confirmingReplace = false
        render()
    }

    private func render() { rebuildGated(renderSteps) }

    private func renderSteps() {
        // Adopt a source handed over from the sticker editor.
        if transfer.source == nil, let pending = controller.pendingCloneSource {
            controller.pendingCloneSource = nil
            transfer = StickerTransfer(source: pending)
        }
        clearBox(steps)
        append(steps, step1())
        append(steps, step2())
        append(steps, step3())
        if transfer.source != nil && !transfer.verified {
            append(steps, button("Start over", classes: ["flat"]) { [weak self] in self?.startOver() })
        }
    }

    private func step1() -> Widget {
        var items: [Widget] = [stepHeading(1, "Read the source sticker", done: transfer.source != nil)]
        if let source = transfer.source {
            items.append(stickerPreview(source, title: "Captured content"))
        } else if let activity = transfer.activity {
            items.append(activityRow(activity))
        } else {
            items.append(label("Place the sticker containing the text or link you want to clone on the reader.",
                               classes: ["dim-label"], wrap: true))
            if let error = transfer.error { items.append(errorRow(error)) }
            items.append(gated(button("Read source sticker", classes: ["suggested-action"]) { [weak self] in self?.readSource() }))
        }
        return card(nil, items)
    }

    private func step2() -> Widget {
        var items: [Widget] = [stepHeading(2, "Check the destination", done: transfer.destination != nil)]
        if let destination = transfer.destination {
            items.append(stickerPreview(destination, title: transfer.verified ? "Content read back" : "Current content"))
        } else if transfer.source != nil {
            if let activity = transfer.activity { items.append(activityRow(activity)) }
            items.append(label("Remove the source and place the destination sticker on the reader.",
                               classes: ["dim-label"], wrap: true))
            items.append(gated(button("Check destination", classes: ["suggested-action"]) { [weak self] in self?.checkDestination() }))
        } else {
            items.append(label("Swap stickers after reading the source.", classes: ["dim-label"], wrap: true))
        }
        return card(nil, items)
    }

    private func step3() -> Widget {
        var items: [Widget] = [stepHeading(3, "Write and verify the clone", done: transfer.verified)]
        if transfer.verified {
            items.append(label("✓ Clone verified", classes: ["success", "heading"]))
            items.append(hbox(spacing: 8, [
                gated(button("Clone to another sticker", classes: ["suggested-action"]) { [weak self] in self?.useAnotherDestination() }),
                gated(button("Start over") { [weak self] in self?.startOver() }),
            ]))
        } else if let destination = transfer.destination, transfer.source != nil {
            if let activity = transfer.activity {
                items.append(activityRow(activity))
            } else if confirmingReplace {
                items.append(label("Replace the current content on \(destination.model)? This erases the existing NDEF message.",
                                   classes: ["dim-label"], wrap: true))
                items.append(hbox(spacing: 8, [
                    gated(button("Replace and verify", classes: ["destructive-action"]) { [weak self] in self?.write() }),
                    button("Cancel") { [weak self] in self?.confirmingReplace = false; self?.render() },
                ]))
            } else {
                items.append(label("Keep the destination on the reader until the app reads back and verifies its content.",
                                   classes: ["dim-label"], wrap: true))
                let writeTitle = destination.requiresReplacement ? "Replace content…" : "Clone and verify"
                items.append(hbox(spacing: 8, [
                    gated(button(writeTitle, classes: ["suggested-action"]) { [weak self] in
                        guard let self else { return }
                        if destination.requiresReplacement { self.confirmingReplace = true; self.render() }
                        else { self.write() }
                    }),
                    gated(button("Change destination") { [weak self] in self?.useAnotherDestination() }),
                ]))
            }
        } else {
            items.append(label("Writing becomes available after the destination check.", classes: ["dim-label"], wrap: true))
        }
        return card(nil, items)
    }

    private func stickerPreview(_ sticker: Type2Sticker, title: String) -> Widget {
        card(nil, [
            hbox(spacing: 8, [label(title, classes: ["caption", "heading"]),
                              label("\(sticker.model) · \(sticker.message?.count ?? 0) bytes", classes: ["caption", "dim-label"])]),
            label(sticker.preview ?? (sticker.message == nil ? "Empty sticker" : "Existing NDEF message"),
                  classes: ["body"], wrap: true, selectable: true),
        ])
    }

    override func refresh() { render() }
}

// MARK: - NTAG editor

/// Write a link, text, or Wi-Fi settings to an NTAG213/215/216 sticker with read-back verification.
/// The Linux counterpart of the macOS `NtagView`.
final class StickerWritePage: BasePage {
    private enum Phase { case idle, verified, error(String) }

    private let navigate: (Int) -> Void
    private var destination: Type2Sticker?
    private var phase: Phase = .idle
    private var confirmingReplace = false

    private let kindURL = checkButton("URL", active: true)
    private let kindText = checkButton("Text")
    private let kindWiFi = checkButton("Wi-Fi")
    private let urlEntry = entry(placeholder: "https://example.com")
    private let textEntry = entry(placeholder: "Message")
    private let ssidEntry = entry(placeholder: "Network name (SSID)")
    private let pwEntry = entry(placeholder: "WPA2 password")
    private let draftIssue: Widget
    private let tail = vbox(spacing: 12)

    init(controller: ReaderController, toast: @escaping (String) -> Void, navigate: @escaping (Int) -> Void) {
        self.navigate = navigate
        draftIssue = label("", classes: ["caption", "dim-label"], wrap: true)
        super.init(controller: controller, toast: toast, title: "Write a sticker", icon: "document-edit-symbolic")

        gtk_check_button_set_group(kindText.cast(), kindURL.cast())
        gtk_check_button_set_group(kindWiFi.cast(), kindURL.cast())
        gtk_entry_set_visibility(pwEntry.cast(), 0)
        for b in [kindURL, kindText, kindWiFi] { onSignal(b, "toggled") { [weak self] in self?.updateDraft() } }
        for e in [urlEntry, textEntry, ssidEntry, pwEntry] { onSignal(e, "changed") { [weak self] in self?.updateDraft() } }

        let chooser = hbox(spacing: 8, [kindURL, kindText, kindWiFi])
        let fields = vbox(spacing: 8, [urlEntry, textEntry, ssidEntry, pwEntry])
        let step1 = card(nil, [stepHeading(1, "Choose what to write", done: false), chooser, fields, draftIssue])

        append(content, step1)
        append(content, tail)
        updateDraft()
    }

    private var currentKind: Int { checkButtonActive(kindText) ? 1 : (checkButtonActive(kindWiFi) ? 2 : 0) }

    /// The NDEF message for the current fields, or the reason it cannot be built yet (an empty
    /// reason means "nothing typed", which is not worth showing).
    private enum Draft { case message(Data), issue(String) }

    private func draftMessage() -> Draft {
        switch currentKind {
        case 1:
            let text = entryText(textEntry)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .issue("") }
            guard text.utf8.count <= 872 else { return .issue("This text is too long for an NTAG sticker.") }
            return .message(NDEF.text(text))
        case 2:
            let ssid = entryText(ssidEntry), password = entryText(pwEntry)
            if ssid.isEmpty && password.isEmpty { return .issue("") }
            guard NDEF.validWiFiCredentials(ssid: ssid, password: password) else {
                return .issue("Enter a network name of 1–32 bytes and a WPA2 password of 8–63 bytes or 64 hexadecimal digits.")
            }
            return .message(NDEF.wifi(ssid: ssid, password: password))
        default:
            let link = entryText(urlEntry).trimmingCharacters(in: .whitespacesAndNewlines)
            if link.isEmpty { return .issue("") }
            guard link.utf8.count <= 1024 else { return .issue("This link is too long for an NTAG sticker.") }
            guard link.contains(":"), link.contains("://") || link.hasPrefix("mailto:") || link.hasPrefix("tel:") else {
                return .issue("Enter a complete URL, such as https://example.com.")
            }
            return .message(NDEF.uri(link))
        }
    }

    private func updateDraft() {
        setVisible(urlEntry, currentKind == 0)
        setVisible(textEntry, currentKind == 1)
        setVisible(ssidEntry, currentKind == 2)
        setVisible(pwEntry, currentKind == 2)
        if case .verified = phase { phase = .idle }
        if case .error = phase { phase = .idle }
        if case .issue(let issue) = draftMessage() { setLabel(draftIssue, issue); setVisible(draftIssue, !issue.isEmpty) }
        else { setVisible(draftIssue, false) }
        renderTail()
    }

    private func inspect() {
        guard controller.connected, !controller.busy else { return }
        destination = nil
        phase = .idle
        confirmingReplace = false
        renderTail()
        controller.run("Inspect sticker") { try self.controller.device.readType2Sticker() } then: { sticker in
            self.destination = sticker
            self.renderTail()
        } failure: { error in
            self.phase = .error(ReaderController.message(error))
            self.renderTail()
        }
    }

    private func write() {
        guard controller.connected, !controller.busy, let destination,
              case .message(let message) = draftMessage() else { return }
        confirmingReplace = false
        controller.run("Write and verify sticker") {
            try self.controller.writeAndVerifySticker(message, to: destination)
        } then: { readBack in
            self.destination = readBack
            self.phase = .verified
            self.renderTail()
        } failure: { error in
            self.phase = .error(ReaderController.message(error))
            self.renderTail()
        }
    }

    private func renderTail() { rebuildGated(renderTailContent) }

    private func renderTailContent() {
        clearBox(tail)
        append(tail, inspectStep())
        append(tail, writeStep())
    }

    private func inspectStep() -> Widget {
        var items: [Widget] = [stepHeading(2, "Inspect the destination", done: destination != nil)]
        if let destination {
            items.append(destinationDetails(destination))
            if destination.hasCopyableContent, destination.message != nil {
                items.append(button("Clone this sticker") { [weak self] in
                    guard let self, let sticker = self.destination else { return }
                    self.controller.pendingCloneSource = sticker
                    self.navigate(2)
                })
            }
        } else {
            items.append(label("Place one writable NFC sticker on the reader to check its capacity and current content.",
                               classes: ["dim-label"], wrap: true))
        }
        if case .error(let message) = phase { items.append(errorRow(message)) }
        items.append(gated(button("Inspect sticker") { [weak self] in self?.inspect() }))
        return card(nil, items)
    }

    private func writeStep() -> Widget {
        var items: [Widget] = [stepHeading(3, "Write and verify", done: { if case .verified = phase { return true }; return false }())]
        let hasMessage: Bool = { if case .message = draftMessage() { return true }; return false }()
        if case .verified = phase {
            items.append(label("✓ Write verified. You can remove the sticker.", classes: ["success", "heading"]))
            items.append(gated(button("Inspect another sticker") { [weak self] in self?.inspect() }))
        } else if let destination, destination.canWrite, hasMessage {
            if confirmingReplace {
                items.append(label("Replace the current content on \(destination.model)? This erases the existing NDEF message.",
                                   classes: ["dim-label"], wrap: true))
                items.append(hbox(spacing: 8, [
                    gated(button("Replace and verify", classes: ["destructive-action"]) { [weak self] in self?.write() }),
                    button("Cancel") { [weak self] in self?.confirmingReplace = false; self?.renderTail() },
                ]))
            } else {
                items.append(label("Keep the sticker on the reader until the app confirms the content.",
                                   classes: ["dim-label"], wrap: true))
                let writeTitle = destination.requiresReplacement ? "Replace content…" : "Write and verify"
                items.append(gated(button(writeTitle, classes: ["suggested-action"]) { [weak self] in
                    guard let self else { return }
                    if destination.requiresReplacement { self.confirmingReplace = true; self.renderTail() }
                    else { self.write() }
                }))
            }
        } else {
            let hint: String
            if destination == nil { hint = "Inspect the destination before writing." }
            else if destination?.canWrite == false { hint = "Inspect a writable destination to continue." }
            else { hint = "Enter the content you want to write." }
            items.append(label(hint, classes: ["dim-label"], wrap: true))
        }
        return card(nil, items)
    }

    private func destinationDetails(_ destination: Type2Sticker) -> Widget {
        var items: [Widget] = [
            hbox(spacing: 8, [label(destination.model, classes: ["heading"]),
                              label("\(destination.capacity) bytes capacity", classes: ["caption", "dim-label"])]),
            label(destination.preview ?? "Empty sticker", classes: ["body"], wrap: true, selectable: true),
        ]
        if let reason = destination.writeRestriction { items.append(errorRow(reason)) }
        if destination.hasCopyableContent, let bytes = destination.message {
            items.append(label(monoHex(bytes), classes: ["mono", "caption"], wrap: true, selectable: true))
        }
        return card(nil, items)
    }

    override func refresh() {
        if !controller.connected {
            destination = nil
            phase = .idle
        }
        renderTail()
    }
}
