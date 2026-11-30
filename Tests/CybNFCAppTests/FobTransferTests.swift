import Combine
import XCTest
import CybNFCKit
@testable import CybNFCApp

/// Holds one synthetic 125 kHz fob (or silence). The app runs its device work off the main thread.
private final class FixtureFobReader: FobReader, @unchecked Sendable {
    private let lock = NSLock()
    private var present: DoorFob?
    private var writes = 0
    private let discardWrites: Bool

    init(discardWrites: Bool = false) { self.discardWrites = discardWrites }

    var writeCount: Int { lock.withLock { writes } }

    func present(_ fob: DoorFob?) { lock.withLock { present = fob } }

    func scanDoorFob() throws -> DoorFob? { lock.withLock { present } }

    func writeDoorFob(_ fob: DoorFob, validateDestination: (DoorFob?) throws -> Void) throws {
        try lock.withLock {
            if let present, present == fob { throw DoorFobError.sourceStillPresent }
            try validateDestination(present)
            writes += 1
            if !discardWrites { present = fob }
        }
    }
}

private func fob(mode: UInt8 = 0, customer: UInt32, number: UInt32) throws -> DoorFob {
    var bytes = [UInt8](repeating: 0, count: 24)
    bytes[0] = mode; bytes[1] = 1; bytes[2] = 1; bytes[20] = 1
    for (offset, word) in [(8, customer), (12, number)] {
        bytes[offset] = UInt8(word & 0xFF)
        bytes[offset + 1] = UInt8((word >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((word >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((word >> 24) & 0xFF)
    }
    return try XCTUnwrap(DoorFob.parse(finalRecord: Data(bytes), mode: mode))
}

final class FobTransferTests: XCTestCase {
    @MainActor
    private func perform(_ action: () -> Void, on model: AppModel) async {
        let done = expectation(description: "Reader operation completes")
        let observation = model.$busy.dropFirst().filter { !$0 }.first().sink { _ in done.fulfill() }
        defer { observation.cancel() }
        action()
        await fulfillment(of: [done], timeout: 3)
    }

    @MainActor
    private func prepareBlank(using reader: FixtureFobReader, source: DoorFob, blank: DoorFob?) async -> AppModel {
        let model = AppModel(fobReader: reader)
        model.connected = true
        reader.present(source)
        await perform(model.readFobSource, on: model)
        XCTAssertEqual(model.fobTransfer.source, source)
        reader.present(blank)
        await perform(model.checkFobDestination, on: model)
        XCTAssertTrue(model.fobTransfer.destinationChecked)
        XCTAssertFalse(model.fobTransfer.verified)
        XCTAssertEqual(reader.writeCount, 0)
        return model
    }

    @MainActor
    func testWritesSourceToCheckedBlankAndVerifiesByReadingIt() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let blank = try fob(customer: 0, number: 0x12345678)
        let model = await prepareBlank(using: reader, source: source, blank: blank)
        XCTAssertEqual(model.fobTransfer.destination, blank)
        await perform({ model.writeFobDestination(reviewed: model.fobTransfer) }, on: model)
        XCTAssertEqual(reader.writeCount, 1)
        XCTAssertTrue(model.fobTransfer.verified)
        XCTAssertNil(model.fobTransfer.error)
        XCTAssertEqual(model.fobTransfer.destination, source)
        XCTAssertFalse(model.log.contains { $0.text.contains(source.idHex) || $0.text.contains(blank.idHex) })
    }

    @MainActor
    func testSilentBlankCanBeCheckedAndCloned() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let model = await prepareBlank(using: reader, source: source, blank: nil)
        XCTAssertNil(model.fobTransfer.destination)
        await perform({ model.writeFobDestination(reviewed: model.fobTransfer) }, on: model)
        XCTAssertEqual(reader.writeCount, 1)
        XCTAssertTrue(model.fobTransfer.verified)
        XCTAssertEqual(model.fobTransfer.destination, source)
    }

    @MainActor
    func testConfirmingAnEarlierSilentDestinationCheckDoesNotWrite() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0, number: 123)
        let model = await prepareBlank(using: reader, source: source, blank: nil)
        let reviewed = model.fobTransfer

        await perform(model.checkFobDestination, on: model)
        XCTAssertTrue(model.fobTransfer.destinationChecked)
        XCTAssertNil(model.fobTransfer.destination)
        model.writeFobDestination(reviewed: reviewed)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.fobTransfer.verified)
        XCTAssertEqual(reader.writeCount, 0)
    }

    @MainActor
    func testSourceStillOnReaderIsRejectedAtCheckAndNeverWrites() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let model = AppModel(fobReader: reader)
        model.connected = true
        reader.present(source)
        await perform(model.readFobSource, on: model)
        await perform(model.checkFobDestination, on: model)
        XCTAssertFalse(model.fobTransfer.destinationChecked)
        XCTAssertNotNil(model.fobTransfer.error)
        XCTAssertEqual(reader.writeCount, 0)
        model.writeFobDestination(reviewed: model.fobTransfer)
        XCTAssertEqual(reader.writeCount, 0)
        XCTAssertFalse(model.fobTransfer.verified)
    }

    @MainActor
    func testSourceReturnedAfterReviewIsRefusedByTheTransport() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let blank = try fob(customer: 0, number: 0x12345678)
        let model = await prepareBlank(using: reader, source: source, blank: blank)
        reader.present(source)
        await perform({ model.writeFobDestination(reviewed: model.fobTransfer) }, on: model)
        XCTAssertEqual(reader.writeCount, 0)
        XCTAssertFalse(model.fobTransfer.verified)
        XCTAssertNotNil(model.fobTransfer.error)
        XCTAssertEqual(model.fobTransfer.source, source)
    }

    @MainActor
    func testChangedDestinationRequiresFreshReviewBeforeAnyWrite() async throws {
        let source = try fob(customer: 1, number: 100)
        let first = try fob(customer: 2, number: 200)
        let second = try fob(customer: 3, number: 300)
        let swaps: [(reviewed: DoorFob?, present: DoorFob?)] = [(first, second), (first, nil), (nil, second)]
        for swap in swaps {
            let reader = FixtureFobReader()
            let model = await prepareBlank(using: reader, source: source, blank: swap.reviewed)
            let reviewed = model.fobTransfer
            reader.present(swap.present)

            await perform({ model.writeFobDestination(reviewed: reviewed) }, on: model)

            XCTAssertEqual(reader.writeCount, 0)
            XCTAssertEqual(try reader.scanDoorFob(), swap.present)
            XCTAssertFalse(model.fobTransfer.destinationChecked)
            XCTAssertFalse(model.fobTransfer.verified)
            XCTAssertEqual(model.fobTransfer.source, source)
            XCTAssertNotNil(model.fobTransfer.error)
        }
    }

    @MainActor
    func testAcknowledgedWriteWithMismatchedReadBackCannotSucceed() async throws {
        let reader = FixtureFobReader(discardWrites: true)
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let blank = try fob(customer: 0, number: 0x12345678)
        let model = await prepareBlank(using: reader, source: source, blank: blank)
        await perform({ model.writeFobDestination(reviewed: model.fobTransfer) }, on: model)
        XCTAssertEqual(reader.writeCount, 1)
        XCTAssertFalse(model.fobTransfer.verified)
        XCTAssertNotNil(model.fobTransfer.error)
        XCTAssertEqual(model.fobTransfer.source, source)
    }

    @MainActor
    func testWriteRequiresACheckedDestination() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let model = AppModel(fobReader: reader)
        model.connected = true
        reader.present(source)
        await perform(model.readFobSource, on: model)
        reader.present(nil)
        model.writeFobDestination(reviewed: model.fobTransfer)
        XCTAssertEqual(reader.writeCount, 0)
        XCTAssertFalse(model.fobTransfer.verified)
    }

    @MainActor
    func testCloneAnotherBlankKeepsSourceAndRequiresFreshCheck() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let blank = try fob(customer: 0, number: 0x12345678)
        let model = await prepareBlank(using: reader, source: source, blank: blank)
        await perform({ model.writeFobDestination(reviewed: model.fobTransfer) }, on: model)
        XCTAssertTrue(model.fobTransfer.verified)

        model.useAnotherFobDestination()
        XCTAssertEqual(model.fobTransfer.source, source)
        XCTAssertNil(model.fobTransfer.destination)
        XCTAssertFalse(model.fobTransfer.destinationChecked)
        XCTAssertFalse(model.fobTransfer.verified)
        XCTAssertNil(model.fobTransfer.error)

        let nextBlank = try fob(customer: 0, number: 0x87654321)
        reader.present(nextBlank)
        await perform(model.checkFobDestination, on: model)
        XCTAssertEqual(model.fobTransfer.destination, nextBlank)
        await perform({ model.writeFobDestination(reviewed: model.fobTransfer) }, on: model)
        XCTAssertEqual(reader.writeCount, 2)
        XCTAssertTrue(model.fobTransfer.verified)
    }

    @MainActor
    func testResetClearsTheTransfer() async throws {
        let reader = FixtureFobReader()
        let source = try fob(customer: 0xAB, number: 0x89ABCDEF)
        let model = await prepareBlank(using: reader, source: source, blank: nil)
        model.resetFobTransfer()
        XCTAssertNil(model.fobTransfer.source)
        XCTAssertFalse(model.fobTransfer.destinationChecked)
        XCTAssertNil(model.fobTransfer.error)
    }

    @MainActor
    func testDisconnectedReaderNeverStartsWork() async throws {
        let reader = FixtureFobReader()
        let model = AppModel(fobReader: reader)
        model.connected = false
        model.readFobSource()
        model.checkFobDestination()
        model.writeFobDestination(reviewed: model.fobTransfer)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(reader.writeCount, 0)
        XCTAssertNil(model.fobTransfer.source)
    }
}
