import Foundation

public enum StickerTransportError: Error, LocalizedError {
    case unreadableReply
    case noSticker
    case unsupportedSticker
    case incompleteRead
    case incompleteWrite
    case destinationChanged
    case readerStatus(UInt32)

    public var errorDescription: String? {
        switch self {
        case .unreadableReply: return "The reader returned an unrecognized sticker response."
        case .noSticker: return "No NFC sticker was detected. Place one sticker flat on the reader."
        case .unsupportedSticker: return "Use an NTAG213, NTAG215 or NTAG216 NFC sticker."
        case .incompleteRead: return "Some sticker pages could not be read. Keep one sticker still and read it again."
        case .incompleteWrite: return "The reader could not confirm every page. Inspect the destination again."
        case .destinationChanged: return "The destination changed. Inspect the sticker on the reader again."
        case .readerStatus(let code): return String(format: "The reader could not complete the sticker operation (status 0x%X).", code)
        }
    }
}

/// Layouts from the vendor host's hf_ntag.h / hf_ntag_small.h. The compact firmware
/// streams page results separately and acknowledges each write packet.
struct StickerReaderInfo {
    let compact: Bool
    let cardType: UInt8
    let uid: Data

    init(_ reply: Data) throws {
        let bytes = Array(reply)
        guard bytes.count == 64 || bytes.count == 65 else { throw StickerTransportError.unreadableReply }
        let status = Self.word(bytes, at: 0)
        if status == 1 { throw StickerTransportError.noSticker }
        // GET_INFO can report a password check failure when no password is supplied.
        // The vendor still uses the returned card type for public reads in that case.
        guard status == 0 || status == 4 else { throw StickerTransportError.readerStatus(status) }
        let type = Self.word(bytes, at: 4)
        guard (2...4).contains(type), bytes[42] == 0x04 else { throw StickerTransportError.unsupportedSticker }
        compact = bytes.count == 65
        cardType = UInt8(type)
        uid = Data(bytes[42..<49])
    }

    // Indexed by the validated card type, in vendor order: NTAG213 / 215 / 216.
    var model: String { ["NTAG213", "NTAG215", "NTAG216"][Int(cardType) - 2] }
    var dataEndPage: Int { [40, 128, 222][Int(cardType) - 2] }
    var lastConfigPage: Int { [42, 132, 228][Int(cardType) - 2] }

    static func word(_ bytes: [UInt8], at i: Int) -> UInt32 {
        UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
    }

    func requestHeader(length: Int) -> Data {
        Self.requestHeader(cardType: cardType, length: length)
    }

    static func requestHeader(cardType: UInt8, length: Int) -> Data {
        var data = Data(count: length)
        // UINT64_MAX is the firmware's absent-password sentinel.
        data.replaceSubrange(0..<8, with: repeatElement(UInt8.max, count: 8))
        data[8] = cardType
        return data
    }

    func writePackets(startPage: UInt8, pages: Data, typeOffset: Int) throws -> [(range: Range<Int>, payload: Data)] {
        let start = Int(startPage)
        let count = pages.count / 4
        guard !pages.isEmpty, pages.count % 4 == 0, start >= 4, start + count <= dataEndPage,
              (0..<4).contains(typeOffset), pages[pages.startIndex + typeOffset] == 0x03
        else { throw StickerTransportError.incompleteWrite }
        guard count > 1 else { return [writePacket(start: start, pages: pages)] }

        // Keep an empty TLV on the tag until every body page succeeds. If the TLV
        // header straddles pages, a terminator hides the rest of the data area.
        let header = Data(pages.prefix(4))
        var empty = header
        if typeOffset <= 1 {
            empty[typeOffset + 1] = 0
            empty[typeOffset + 2] = 0xFE
        } else {
            empty[typeOffset] = 0xFE
        }
        var packets = [writePacket(start: start, pages: empty)]
        let pagesPerPacket = compact ? 12 : count - 1
        for first in stride(from: 1, to: count, by: pagesPerPacket) {
            let body = pages.dropFirst(4 * first).prefix(pagesPerPacket * 4)
            packets.append(writePacket(start: start + first, pages: body))
        }
        packets.append(writePacket(start: start, pages: header))
        return packets
    }

    private func writePacket(start: Int, pages: Data) -> (range: Range<Int>, payload: Data) {
        let count = pages.count / 4
        var packet = requestHeader(length: compact ? 0x50 : 0x530)
        packet[12] = 1 // NDEF write mode.
        let dataOffset: Int
        let stateOffset: Int
        if compact {
            packet[16] = UInt8(start)
            packet[17] = UInt8(count)
            dataOffset = 0x12
            stateOffset = 0x42
        } else {
            dataOffset = 0x30 + 4 * start
            stateOffset = 0x430 + start
        }
        packet.replaceSubrange(dataOffset..<dataOffset + pages.count, with: pages)
        packet.replaceSubrange(stateOffset..<stateOffset + count, with: repeatElement(UInt8(2), count: count))
        return (start..<start + count, packet)
    }
}

/// On H00S02 an empty identification list can return unknown type even for an open NTAG215.
/// Independently identify that exact geometry before using the factory profile.
enum PublicNTAG215 {
    static func needsIdentification(_ reply: Data) -> Bool {
        let bytes = Array(reply)
        return bytes.count == 64 && StickerReaderInfo.word(bytes, at: 0) == 4
            && StickerReaderInfo.word(bytes, at: 4) == 5 && bytes[42..<52].allSatisfy { $0 == 0 }
    }

    static func selectedUID(_ reply: Data) throws -> Data {
        let uid = try CybDevice.parsePublicTagID(reply)
        let header = Array(reply.prefix(16))
        guard uid.count == 7, uid.first == 0x04,
              header[13] == 0x44, header[14] == 0, header[15] == 0
        else { throw StickerTransportError.unsupportedSticker }
        return uid
    }

    /// Verify geometry, public identity and access settings without interpreting the user's NDEF content.
    static func validatedPublicPages(from reply: Data, selectedUID: Data) throws -> Data {
        let bytes = Array(reply)
        guard bytes.count == 0x504, StickerReaderInfo.word(bytes, at: 0) == 0,
              bytes[0x404..<0x404 + 135].allSatisfy({ $0 == 1 }),
              bytes[(0x404 + 135)...].allSatisfy({ $0 == 0 || $0 == 3 })
        else { throw StickerTransportError.incompleteRead }
        // Only use pages through CFG1. Factory identification is restricted to fully public
        // memory without password protection, attempt limits, mirroring or an NFC counter.
        let pages = Data(bytes[4..<4 + 133 * 4])
        guard pages[0] == 0x04, pages[3] == (0x88 ^ pages[0] ^ pages[1] ^ pages[2]),
              pages[8] == (pages[4] ^ pages[5] ^ pages[6] ^ pages[7]),
              pages[12..<16].elementsEqual([0xE1, 0x10, 0x3E, 0]),
              pages[10] & 0xF0 == 0, pages[11] == 0,
              pages[130 * 4] == 0, pages[130 * 4 + 1] == 0,
              pages[131 * 4] & 0xC0 == 0, pages[131 * 4 + 3] == 0xFF, pages[132 * 4] == 0
        else { throw StickerTransportError.unsupportedSticker }
        guard Data(pages[0..<3] + pages[4..<8]) == selectedUID else { throw StickerTransportError.destinationChanged }
        return pages
    }

    static func sticker(from reply: Data, selectedUID: Data) throws -> Type2Sticker {
        let pages = try validatedPublicPages(from: reply, selectedUID: selectedUID)
        let sticker = try Type2Sticker.parse(pages)
        guard sticker.model == "NTAG215", sticker.canWrite else { throw StickerTransportError.unsupportedSticker }
        return sticker
    }

    static func confirmedInfo(_ reply: Data, for uid: Data) throws -> StickerReaderInfo {
        let info = try StickerReaderInfo(reply)
        guard !info.compact, info.cardType == 3, info.uid == uid,
              reply.prefix(4).allSatisfy({ $0 == 0 })
        else { throw StickerTransportError.destinationChanged }
        return info
    }
}

struct StickerPageResults {
    private var pages = Data(count: 1024)
    private var states = [UInt8](repeating: 0, count: 256)

    mutating func record(_ update: Data, writing: Bool) throws {
        let bytes = Array(update)
        guard bytes.count == 7, (bytes[0] != 0) == writing else { throw StickerTransportError.unreadableReply }
        let page = Int(bytes[1])
        states[page] = bytes[2]
        if !writing {
            pages.replaceSubrange(page * 4..<page * 4 + 4, with: bytes[3..<7])
        }
    }

    mutating func image(from reply: Data, info: StickerReaderInfo) throws -> Data {
        let bytes = Array(reply)
        if info.compact {
            guard bytes.count == 16 else { throw StickerTransportError.unreadableReply }
            let status = UInt32(bytes[4]) | UInt32(bytes[5]) << 8
            guard status == 0 else { throw StickerTransportError.readerStatus(status) }
            guard bytes[0] == info.cardType else { throw StickerTransportError.destinationChanged }
        } else {
            guard bytes.count == 0x504 else { throw StickerTransportError.unreadableReply }
            let status = StickerReaderInfo.word(bytes, at: 0)
            guard status == 0 else { throw StickerTransportError.readerStatus(status) }
            pages = Data(bytes[4..<0x404])
            states = Array(bytes[0x404..<0x504])
        }
        // Never present missing pages as blank. Include optional lock/config settings only
        // when readable, and discard firmware storage beyond CFG1 (including authentication fields).
        let end = (0...info.lastConfigPage).first(where: { states[$0] != 1 }) ?? (info.lastConfigPage + 1)
        guard end >= info.dataEndPage else { throw StickerTransportError.incompleteRead }
        return Data(pages.prefix(4 * end))
    }

    func confirmWrite(_ reply: Data, compact: Bool, range: Range<Int>) throws {
        let bytes = Array(reply)
        guard bytes.count == (compact ? 4 : 0x104) else { throw StickerTransportError.unreadableReply }
        let status = StickerReaderInfo.word(bytes, at: 0)
        guard status == 0 else { throw StickerTransportError.readerStatus(status) }
        guard range.allSatisfy({ (compact ? states[$0] : bytes[4 + $0]) == 1 })
        else { throw StickerTransportError.incompleteWrite }
    }
}

extension CybDevice {
    private func selectedPublic215UID() throws -> Data {
        try PublicNTAG215.selectedUID(request(Cmd.mifareInfo.rawValue, timeout: 5))
    }

    private func inspectSticker() throws -> (info: StickerReaderInfo, sticker: Type2Sticker, usedPublic215: Bool) {
        let identification = try request(Cmd.ntagGetInfo.rawValue, Data([0, 1]), timeout: 5)
        if PublicNTAG215.needsIdentification(identification) {
            let uid = try selectedPublic215UID()
            let header = StickerReaderInfo.requestHeader(cardType: 5, length: 16)
            let publicPages = try request(Cmd.ntagReadCard.rawValue, header, timeout: 20)
            let sticker = try PublicNTAG215.sticker(from: publicPages, selectedUID: uid)
            guard try selectedPublic215UID() == uid else { throw StickerTransportError.destinationChanged }
            // One factory entry, only for the already identified and fully unprotected sticker.
            let confirmed = try request(Cmd.ntagGetInfo.rawValue, Data([1, 1, 0xFF, 0xFF, 0xFF, 0xFF]), timeout: 5)
            return (try PublicNTAG215.confirmedInfo(confirmed, for: uid), sticker, true)
        }
        let info = try StickerReaderInfo(identification)
        var results = StickerPageResults()
        let reply = try request(Cmd.ntagReadCard.rawValue, info.requestHeader(length: 16), timeout: 20,
                                updateCommand: info.compact ? Cmd.ntagUpdateTable.rawValue : nil) {
            try results.record($0, writing: false)
        }
        let sticker = try Type2Sticker.parse(results.image(from: reply, info: info))
        guard sticker.uid == info.uid, sticker.model == info.model else { throw StickerTransportError.destinationChanged }
        return (info, sticker, false)
    }

    public func readType2Sticker() throws -> Type2Sticker {
        try inspectSticker().sticker
    }

    public func writeType2Sticker(_ message: Data, to destination: Type2Sticker) throws {
        let (info, current, usedPublic215) = try inspectSticker()
        guard current == destination else { throw StickerTransportError.destinationChanged }
        let (start, pages) = try current.pagesForWriting(message)
        let packets = try info.writePackets(startPage: start, pages: pages, typeOffset: current.ndefTypeOffsetInFirstPage)
        for (index, packet) in packets.enumerated() {
            // The firmware has no target-UID field. Recheck between write packets.
            if index > 0 {
                if usedPublic215 {
                    guard try selectedPublic215UID() == info.uid else { throw StickerTransportError.destinationChanged }
                } else {
                    let reply = try request(Cmd.ntagGetInfo.rawValue, Data([0, 1]), timeout: 5)
                    let present = try StickerReaderInfo(reply)
                    guard present.uid == info.uid, present.cardType == info.cardType, present.compact == info.compact
                    else { throw StickerTransportError.destinationChanged }
                }
            }
            var results = StickerPageResults()
            let reply = try request(Cmd.ntagWriteCard.rawValue, packet.payload, timeout: 20,
                                    updateCommand: info.compact ? Cmd.ntagUpdateTable.rawValue : nil) {
                try results.record($0, writing: true)
            }
            try results.confirmWrite(reply, compact: info.compact, range: packet.range)
        }
    }
}
