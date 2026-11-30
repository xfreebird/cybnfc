import Combine
import XCTest
import CybNFCKit
@testable import CybNFCApp

/// Holds one synthetic NTAG213 image. The app runs its device work off the main thread.
private final class FixtureStickerReader: StickerReader, @unchecked Sendable {
    private let lock = NSLock()
    private var image = Data()
    private var reads = 0
    private var writes = 0
    private let discardWrites: Bool

    init(discardWrites: Bool = false) { self.discardWrites = discardWrites }

    var writeCount: Int { lock.withLock { writes } }
    var readCount: Int { lock.withLock { reads } }

    func present(_ number: UInt8, message: Data? = nil) {
        var bytes = Data(count: 45 * 4)
        let header: [UInt8] = [
            0x04, number, 0, 0x88 ^ 0x04 ^ number, 1, 2, 3, 4,
            4, 0x48, 0, 0, 0xE1, 0x10, 0x12, 0
        ]
        bytes.replaceSubrange(0..<16, with: header)
        let tlv = NDEF.tlv(message ?? Data())
        bytes.replaceSubrange(16..<(16 + tlv.count), with: tlv)
        bytes[41 * 4 + 3] = 0xFF
        lock.withLock { image = bytes }
    }

    func readType2Sticker() throws -> Type2Sticker {
        try lock.withLock {
            reads += 1
            return try Type2Sticker.parse(image)
        }
    }

    func writeType2Sticker(_ message: Data, to destination: Type2Sticker) throws {
        try lock.withLock {
            guard try Type2Sticker.parse(image) == destination else { throw StickerTransportError.destinationChanged }
            let (page, bytes) = try destination.pagesForWriting(message)
            writes += 1
            if !discardWrites {
                let offset = Int(page) * 4
                image.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
            }
        }
    }
}

final class StickerTransferTests: XCTestCase {
    @MainActor
    private func perform(_ action: () -> Void, on model: AppModel) async {
        let done = expectation(description: "Reader operation completes")
        let observation = model.$busy.dropFirst().filter { !$0 }.first().sink { _ in done.fulfill() }
        defer { observation.cancel() }
        action()
        await fulfillment(of: [done], timeout: 3)
    }

    @MainActor
    private func prepareDestination(using reader: FixtureStickerReader, message: Data) async -> AppModel {
        let model = AppModel(stickerReader: reader)
        model.connected = true
        reader.present(1, message: message)
        await perform(model.readStickerSource, on: model)
        XCTAssertEqual(model.stickerTransfer.source?.message, message)
        reader.present(2)
        await perform(model.checkStickerDestination, on: model)
        XCTAssertNotNil(model.stickerTransfer.destination)
        XCTAssertFalse(model.stickerTransfer.verified)
        XCTAssertEqual(reader.writeCount, 0)
        return model
    }

    @MainActor
    func testWritesSourceToReviewedDestinationAndVerifiesByReadingIt() async throws {
        let reader = FixtureStickerReader()
        let message = NDEF.text("Conference room")
        let model = await prepareDestination(using: reader, message: message)
        let expectedID = try XCTUnwrap(model.stickerTransfer.destination?.uid)
        await perform(model.writeStickerDestination, on: model)
        XCTAssertEqual(reader.writeCount, 1)
        XCTAssertTrue(model.stickerTransfer.verified)
        XCTAssertNil(model.stickerTransfer.error)
        XCTAssertEqual(model.stickerTransfer.destination?.uid, expectedID)
        XCTAssertEqual(model.stickerTransfer.destination?.message, message)
    }

    @MainActor
    func testSwappedDestinationRequiresAnotherReviewAndNeverWrites() async {
        let reader = FixtureStickerReader()
        let message = NDEF.text("Conference room")
        let model = await prepareDestination(using: reader, message: message)
        reader.present(3)
        await perform(model.writeStickerDestination, on: model)
        XCTAssertEqual(reader.writeCount, 0)
        XCTAssertFalse(model.stickerTransfer.verified)
        XCTAssertNil(model.stickerTransfer.destination)
        XCTAssertNotNil(model.stickerTransfer.error)
        XCTAssertEqual(model.stickerTransfer.source?.message, message)
    }

    @MainActor
    func testAcknowledgedWriteWithMismatchedReadBackCannotSucceed() async {
        let reader = FixtureStickerReader(discardWrites: true)
        let message = NDEF.uri("https://example.com")
        let model = await prepareDestination(using: reader, message: message)
        await perform(model.writeStickerDestination, on: model)
        XCTAssertEqual(reader.writeCount, 1)
        XCTAssertFalse(model.stickerTransfer.verified)
        XCTAssertNil(model.stickerTransfer.destination)
        XCTAssertNotNil(model.stickerTransfer.error)
        XCTAssertEqual(model.stickerTransfer.source?.message, message)
    }

    @MainActor
    func testBeginCloneUsesInspectedSourceAndRequiresFreshDestinationCheck() async throws {
        let reader = FixtureStickerReader()
        let model = await prepareDestination(using: reader, message: NDEF.text("Previous source"))
        await perform(model.writeStickerDestination, on: model)
        XCTAssertTrue(model.stickerTransfer.verified)

        reader.present(3, message: NDEF.uri("https://example.com"))
        let inspected = try reader.readType2Sticker()
        reader.present(4)
        let readsBefore = reader.readCount
        XCTAssertTrue(model.beginStickerClone(from: inspected))
        XCTAssertEqual(reader.readCount, readsBefore)
        XCTAssertEqual(reader.writeCount, 1)
        XCTAssertEqual(model.stickerTransfer.source, inspected)
        XCTAssertNil(model.stickerTransfer.destination)
        XCTAssertFalse(model.stickerTransfer.verified)
        XCTAssertNil(model.stickerTransfer.error)
        XCTAssertNil(model.stickerTransfer.activity)

        await perform(model.checkStickerDestination, on: model)
        XCTAssertEqual(model.stickerTransfer.destination, try reader.readType2Sticker())
        XCTAssertEqual(model.stickerTransfer.source, inspected)
        XCTAssertEqual(reader.writeCount, 1)
    }

    @MainActor
    func testBeginCloneRejectionsPreservePendingTransfer() async throws {
        let reader = FixtureStickerReader()
        let model = await prepareDestination(using: reader, message: NDEF.text("Pending source"))
        let pending = model.stickerTransfer
        reader.present(3)
        let empty = try reader.readType2Sticker()
        reader.present(4, message: NDEF.wifi(ssid: "Example", password: "example-passphrase"))
        let network = try reader.readType2Sticker()
        reader.present(5, message: NDEF.text("Another source"))
        let text = try reader.readType2Sticker()
        let cases = [(empty, true, false), (network, true, false),
                     (text, false, false), (text, true, true)]
        let readsBefore = reader.readCount
        for (candidate, connected, busy) in cases {
            model.connected = connected
            model.busy = busy
            XCTAssertFalse(model.beginStickerClone(from: candidate))
            XCTAssertEqual(model.stickerTransfer.source, pending.source)
            XCTAssertEqual(model.stickerTransfer.destination, pending.destination)
            XCTAssertEqual(model.stickerTransfer.verified, pending.verified)
            XCTAssertEqual(model.stickerTransfer.activity, pending.activity)
            XCTAssertEqual(model.stickerTransfer.error, pending.error)
        }
        XCTAssertEqual(reader.readCount, readsBefore)
        XCTAssertEqual(reader.writeCount, 0)
    }
}
