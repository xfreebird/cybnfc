import XCTest
@testable import CybNFCKit

final class NDEFStickerRecordTests: XCTestCase {
    func testTextAndURIInOneMessage() throws {
        var first = NDEF.text("Visitor information")
        first[first.startIndex] &= ~0x40
        var last = NDEF.uri("https://www.example.org/visitors")
        last[last.startIndex] &= ~0x80
        let content = try NDEF.stickerContent(first + last)
        XCTAssertEqual(content.preview, "Visitor information\nhttps://www.example.org/visitors")
        XCTAssertTrue(content.copyable)
    }

    func testLongRecordAndOptionalID() throws {
        let longText = String(repeating: "ñ", count: 150)
        XCTAssertEqual(try NDEF.stickerContent(NDEF.text(longText)).preview, longText)
        let identified = Data([0xD9, 0x01, 0x04, 0x03, 0x54, 0x61, 0x62, 0x63, 0x02, 0x65, 0x6E, 0x78])
        XCTAssertEqual(try NDEF.stickerContent(identified).preview, "x")
    }

    func testUTF16TextWithAndWithoutByteOrderMark() throws {
        let text: [[UInt8]] = [[0x03, 0xA9], [0xFE, 0xFF, 0x03, 0xA9], [0xFF, 0xFE, 0xA9, 0x03]]
        for encoded in text {
            let payload = [0x82, 0x65, 0x6E] as [UInt8]
            let record = Data([0xD1, 0x01, UInt8(payload.count + encoded.count), 0x54] + payload + encoded)
            XCTAssertEqual(try NDEF.stickerContent(record).preview, "Ω")
        }
    }

    func testRejectsPartialAndUnsupportedMessages() {
        let text = NDEF.text("Sample")
        let invalidMessages: [Data] = [
            Data(), text.dropLast(), text + text, Data([0x11]) + text.dropFirst(),
            Data([0xB1]) + text.dropFirst(), Data([0x91]) + text.dropFirst(),
            Data([0xC1, 1, 0xFF, 0xFF, 0xFF, 0xFF, 0x54]),
            Data([0xD1, 1, 2, 0x54, 0x03, 0x65]),
            Data([0xD1, 1, 4, 0x54, 0x82, 0x65, 0x6E, 0x01]),
            Data([0xD1, 1, 2, 0x55, 0x04, 0xFF]),
            Data([0xD1, 1, 1, 0x55, 0xFF]),
            NDEF.vcard(name: "Visitor")
        ]
        for message in invalidMessages {
            XCTAssertThrowsError(try NDEF.stickerContent(message))
        }
    }

    func testOnlyTheEditorsSingleWiFiRecordIsRecognized() throws {
        let wifi = NDEF.wifi(ssid: "Example", password: "example-passphrase")
        let content = try NDEF.stickerContent(wifi)
        XCTAssertFalse(content.copyable)
        XCTAssertEqual(content.preview, "Wi-Fi network settings")
        XCTAssertThrowsError(try NDEF.stickerContent(wifi.dropLast()))
        XCTAssertThrowsError(try NDEF.stickerContent(wifi + NDEF.text("extra")))
        var malformed = wifi
        malformed[malformed.count - "example-passphrase".utf8.count - 1] -= 1 // Bad WSC key length.
        XCTAssertThrowsError(try NDEF.stickerContent(malformed))
        let open = NDEF.wifi(ssid: "Example", password: "example-passphrase", auth: "OPEN")
        XCTAssertThrowsError(try NDEF.stickerContent(open))
        let tooLong = NDEF.wifi(ssid: "Example", password: String(repeating: "A", count: 256))
        XCTAssertThrowsError(try NDEF.stickerContent(tooLong))
    }
}
