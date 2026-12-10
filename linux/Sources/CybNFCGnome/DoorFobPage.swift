import CAdwaita
import CybNFCKit
import Foundation

struct FobTransfer {
    var source: DoorFob?
    var destination: DoorFob?
    var destinationCheckID: UUID?
    var destinationChecked: Bool { destinationCheckID != nil }
    var verified = false
    var activity: String?
    var error: String?
}

/// Guided 125 kHz EM4100 / HID Prox fob clone: read source, check destination, write + verify.
/// Reimplements the macOS `FobTransfer` orchestration on the Kit's `scanDoorFob` / `writeDoorFob`.
final class DoorFobPage: BasePage {
    private var transfer = FobTransfer()
    private var confirmingWrite = false
    private let steps = vbox(spacing: 12)

    init(controller: ReaderController, toast: @escaping (String) -> Void) {
        super.init(controller: controller, toast: toast, title: "Clone door fob", icon: "dialog-password-symbolic")
        let note = label("Only clone fobs you own or are explicitly authorised to copy. The blank must be a writable T5577 or EM4305 tag.",
                         classes: ["caption", "dim-label"], wrap: true)
        append(content, steps)
        append(content, note)
        render()
    }

    // MARK: steps

    private func readSource() {
        guard controller.connected, !controller.busy else { return }
        transfer = FobTransfer(activity: "Reading source fob…")
        render()
        controller.run("Read source fob") {
            guard let fob = try self.controller.device.scanDoorFob() else {
                throw CloneError("No 125 kHz door fob detected. Place the source fob flat in the center of the reader.")
            }
            return fob
        } then: { fob in
            self.transfer = FobTransfer(source: fob)
            self.render()
        } failure: { error in
            self.transfer = FobTransfer(error: ReaderController.message(error))
            self.render()
        }
    }

    private func checkDestination() {
        guard controller.connected, !controller.busy, let source = transfer.source else { return }
        confirmingWrite = false
        transfer = FobTransfer(source: source, activity: "Checking the destination…")
        render()
        controller.run("Check fob destination") {
            try self.controller.device.scanDoorFob()
        } then: { present in
            if present == source {
                self.transfer = FobTransfer(source: source,
                                            error: "The source fob is still on the reader. Swap it for the writable blank and check again.")
            } else {
                self.transfer = FobTransfer(source: source, destination: present, destinationCheckID: UUID())
            }
            self.render()
        } failure: { error in
            self.transfer = FobTransfer(source: source, error: ReaderController.message(error))
            self.render()
        }
    }

    private func write() {
        guard controller.connected, !controller.busy, !transfer.verified,
              let source = transfer.source, transfer.destinationChecked else { return }
        let reviewedDestination = transfer.destination
        let checkID = transfer.destinationCheckID
        confirmingWrite = false
        transfer.activity = "Writing and reading back the blank…"
        transfer.error = nil
        render()
        controller.run("Write and verify fob") {
            try self.controller.device.writeDoorFob(source) { present in
                guard present == reviewedDestination else {
                    throw CloneError("The destination changed after you checked it. Check it again before writing.")
                }
            }
            guard let readBack = try self.controller.device.scanDoorFob() else {
                throw CloneError("The write was sent, but the blank did not respond. Keep it on the reader and check the destination again.")
            }
            guard readBack == source else {
                throw CloneError("Verification failed. The blank reports a different ID. Check the destination again before retrying.")
            }
            return readBack
        } then: { readBack in
            self.transfer = FobTransfer(source: source, destination: readBack, destinationCheckID: checkID, verified: true)
            self.controller.append(.info, "The ID read back matched the source fob.")
            self.render()
        } failure: { error in
            self.transfer = FobTransfer(source: source, error: ReaderController.message(error))
            self.render()
        }
    }

    private func useAnotherDestination() {
        transfer = FobTransfer(source: transfer.source)
        confirmingWrite = false
        render()
    }

    private func startOver() {
        transfer = FobTransfer()
        confirmingWrite = false
        render()
    }

    // MARK: rendering

    private func render() { rebuildGated(renderSteps) }

    private func renderSteps() {
        clearBox(steps)
        append(steps, step1())
        append(steps, step2())
        append(steps, step3())
        if transfer.source != nil && !transfer.verified {
            append(steps, button("Start over", classes: ["flat"]) { [weak self] in self?.startOver() })
        }
    }

    private func step1() -> Widget {
        let done = transfer.source != nil
        var items: [Widget] = [stepHeading(1, "Read the source fob", done: done)]
        if let source = transfer.source {
            items.append(fobPreview(source, title: "Captured fob"))
        } else if let activity = transfer.activity {
            items.append(activityRow(activity))
        } else {
            items.append(label("Place the 125 kHz door fob you want to clone flat in the center of the reader.",
                               classes: ["dim-label"], wrap: true))
            if let error = transfer.error { items.append(errorRow(error)) }
            items.append(gated(button("Read source fob", classes: ["suggested-action"]) { [weak self] in self?.readSource() }))
        }
        return card(nil, items)
    }

    private func step2() -> Widget {
        let done = transfer.destinationChecked
        var items: [Widget] = [stepHeading(2, "Check the destination", done: done)]
        if transfer.destinationChecked {
            if let destination = transfer.destination {
                items.append(fobPreview(destination, title: transfer.verified ? "ID read back" : "Destination at last check"))
            } else {
                items.append(label("No fob responded. The reader could not confirm a destination is present.",
                                   classes: ["dim-label"], wrap: true))
            }
            if !transfer.verified {
                items.append(hbox(spacing: 8, [
                    gated(button("Check again") { [weak self] in self?.checkDestination() }),
                    gated(button("Change destination") { [weak self] in self?.useAnotherDestination() }),
                ]))
            }
        } else if transfer.source != nil {
            if let activity = transfer.activity, transfer.destination == nil, !transfer.destinationChecked {
                items.append(activityRow(activity))
            }
            items.append(label("Remove the source fob. Place a writable T5577 or EM4305 blank on the reader and check it.",
                               classes: ["dim-label"], wrap: true))
            items.append(gated(button("Check destination", classes: ["suggested-action"]) { [weak self] in self?.checkDestination() }))
        } else {
            items.append(label("Swap fobs after reading the source.", classes: ["dim-label"], wrap: true))
        }
        return card(nil, items)
    }

    private func step3() -> Widget {
        var items: [Widget] = [stepHeading(3, "Write and verify the fob ID", done: transfer.verified)]
        if transfer.verified {
            items.append(label("✓ Fob ID matched", classes: ["success", "heading"]))
            items.append(hbox(spacing: 8, [
                gated(button("Clone another blank", classes: ["suggested-action"]) { [weak self] in self?.useAnotherDestination() }),
                gated(button("Start over") { [weak self] in self?.startOver() }),
            ]))
        } else if transfer.destinationChecked, transfer.source != nil {
            if let activity = transfer.activity {
                items.append(activityRow(activity))
            } else if confirmingWrite {
                items.append(label("Write the source ID to this blank? The write overwrites whatever is on the blank.",
                                   classes: ["dim-label"], wrap: true))
                items.append(hbox(spacing: 8, [
                    gated(button("Confirm clone", classes: ["destructive-action"]) { [weak self] in self?.write() }),
                    button("Cancel") { [weak self] in self?.confirmingWrite = false; self?.render() },
                ]))
            } else {
                items.append(label("Keep the blank on the reader until the app reads back and verifies its ID.",
                                   classes: ["dim-label"], wrap: true))
                items.append(hbox(spacing: 8, [
                    gated(button("Clone and verify", classes: ["suggested-action"]) { [weak self] in self?.confirmingWrite = true; self?.render() }),
                    gated(button("Change destination") { [weak self] in self?.useAnotherDestination() }),
                ]))
            }
        } else {
            items.append(label("Writing becomes available after the destination check.", classes: ["dim-label"], wrap: true))
        }
        return card(nil, items)
    }

    private func fobPreview(_ fob: DoorFob, title: String) -> Widget {
        let detail = fob.kind == .em4100 ? "Customer \(fob.customer)" : "Facility \(fob.customer)"
        return card(nil, [
            hbox(spacing: 8, [label(title, classes: ["caption", "heading"]),
                              label("\(fob.kind.label) · 125 kHz", classes: ["caption", "dim-label"])]),
            hbox(spacing: 10, [label("Fob ID", classes: ["dim-label"]), label(fob.idHex, classes: ["mono"], selectable: true)]),
            label("\(detail) · Card number \(fob.number)", classes: ["caption", "dim-label"]),
            label(monoHex(fob.record), classes: ["mono", "caption"], wrap: true, selectable: true),
        ])
    }

    override func refresh() { render() }
}

// Shared step/activity/error widgets used by the guided pages.
func stepHeading(_ number: Int, _ title: String, done: Bool) -> Widget {
    let marker = done ? "✓" : "\(number)"
    return hbox(spacing: 10, [
        label(marker, classes: done ? ["success", "heading"] : ["accent", "heading"]),
        label(title, classes: ["title-4"]),
    ])
}

func activityRow(_ text: String) -> Widget {
    let spinner = gtk_spinner_new()!
    gtk_spinner_start(spinner.opaque)
    return hbox(spacing: 8, [spinner, label(text, classes: ["dim-label"])])
}

func errorRow(_ text: String) -> Widget {
    hbox(spacing: 8, [image("dialog-warning-symbolic", size: 16), label(text, classes: ["caption"], wrap: true, selectable: true)])
}
