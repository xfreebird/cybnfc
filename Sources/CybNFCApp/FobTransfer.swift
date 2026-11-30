import Foundation
import CybNFCKit

protocol FobReader: Sendable {
    func scanDoorFob() throws -> DoorFob?
    func writeDoorFob(_ fob: DoorFob) throws
}

extension CybDevice: FobReader {}

struct FobTransfer {
    var source: DoorFob?
    var destination: DoorFob?
    var destinationChecked = false
    var verified = false
    var activity: String?
    var error: String?
}

private struct FobTransferError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension AppModel {
    func readFobSource() {
        guard connected, !busy else { return }
        fobTransfer = FobTransfer(activity: "Reading source fob…")
        run("Read source fob") {
            guard let fob = try self.fobReader.scanDoorFob() else {
                throw FobTransferError("No 125 kHz door fob detected. Place the source fob flat in the center of the reader.")
            }
            return fob
        } then: { fob in
            self.fobTransfer = FobTransfer(source: fob)
        } onFailure: { error in
            self.finishFobFailure(error)
        }
    }

    func checkFobDestination() {
        guard connected, !busy, let source = fobTransfer.source else { return }
        fobTransfer = FobTransfer(source: source, activity: "Checking the destination…")
        run("Check fob destination") {
            try self.fobReader.scanDoorFob()
        } then: { present in
            if present == source {
                self.fobTransfer = FobTransfer(source: source,
                                               error: "The source fob is still on the reader. Swap it for the writable blank and check again.")
            } else {
                self.fobTransfer = FobTransfer(source: source, destination: present, destinationChecked: true)
            }
        } onFailure: { error in
            self.finishFobFailure(error)
        }
    }

    func writeFobDestination() {
        guard connected, !busy, !fobTransfer.verified, fobTransfer.destinationChecked,
              let source = fobTransfer.source else { return }
        fobTransfer.activity = "Writing and reading back the blank…"
        fobTransfer.error = nil
        run("Write and verify fob") {
            // The transport re-scans before writing and refuses while the source is present.
            try self.fobReader.writeDoorFob(source)
            guard let readBack = try self.fobReader.scanDoorFob() else {
                throw FobTransferError("The write was sent, but the blank did not respond. Keep it on the reader and check the destination again.")
            }
            guard readBack == source else {
                throw FobTransferError("Verification failed. The blank reports a different ID. Check the destination again before retrying.")
            }
            return readBack
        } then: { readBack in
            self.fobTransfer = FobTransfer(source: source, destination: readBack,
                                           destinationChecked: true, verified: true)
            self.append(.info, "Verified the cloned fob ID \(readBack.idHex) on the blank.")
        } onFailure: { error in
            self.finishFobFailure(error)
        }
    }

    func resetFobTransfer() {
        guard !busy else { return }
        fobTransfer = FobTransfer()
    }

    func useAnotherFobDestination() {
        guard !busy else { return }
        fobTransfer = FobTransfer(source: fobTransfer.source)
    }

    private func finishFobFailure(_ error: Error) {
        fobTransfer = FobTransfer(source: fobTransfer.source, error: Self.fobErrorText(error))
    }

    nonisolated private static func fobErrorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}