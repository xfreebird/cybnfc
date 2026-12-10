#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// Public NDEF content from a page-zero NTAG21x memory image.
public struct Type2Sticker: Equatable, Sendable {
    public let uid: Data
    public let model: String
    public let capacity: Int
    public let message: Data?
    public let preview: String?
    public let hasCopyableContent: Bool
    public let writeRestriction: String?
    public var canWrite: Bool { writeRestriction == nil }
    public var requiresReplacement: Bool { message != nil || emptyDataFingerprint != nil }

    private let ndefOffset: Int       // Relative to page 4, in bytes.
    var ndefTypeOffsetInFirstPage: Int { ndefOffset % 4 }
    private let leadingPageBytes: Data
    private let trailingDataEnd: Int? // End of nonzero data after the terminator, relative to page 4.
    private let emptyDataFingerprint: Data? // Bind a reviewed cleanup to the bytes without retaining them.

    private enum StickerError: LocalizedError {
        case unsupported, truncated, privateData, layout, capacity, restricted(String)

        var errorDescription: String? {
            switch self {
            case .unsupported: return "Use an NTAG213, NTAG215 or NTAG216 sticker formatted for NDEF."
            case .truncated: return "The reader returned an incomplete sticker image. Hold one sticker still and read it again."
            case .privateData: return "This sticker restricts reading its data area. Use a sticker with public text or links."
            case .layout: return "This sticker has a data layout the transfer tool cannot safely copy."
            case .capacity: return "The message is too large for this sticker."
            case .restricted(let reason): return reason
            }
        }
    }

    /// The caller must strip any reader-specific envelope before passing the image.
    public static func parse(_ dump: Data) throws -> Type2Sticker {
        let bytes = Array(dump)
        guard bytes.count >= 16 else { throw StickerError.truncated }
        guard bytes[0] == 0x04,
              bytes[3] == 0x88 ^ bytes[0] ^ bytes[1] ^ bytes[2],
              bytes[8] == bytes[4] ^ bytes[5] ^ bytes[6] ^ bytes[7],
              bytes[12] == 0xE1, bytes[13] == 0x10 else { throw StickerError.unsupported }
        guard bytes[15] >> 4 == 0 else { throw StickerError.privateData }

        // CC sizes, dynamic lock pages and CFG0 locations from NXP NTAG213/215/216, §8.5.
        let model: String
        let lockPage: Int
        switch bytes[14] {
        case 0x12: (model, lockPage) = ("NTAG213", 0x28)
        case 0x3E: (model, lockPage) = ("NTAG215", 0x82)
        case 0x6D: (model, lockPage) = ("NTAG216", 0xE2)
        default: throw StickerError.unsupported
        }

        let capacity = Int(bytes[14]) * 8
        guard bytes.count >= 16 + capacity else { throw StickerError.truncated }
        let writeRestriction = try restriction(bytes, lockPage: lockPage, endPage: (16 + capacity) / 4)
        let area = Array(bytes[16..<(16 + capacity)])
        let (message, offset, end) = try readTLV(area, hasFactoryLockTLV: lockPage == 0x28)
        let content = try message.map { try NDEF.stickerContent($0) }
        let trailingDataEnd = area[end...].lastIndex(where: { $0 != 0 }).map { $0 + 1 }
        let needsCleanup = message == nil && trailingDataEnd != nil
        return Type2Sticker(
            uid: Data(bytes[0..<3] + bytes[4..<8]), model: model, capacity: capacity,
            message: message,
            preview: needsCleanup ? "No active NFC message. Replacing the content will erase the remaining data in the message area." : content?.preview,
            hasCopyableContent: content?.copyable == true,
            writeRestriction: writeRestriction,
            ndefOffset: offset, leadingPageBytes: Data(area[(offset / 4 * 4)..<offset]),
            trailingDataEnd: trailingDataEnd,
            emptyDataFingerprint: needsCleanup ? Data(SHA256.hash(data: Data(area))) : nil
        )
    }

    private static func restriction(_ bytes: [UInt8], lockPage: Int, endPage: Int) throws -> String? {
        let lock = lockPage * 4
        let config = lock + 4
        if bytes.count > config + 4 {
            let protectionInDataArea = Int(bytes[config + 3]) < endPage
            if protectionInDataArea && bytes[config + 4] & 0x80 != 0 { throw StickerError.privateData }
            if protectionInDataArea { return "This sticker has password-protected pages. Use an unlocked destination." }
            if bytes[config] & 0xC0 != 0 { return "This sticker inserts live data into its pages. Use a destination with static storage." }
        }
        guard bytes[15] == 0 else { return "The sticker declares its data area read-only. Use a writable destination." }
        // Lock bits covering pages 4 and up. Block-lock and CC-lock bits do not lock user pages.
        if bytes[10] & 0xF0 != 0 || bytes[11] != 0 { return "This sticker has locked data pages. Use an unlocked destination." }
        guard bytes.count > config + 4 else { return "The reader could not confirm the sticker’s write settings. Read the destination again." }
        if bytes[lock] != 0 || bytes[lock + 1] != 0 { return "This sticker has locked data pages. Use an unlocked destination." }
        return nil
    }

    /// Preserve the lock-control TLV on factory-formatted 213 stickers.
    /// Other control TLVs can redirect logical data around reserved physical bytes.
    private static func readTLV(_ area: [UInt8], hasFactoryLockTLV: Bool) throws -> (message: Data?, offset: Int, end: Int) {
        let factoryLock: [UInt8] = [0x01, 0x03, 0xA0, 0x0C, 0x34]
        var cursor = 0
        var prefixEnd = 0
        var ndefOffset: Int?
        var message: Data?
        while cursor < area.count {
            switch area[cursor] {
            case 0x00:
                cursor += 1
            case 0xFE:
                return (message, ndefOffset ?? prefixEnd, cursor + 1)
            case 0x01 where hasFactoryLockTLV && prefixEnd == 0 && ndefOffset == nil && area[cursor...].starts(with: factoryLock):
                cursor += factoryLock.count
                prefixEnd = cursor
            case 0x03 where ndefOffset == nil:
                ndefOffset = cursor
                cursor += 1
                guard cursor < area.count else { throw StickerError.layout }
                var size = Int(area[cursor])
                cursor += 1
                if size == 0xFF {
                    guard cursor + 2 <= area.count else { throw StickerError.layout }
                    size = Int(area[cursor]) << 8 | Int(area[cursor + 1])
                    guard size >= 0xFF else { throw StickerError.layout }
                    cursor += 2
                }
                guard cursor + size <= area.count else { throw StickerError.layout }
                if size > 0 { message = Data(area[cursor..<(cursor + size)]) }
                cursor += size
            default:
                throw StickerError.layout
            }
        }
        return (message, ndefOffset ?? prefixEnd, cursor)
    }

    public func canStore(_ message: Data) -> Bool {
        (try? pagesForWriting(message)) != nil
    }

    public func verifiesWrite(of expectedMessage: Data, to destination: Type2Sticker) -> Bool {
        uid == destination.uid && message == expectedMessage
            && (destination.emptyDataFingerprint == nil || trailingDataEnd == nil)
    }

    /// Page-aligned write data containing only the destination's own TLV prefix and the new NDEF message.
    public func pagesForWriting(_ message: Data) throws -> (startPage: UInt8, pages: Data) {
        if let writeRestriction { throw StickerError.restricted(writeRestriction) }
        let remaining = capacity - ndefOffset
        let headerSize = message.count < 0xFF ? 2 : 4
        guard message.count <= remaining - headerSize else { throw StickerError.capacity }
        _ = try NDEF.stickerContent(message)
        // Type 2 tags omit the terminator when the message fills the data area exactly.
        var pages = leadingPageBytes + NDEF.tlv(message).prefix(remaining)
        // Clear the old record's tail so replacing a Wi-Fi record also removes its stored key.
        let eraseThrough: Int
        if let previous = self.message {
            let previousHeader = previous.count < 0xFF ? 2 : 4
            eraseThrough = ndefOffset + previousHeader + previous.count
        } else {
            // An interrupted write can leave the old body behind an empty header.
            eraseThrough = trailingDataEnd ?? ndefOffset
        }
        let pageStart = ndefOffset - leadingPageBytes.count
        let bytesToClear = eraseThrough - (pageStart + pages.count)
        if bytesToClear > 0 { pages.append(Data(count: bytesToClear)) }
        let padding = (4 - pages.count % 4) % 4
        pages.append(Data(count: padding))
        return (UInt8(4 + ndefOffset / 4), pages)
    }
}
