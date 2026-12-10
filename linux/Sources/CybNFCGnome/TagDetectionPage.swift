import CAdwaita
import CybNFCKit
import Foundation

/// Checks 125 kHz and 13.56 MHz NFC-A independently, with an optional two-tag comparison. The Linux
/// counterpart of the macOS `TagDetectionView`.
final class TagDetectionPage: BasePage {
    private let navigate: (Int) -> Void
    private var current: TagFrequencyReport?
    private var reference: TagFrequencyReport?

    private let scannerTitle: Widget
    private let scannerDetail: Widget
    private let scanButton: Widget
    private let compareCheck = checkButton("Compare another tag")
    private let resultsBox = vbox(spacing: 12)
    private let actionsBox = hbox(spacing: 12)

    init(controller: ReaderController, toast: @escaping (String) -> Void, navigate: @escaping (Int) -> Void) {
        self.navigate = navigate
        scannerTitle = label("", classes: ["title-3"], wrap: true)
        scannerDetail = label("", classes: ["dim-label"], wrap: true)
        scanButton = button("Detect tag", classes: ["suggested-action", "pill"]) { }
        super.init(controller: controller, toast: toast, title: "Tag detection", icon: "edit-find-symbolic")

        onSignal(scanButton, "clicked") { [weak self] in self?.scan() }
        onSignal(compareCheck, "toggled") { [weak self] in self?.toggleCompare() }

        let scannerCard = card(nil, [scannerTitle, scannerDetail, scanButton])
        let header = hbox(spacing: 8, [label("Frequency results", classes: ["title-4"]), compareCheck])
        gtk_widget_set_hexpand(resultsBox, 1)

        append(content, scannerCard)
        append(content, header)
        append(content, resultsBox)
        append(content, actionsBox)
        render()
    }

    private func scan() {
        guard !controller.busy else { return }
        guard controller.connected else { controller.connect(); return }
        current = nil
        render()
        controller.run("Detect tag frequencies") {
            self.controller.device.detectTagFrequencies()
        } then: { report in
            if self.controller.connected { self.current = report }
            self.render()
        }
    }

    private func toggleCompare() {
        let enabled = checkButtonActive(compareCheck)
        if enabled {
            guard reference == nil, let current else { return }
            reference = current
            self.current = nil
        } else if let reference {
            current = current ?? reference
            self.reference = nil
        }
        render()
    }

    private func render() {
        // Scanner copy.
        let (title, detail) = scannerCopy()
        setLabel(scannerTitle, title)
        setLabel(scannerDetail, detail)
        gtk_button_set_label(scanButton.cast(), scanTitle())
        setVisible(compareCheck, current != nil || reference != nil)

        // Band results.
        clearBox(resultsBox)
        append(resultsBox, bandCard("125 kHz", technology: "Low frequency",
                                    first: reference?.lowFrequency, latest: current?.lowFrequency))
        append(resultsBox, bandCard("13.56 MHz", technology: "NFC-A",
                                    first: reference?.nfcA, latest: current?.nfcA,
                                    firstModel: reference?.nfcModel, latestModel: current?.nfcModel))

        // Quick actions.
        clearBox(actionsBox)
        if controller.connected, let report = current {
            let door = report.lowFrequency == .detected
            let sticker = report.nfcA == .detected && ["NTAG213", "NTAG215", "NTAG216"].contains(report.nfcModel ?? "")
            if door { append(actionsBox, button("Clone door fob") { [weak self] in self?.navigate(1) }) }
            if sticker {
                append(actionsBox, button("Clone sticker content") { [weak self] in self?.navigate(2) })
                append(actionsBox, button("Write new content") { [weak self] in self?.navigate(3) })
            }
        }
        setVisible(actionsBox, gtk_widget_get_first_child(actionsBox) != nil)
    }

    private func bandCard(_ title: String, technology: String, first: TagBandResult?, latest: TagBandResult?,
                          firstModel: String? = nil, latestModel: String? = nil) -> Widget {
        var rows: [Widget] = [
            label(title, classes: ["title-4"]),
            label(technology, classes: ["caption", "dim-label"]),
        ]
        if let first {
            rows.append(readingRow(first, model: firstModel, tag: "First tag"))
            rows.append(readingRow(latest, model: latestModel, tag: "Second tag"))
        } else {
            rows.append(readingRow(latest, model: latestModel, tag: nil))
        }
        return card(nil, rows)
    }

    private func readingRow(_ result: TagBandResult?, model: String?, tag: String?) -> Widget {
        let text: String
        var detail: String? = model
        switch result {
        case .detected: text = "Detected"
        case .notDetected: text = "Not detected"; detail = nil
        case .inconclusive(let reason): text = "Inconclusive"; detail = reason
        case nil: text = controller.busy ? "Scanning…" : "Awaiting scan"; detail = nil
        }
        var items: [Widget] = []
        if let tag { items.append(label(tag, classes: ["caption", "dim-label"])) }
        items.append(label(text, classes: ["body"]))
        if let detail { items.append(label(detail, classes: ["caption", "dim-label"], wrap: true)) }
        return hbox(spacing: 10, items)
    }

    private func scannerCopy() -> (String, String) {
        if !controller.connected {
            if controller.busy { return ("Connecting to the reader", "Scanning will be available when the USB reader is ready.") }
            if let error = controller.connectionError { return ("Reader unavailable", error) }
            return ("Connect your reader", "Plug in the USB reader, then connect to start scanning.")
        }
        if controller.busy { return ("Scanning the tag…", "Keep the tag still while the reader checks both frequencies.") }
        if reference != nil {
            return current == nil
                ? ("Place the second tag", "Remove the first tag and place the second one flat on the reader.")
                : ("Comparison complete", "The two readings are shown below.")
        }
        guard let current else { return ("Place a tag on the reader", "Keep it flat and still until both frequency checks finish.") }
        switch (current.lowFrequency, current.nfcA) {
        case (.detected, _), (_, .detected): return ("Tag detected", "Review the frequencies below or compare a second tag.")
        case (.notDetected, .notDetected): return ("No response detected", "Center one tag on the reader and scan again.")
        default: return ("Scan inconclusive", "Review the reader feedback below, then reposition the tag and retry.")
        }
    }

    private func scanTitle() -> String {
        if !controller.connected { return controller.connectionError == nil ? "Connect reader" : "Retry connection" }
        if controller.busy { return "Detecting…" }
        if reference != nil { return current == nil ? "Detect second tag" : "Scan another tag" }
        return current == nil ? "Detect tag" : "Detect again"
    }

    override func refresh() {
        super.refresh()
        setSensitive(scanButton, !controller.busy)  // connect-or-scan handled in scan()
        render()
    }
}
