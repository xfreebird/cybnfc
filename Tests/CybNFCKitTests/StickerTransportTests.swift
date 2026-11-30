import XCTest
@testable import CybNFCKit

final class StickerTransportTests: XCTestCase {
    private let sampleUID = Data([4, 1, 2, 3, 4, 5, 6])

    private func public215Dump() -> Data {
        var reply = Data(count: 0x504)
        reply.replaceSubrange(4..<13, with: [4, 1, 2, 0x8F, 3, 4, 5, 6, 4])
        reply.replaceSubrange(16..<20, with: [0xE1, 0x10, 0x3E, 0])
        reply[4 + 131 * 4] = 0x04
        reply[4 + 131 * 4 + 3] = 0xFF
        reply.replaceSubrange(0x404..<0x404 + 135, with: repeatElement(UInt8(1), count: 135))
        reply[0x404 + 135] = 3
        return reply
    }

    func testUnknownMetadataFallbackRequiresExactProfileAndPublicSelection() throws {
        var info = Data(count: 64)
        info[0] = 4
        info[4] = 5
        XCTAssertTrue(PublicNTAG215.needsIdentification(info))
        XCTAssertFalse(PublicNTAG215.needsIdentification(info + Data([0])))
        info[42] = 4
        XCTAssertFalse(PublicNTAG215.needsIdentification(info))
        info[42] = 0
        info[0] = 0
        XCTAssertFalse(PublicNTAG215.needsIdentification(info))

        var selection = Data(count: 19)
        selection[0] = 1
        selection.replaceSubrange(2..<9, with: sampleUID)
        selection[12] = 7
        selection[13] = 0x44
        XCTAssertEqual(try PublicNTAG215.selectedUID(selection), sampleUID)
        selection[15] = 0x08
        XCTAssertThrowsError(try PublicNTAG215.selectedUID(selection))
    }

    func testPublic215MatchesPopulatedStickerAndConfirmedMetadata() throws {
        var reply = public215Dump()
        XCTAssertNil(try PublicNTAG215.sticker(from: reply, selectedUID: sampleUID).message)
        let message = NDEF.text("Front desk")
        let tlv = NDEF.tlv(message)
        reply.replaceSubrange(20..<20 + tlv.count, with: tlv)
        XCTAssertEqual(try PublicNTAG215.sticker(from: reply, selectedUID: sampleUID).message, message)
        XCTAssertThrowsError(try PublicNTAG215.sticker(from: reply, selectedUID: Data(repeating: 1, count: 7)))

        var info = Data(count: 64)
        info[4] = 3
        info.replaceSubrange(42..<49, with: sampleUID)
        XCTAssertEqual(try PublicNTAG215.confirmedInfo(info, for: sampleUID).model, "NTAG215")
        info[0] = 4
        XCTAssertThrowsError(try PublicNTAG215.confirmedInfo(info, for: sampleUID))
        info[0] = 0
        info[4] = 4
        XCTAssertThrowsError(try PublicNTAG215.confirmedInfo(info, for: sampleUID))
    }

    func testPublic215RejectsMissingOrExtraPagesAndModifiedConfiguration() {
        let changes: [(Int, UInt8)] = [
            (0x404 + 134, 3), (0x404 + 135, 1), (4 + 3, 0),
            (4 + 14, 0x12), (4 + 15, 0x0F), (4 + 11, 1), (4 + 130 * 4, 1),
            (4 + 131 * 4, 0x40), (4 + 131 * 4 + 3, 0x82),
            (4 + 132 * 4, 0x10), (4 + 132 * 4, 1)
        ]
        for (index, value) in changes {
            var reply = public215Dump()
            reply[index] = value
            XCTAssertThrowsError(try PublicNTAG215.sticker(from: reply, selectedUID: sampleUID))
        }
    }

    private func tag(compact: Bool) throws -> StickerReaderInfo {
        var info = Data(count: compact ? 65 : 64)
        info[4] = 2         // NTAG213
        info[42] = 0x04
        return try StickerReaderInfo(info)
    }

    func testStandardReplySeparatesPagesStatusAndConfig() throws {
        let info = try tag(compact: false)
        var reply = Data(repeating: 0xCC, count: 0x504)
        reply.replaceSubrange(0..<4, with: [0, 0, 0, 0])
        reply.replaceSubrange(0x404..<0x504, with: repeatElement(UInt8(1), count: 256))
        var read = StickerPageResults()
        let image = try read.image(from: reply, info: info)
        XCTAssertEqual(image, Data(repeating: 0xCC, count: 43 * 4))
        reply[0x404 + 42] = 3
        XCTAssertEqual(try read.image(from: reply, info: info).count, 42 * 4)
        reply[0x404 + 9] = 3
        XCTAssertThrowsError(try read.image(from: reply, info: info))
    }

    func testStandardWriteSelectsOnlyNDEFUserPages() throws {
        let info = try tag(compact: false)
        let pages = Data([0x34, 0x03, 0x06, 0xD1, 1, 2, 0x54, 0, 0x41, 0xFE, 0, 0])
        let packets = try info.writePackets(startPage: 5, pages: pages, typeOffset: 1)
        XCTAssertEqual(packets.map { $0.range }, [5..<6, 6..<8, 5..<6])
        for packet in packets {
            XCTAssertEqual(packet.payload.count, 0x530)
            XCTAssertEqual(packet.payload[12], 1)
            var expected = Data(count: 256)
            for page in packet.range { expected[page] = 2 }
            XCTAssertEqual(Data(packet.payload.suffix(256)), expected)
        }
        XCTAssertEqual(packets[0].payload.subdata(in: 0x44..<0x48), Data([0x34, 0x03, 0, 0xFE]))
        XCTAssertEqual(packets[1].payload.subdata(in: 0x48..<0x50), Data(pages.suffix(8)))
        XCTAssertEqual(packets[2].payload.subdata(in: 0x44..<0x48), Data(pages.prefix(4)))
        XCTAssertThrowsError(try info.writePackets(startPage: 3, pages: pages, typeOffset: 1))
        XCTAssertThrowsError(try info.writePackets(startPage: 39, pages: pages, typeOffset: 1))
        var reply = Data(count: 0x104)
        reply[4 + 6] = 1
        let result = StickerPageResults()
        XCTAssertThrowsError(try result.confirmWrite(reply, compact: false, range: packets[1].range))
        reply[4 + 7] = 1
        XCTAssertNoThrow(try result.confirmWrite(reply, compact: false, range: packets[1].range))
    }

    func testSinglePageUsesOnePacketAndTwoPagesPublishHeaderLast() throws {
        for compact in [false, true] {
            let info = try tag(compact: compact)
            let one = try info.writePackets(startPage: 4, pages: Data([3, 0, 0xFE, 0]), typeOffset: 0)
            XCTAssertEqual(one.map { $0.range }, [4..<5])
            let two = try info.writePackets(startPage: 4, pages: Data([3, 4, 0xD1, 0, 1, 65, 0xFE, 0]), typeOffset: 0)
            XCTAssertEqual(two.map { $0.range }, [4..<5, 5..<6, 4..<5])
            let offset = compact ? 0x12 : 0x40
            XCTAssertEqual(two[0].payload.subdata(in: offset..<offset + 3), Data([3, 0, 0xFE]))
            XCTAssertEqual(two[2].payload.subdata(in: offset..<offset + 3), Data([3, 4, 0xD1]))
        }
    }

    func testCompactReadRequiresAllPublicPages() throws {
        let info = try tag(compact: true)
        var results = StickerPageResults()
        var reply = Data(count: 16)
        reply[0] = info.cardType
        for page in 0..<39 {
            try results.record(Data([0, UInt8(page), 1, 1, 2, 3, 4]), writing: false)
        }
        XCTAssertThrowsError(try results.image(from: reply, info: info))
        try results.record(Data([0, 39, 1, 1, 2, 3, 4]), writing: false)
        let image = try results.image(from: reply, info: info)
        XCTAssertEqual(image.count, 160)
        XCTAssertEqual(Data(image.prefix(4)), Data([1, 2, 3, 4]))
    }

    func testCompactWriteBatchesAndChecksPageAcknowledgements() throws {
        let info = try tag(compact: true)
        var data = Data(0..<52)
        data.replaceSubrange(0..<4, with: [0x34, 0x03, 48, 0xD1])
        let packets = try info.writePackets(startPage: 5, pages: data, typeOffset: 1)
        XCTAssertEqual(packets.map { $0.range }, [5..<6, 6..<18, 5..<6])
        XCTAssertEqual(packets.map { $0.payload.count }, [80, 80, 80])
        XCTAssertEqual(packets[0].payload.subdata(in: 0x12..<0x16), Data([0x34, 0x03, 0, 0xFE]))
        XCTAssertEqual(packets[1].payload[16], 6)
        XCTAssertEqual(packets[1].payload[17], 12)
        XCTAssertEqual(packets[1].payload.subdata(in: 0x12..<0x42), Data(data.suffix(48)))
        XCTAssertEqual(packets[2].payload.subdata(in: 0x12..<0x16), Data(data.prefix(4)))
        XCTAssertEqual(packets[2].payload[0x42], 2)
        XCTAssertEqual(packets[2].payload[0x43], 0)
        var results = StickerPageResults()
        let reply = Data(count: 4)
        XCTAssertThrowsError(try results.confirmWrite(reply, compact: true, range: 16..<17))
        try results.record(Data([1, 16, 1, 0, 0, 0, 0]), writing: true)
        XCTAssertNoThrow(try results.confirmWrite(reply, compact: true, range: 16..<17))
    }

    func testCompactStagingPreservesPrefixWhenLengthIsOnAnotherPage() throws {
        let info = try tag(compact: true)
        var data = Data(count: 56)
        data[3] = 0x03
        data[4] = 49
        let packets = try info.writePackets(startPage: 4, pages: data, typeOffset: 3)
        XCTAssertEqual(packets.map { $0.range }, [4..<5, 5..<17, 17..<18, 4..<5])
        XCTAssertEqual(packets[0].payload.subdata(in: 0x12..<0x16), Data([0, 0, 0, 0xFE]))
        XCTAssertEqual(packets[3].payload.subdata(in: 0x12..<0x16), Data([0, 0, 0, 0x03]))
    }
}
