import Foundation
import CybNFCKit

protocol StickerReader: Sendable {
    func readType2Sticker() throws -> Type2Sticker
    func writeType2Sticker(_ message: Data, to destination: Type2Sticker) throws
}

extension CybDevice: StickerReader {}

struct StickerTransfer {
    var source: Type2Sticker?
    var destination: Type2Sticker?
    var verified = false
    var activity: String?
    var error: String?
}

private struct StickerTransferError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension AppModel {
    func beginStickerClone(from source: Type2Sticker) -> Bool {
        guard connected, !busy, source.message != nil, source.hasCopyableContent else { return false }
        stickerTransfer = StickerTransfer(source: source)
        return true
    }

    func readStickerSource() {
        guard connected, !busy else { return }
        stickerTransfer = StickerTransfer(activity: "Reading source sticker…")
        run("Read source sticker") {
            let sticker = try self.stickerReader.readType2Sticker()
            guard sticker.message != nil else {
                throw StickerTransferError("This sticker is empty. Place a sticker containing text or a link on the reader.")
            }
            guard sticker.hasCopyableContent else {
                throw StickerTransferError("This sticker contains network settings. Choose a source with text or a link.")
            }
            return sticker
        } then: { sticker in
            self.stickerTransfer = StickerTransfer(source: sticker)
        } onFailure: { error in
            self.finishStickerFailure(error)
        }
    }

    func checkStickerDestination() {
        guard connected, !busy, let source = stickerTransfer.source, let message = source.message else { return }
        stickerTransfer = StickerTransfer(source: source, activity: "Checking destination sticker…")
        run("Check destination sticker") {
            let destination = try self.stickerReader.readType2Sticker()
            guard destination.uid != source.uid else {
                throw StickerTransferError("The source sticker is still on the reader. Swap it for the destination and check again.")
            }
            _ = try destination.pagesForWriting(message)
            return destination
        } then: { destination in
            self.stickerTransfer = StickerTransfer(source: source, destination: destination)
        } onFailure: { error in
            self.finishStickerFailure(error)
        }
    }

    func writeStickerDestination() {
        guard connected, !busy, !stickerTransfer.verified,
              let source = stickerTransfer.source, let message = source.message,
              let destination = stickerTransfer.destination, destination.uid != source.uid else { return }

        stickerTransfer.activity = "Writing and reading back the destination…"
        stickerTransfer.error = nil
        run("Write and verify sticker") {
            try self.writeAndVerifySticker(message, to: destination)
        } then: { readBack in
            self.stickerTransfer = StickerTransfer(source: source, destination: readBack, verified: true)
            self.append(.info, "Verified the NDEF message on the destination sticker.")
        } onFailure: { error in
            self.finishStickerFailure(error)
        }
    }

    func resetStickerTransfer() {
        guard !busy else { return }
        stickerTransfer = StickerTransfer()
    }

    func useAnotherDestination() {
        guard !busy else { return }
        stickerTransfer = StickerTransfer(source: stickerTransfer.source)
    }

    private func finishStickerFailure(_ error: Error) {
        stickerTransfer = StickerTransfer(source: stickerTransfer.source, error: Self.stickerErrorText(error))
    }

    nonisolated func writeAndVerifySticker(_ message: Data, to destination: Type2Sticker) throws -> Type2Sticker {
        do {
            // The transport re-reads the destination before sending any pages.
            try stickerReader.writeType2Sticker(message, to: destination)
        } catch StickerTransportError.destinationChanged {
            throw StickerTransferError("The destination changed. Check it again to review its current content.")
        } catch {
            throw StickerTransferError("The reader could not confirm the write. Check the destination before retrying. \(Self.stickerErrorText(error))")
        }
        let readBack: Type2Sticker
        do {
            readBack = try stickerReader.readType2Sticker()
        } catch {
            throw StickerTransferError("The write was sent, but read-back failed. Keep the destination on the reader and check it again. \(Self.stickerErrorText(error))")
        }
        guard readBack.uid == destination.uid, readBack.message == message else {
            throw StickerTransferError("Verification failed. Check the destination again before retrying.")
        }
        return readBack
    }

    nonisolated private static func stickerErrorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}
