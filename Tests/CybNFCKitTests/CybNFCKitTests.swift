import XCTest
@testable import CybNFCKit

final class CybNFCKitTests: XCTestCase {
    // Frame round-trips against the live-captured GET_VER exchange.
    func testEncodeGetVer() {
        let f = CybFrame.encode(command: 0x0054, data: Data([0x00]))
        XCTAssertEqual(hex(f), "550054000100FF00")
    }

    func testParseLiveVersionReply() {
        // The H00S02 unit's reply payload: "H00S02" + zero padding + feature byte 0x01 (17 bytes).
        let payload = Data([0x48,0x30,0x30,0x53,0x30,0x32] + [UInt8](repeating: 0, count: 10) + [0x01])
        let wire = CybFrame.encode(command: 0x0054, data: payload)
        // Device appended checksum E7 18 (= ~x, x with x = 0x18) — match our encoder exactly.
        XCTAssertEqual(wire.suffix(2).map { String(format: "%02X", $0) }.joined(), "E718")
        let parsed = CybFrame.parse(wire)
        XCTAssertEqual(parsed?.frame.command, 0x0054)
        XCTAssertTrue(parsed?.frame.checksumOK ?? false)
        let model = String(decoding: parsed!.frame.data.prefix { $0 != 0 }, as: UTF8.self)
        XCTAssertEqual(model, "H00S02")
    }

    func testChecksumSpanQuirk() {
        // > 255-byte payloads checksum only (len & 0xFF) bytes, matching the firmware.
        XCTAssertEqual(CybFrame.checksumSpan(0x530), 0x30)
        XCTAssertEqual(CybFrame.checksumSpan(17), 17)
    }

    func testParseResyncsPastJunk() {
        let wire = Data([0xAA, 0xBB, 0x55, 0x00, 0x54, 0x00, 0x01, 0x00, 0xFF, 0x00])
        XCTAssertEqual(CybFrame.parse(wire)?.frame.command, 0x0054)
    }

    func testNDEFUriPrefix() {
        let r = NDEF.uri("https://example.com")
        // type 'U', payload starts with prefix index 0x04 (https://) then "example.com"
        XCTAssertTrue(r.contains(0x55))
        XCTAssertTrue(String(decoding: r, as: UTF8.self).contains("example.com"))
    }

    func testNDEFTlvWrap() {
        let msg = Data([0xD1, 0x01, 0x01, 0x55, 0x00])
        let tlv = NDEF.tlv(msg)
        XCTAssertEqual(tlv.first, 0x03)
        XCTAssertEqual(tlv[1], UInt8(msg.count))
        XCTAssertEqual(tlv.last, 0xFE)
    }
}
