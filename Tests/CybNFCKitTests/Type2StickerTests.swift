import XCTest
@testable import CybNFCKit

final class Type2StickerTests: XCTestCase {
    // Synthetic page images with the documented NTAG factory layout.
    private func sticker(size: UInt8 = 0x12, message: Data? = nil) -> Data {
        let lockPage: Int
        switch size {
        case 0x12: lockPage = 0x28
        case 0x3E: lockPage = 0x82
        default: lockPage = 0xE2
        }
        var bytes = Data(count: (lockPage + 5) * 4)
        bytes.replaceSubrange(0..<16, with: [
            0x04, 0x11, 0x22, 0xBF, 0x33, 0x44, 0x55, 0x66,
            0x44, 0x48, 0x00, 0x00, 0xE1, 0x10, size, 0x00
        ] as [UInt8])
        var contents = size == 0x12 ? Data([0x01, 0x03, 0xA0, 0x0C, 0x34]) : Data()
        contents.append(NDEF.tlv(message ?? Data()))
        bytes.replaceSubrange(16..<(16 + contents.count), with: contents)
        bytes[(lockPage + 1) * 4 + 3] = 0xFF // AUTH0 disabled
        return bytes
    }

    func testFactoryDestinationKeepsLockControlTLV() throws {
        var bytes = sticker()
        let destination = try Type2Sticker.parse(bytes)
        XCTAssertNil(destination.message)
        XCTAssertNil(destination.preview)
        XCTAssertFalse(destination.requiresReplacement)
        XCTAssertFalse(destination.hasCopyableContent)
        XCTAssertTrue(destination.canWrite)
        XCTAssertEqual(destination.model, "NTAG213")
        XCTAssertEqual(destination.capacity, 144)
        let message = NDEF.uri("https://example.com")
        let write = try destination.pagesForWriting(message)
        XCTAssertEqual(write.startPage, 5)
        XCTAssertEqual(write.pages.first, 0x34)
        let start = Int(write.startPage) * 4
        bytes.replaceSubrange(start..<(start + write.pages.count), with: write.pages)
        let result = try Type2Sticker.parse(bytes)
        XCTAssertEqual(result.uid, destination.uid)
        XCTAssertEqual(result.message, message)
        XCTAssertTrue(result.hasCopyableContent)
        XCTAssertTrue(result.preview?.contains("https://example.com") == true)
    }

    func testWiFiEditorWriteAndVerify() throws {
        var bytes = sticker()
        let destination = try Type2Sticker.parse(bytes)
        let message = NDEF.wifi(ssid: "Example", password: "example-passphrase")
        let write = try destination.pagesForWriting(message)
        let offset = Int(write.startPage) * 4
        bytes.replaceSubrange(offset..<(offset + write.pages.count), with: write.pages)
        let result = try Type2Sticker.parse(bytes)
        XCTAssertEqual(result.message, message)
        XCTAssertFalse(result.hasCopyableContent)
        XCTAssertEqual(result.preview, "Wi-Fi network settings")
        let replacement = try result.pagesForWriting(NDEF.text("Lobby"))
        bytes.replaceSubrange(offset..<(offset + replacement.pages.count), with: replacement.pages)
        XCTAssertNil(bytes.range(of: Data("example-passphrase".utf8)))
        XCTAssertTrue(try Type2Sticker.parse(bytes).hasCopyableContent)
    }

    func testRetryClearsDataHiddenByAnInterruptedWiFiReplacement() throws {
        let password = "test-passphrase"
        var image = sticker(message: NDEF.wifi(ssid: "Example", password: password))
        let original = try Type2Sticker.parse(image)
        let newMessage = NDEF.text("Lobby")
        let planned = try original.pagesForWriting(newMessage)

        // Stop after the reader's first write packet, while the previous body is still present.
        var info = Data(count: 64)
        info[4] = 2
        info[42] = 4
        let packets = try StickerReaderInfo(info).writePackets(
            startPage: planned.startPage, pages: planned.pages, typeOffset: original.ndefTypeOffsetInFirstPage
        )
        let first = try XCTUnwrap(packets.first)
        let offset = Int(planned.startPage) * 4
        XCTAssertEqual(first.range.count, 1)
        let headerOffset = 0x30 + offset
        image.replaceSubrange(offset..<offset + 4, with: first.payload[headerOffset..<headerOffset + 4])
        let interrupted = try Type2Sticker.parse(image)
        XCTAssertNil(interrupted.message)
        XCTAssertTrue(interrupted.requiresReplacement)
        XCTAssertFalse(interrupted.preview?.contains(password) == true)
        let keyRange = try XCTUnwrap(image.range(of: Data(password.utf8)))
        var changed = image
        changed[keyRange.lowerBound] ^= 1
        XCTAssertNotEqual(interrupted, try Type2Sticker.parse(changed))

        let retry = try interrupted.pagesForWriting(newMessage)
        XCTAssertEqual(retry.startPage, planned.startPage)
        let shortWrite = try Type2Sticker.parse(sticker()).pagesForWriting(newMessage)
        var missedTail = image
        missedTail.replaceSubrange(offset..<offset + shortWrite.pages.count, with: shortWrite.pages)
        let partial = try Type2Sticker.parse(missedTail)
        XCTAssertEqual(partial.message, newMessage)
        XCTAssertFalse(partial.verifiesWrite(of: newMessage, to: interrupted))

        XCTAssertLessThanOrEqual(offset + retry.pages.count, 16 + original.capacity)
        image.replaceSubrange(offset..<offset + retry.pages.count, with: retry.pages)
        XCTAssertNil(image.range(of: Data(password.utf8)))
        XCTAssertTrue(try Type2Sticker.parse(image).verifiesWrite(of: newMessage, to: interrupted))
    }

    func testReplacingAnActiveRecordPreservesUnrelatedDataAfterIt() throws {
        var image = sticker(message: NDEF.text("Original"))
        let lastUserByte = 16 + 144 - 1
        image[lastUserByte] = 0x45
        let destination = try Type2Sticker.parse(image)
        let write = try destination.pagesForWriting(NDEF.text("New"))
        XCTAssertLessThanOrEqual(Int(write.startPage) * 4 + write.pages.count, lastUserByte)
    }

    func testPhysicalBoundsAndExtendedLength() throws {
        let message = NDEF.text(String(repeating: "A", count: 300))
        let source = try Type2Sticker.parse(sticker(size: 0x6D, message: message))
        XCTAssertEqual(source.message, message)
        XCTAssertEqual(source.capacity, 872)
        let large = try Type2Sticker.parse(sticker(size: 0x3E))
        XCTAssertEqual(large.capacity, 496)
        XCTAssertTrue(large.canStore(message))
        let small = try Type2Sticker.parse(sticker())
        XCTAssertFalse(small.canStore(message))
        XCTAssertThrowsError(try small.pagesForWriting(message))
        XCTAssertFalse(large.canStore(NDEF.wifi(ssid: "lab", password: "fixture")))
    }

    func testTerminatorIsOmittedOnlyWhenTheMessageFillsTheDataArea() throws {
        // NTAG213 has a factory lock TLV and a short message length. NTAG215 uses an extended length.
        let fixtures: [(size: UInt8, textLength: Int)] = [(0x12, 130), (0x3E, 482)]
        for (size, textLength) in fixtures {
            var image = sticker(size: size)
            let destination = try Type2Sticker.parse(image)
            let text = String(repeating: "A", count: textLength)
            let message = NDEF.text(text)
            let exact = try destination.pagesForWriting(message)
            let start = Int(exact.startPage) * 4
            XCTAssertEqual(start + exact.pages.count, 16 + destination.capacity)
            XCTAssertEqual(exact.pages.last, 0x41)
            image.replaceSubrange(start..<(start + exact.pages.count), with: exact.pages)
            XCTAssertEqual(try Type2Sticker.parse(image).message, message)

            let shorter = try destination.pagesForWriting(NDEF.text(String(text.dropLast())))
            XCTAssertEqual(shorter.pages.last, 0xFE)
            XCTAssertThrowsError(try destination.pagesForWriting(NDEF.text(text + "A")))
        }
    }

    func testPartialIdentityAndUnknownLayoutsAreRejected() throws {
        let allowed = sticker()
        XCTAssertThrowsError(try Type2Sticker.parse(Data([0])))
        XCTAssertThrowsError(try Type2Sticker.parse(Data([0, 0, 0, 0]) + allowed))
        XCTAssertThrowsError(try Type2Sticker.parse(allowed.prefix(48)))
        for index in [3, 8, 12, 13, 14, 15, 18] {
            var invalid = allowed
            invalid[index] ^= 0x10
            XCTAssertThrowsError(try Type2Sticker.parse(invalid), "offset \(index)")
        }
        var badLength = allowed
        badLength[22] = 0xF0
        XCTAssertThrowsError(try Type2Sticker.parse(badLength))
        XCTAssertThrowsError(try Type2Sticker.parse(sticker(message: NDEF.wifi(ssid: "lab", password: "fixture"))))
    }

    func testReadOnlyAndUnconfirmedAccessCanBeReadButCannotBeWritten() throws {
        let message = NDEF.text("Lobby")
        let original = sticker(message: message)
        let lock = 0x28 * 4
        let config = lock + 4
        for (offset, value) in [(15, UInt8(0x0F)), (10, 0x10), (lock, 1), (config + 3, 4), (config, 0xC0)] {
            var protected = original
            protected[offset] = value
            let snapshot = try Type2Sticker.parse(protected)
            XCTAssertEqual(snapshot.message, message)
            XCTAssertNotNil(snapshot.writeRestriction)
            XCTAssertFalse(snapshot.canStore(message))
        }
        let partial = try Type2Sticker.parse(original.prefix(160))
        XCTAssertEqual(partial.message, message)
        XCTAssertFalse(partial.canWrite)
        var privateData = original
        privateData[config + 3] = 4
        privateData[config + 4] = 0x80
        XCTAssertThrowsError(try Type2Sticker.parse(privateData))
    }
}
