import Foundation

public struct DeviceVersion: Sendable, Equatable {
    public let model: String        // e.g. "H00S02"
    public let featureByte: UInt8    // trailing byte of the version frame
    public let raw: Data
    /// The CPU-card / ISO-14443-4 APDU tunnel and ACR122U mode exist only on "NFC ultra" (H10) hardware.
    /// The vendor tool refuses those on H00 with "this version does not support this operation".
    public var supportsCPUCard: Bool { !model.hasPrefix("H00") }
    public var family: String { model.hasPrefix("H00") ? "NFC-X (H00)" : model.hasPrefix("H10") ? "NFC ultra (H10)" : model }
}

public struct MifareCardInfo: Sendable, Equatable {
    public let uid: Data
    public let atqa: UInt16
    public let sak: UInt8
    public let raw: Data
    /// Classic sizing inferred from SAK (0x08=1K, 0x18=4K, 0x09=Mini).
    public var kind: String {
        switch sak {
        case 0x08, 0x88: return "MIFARE Classic 1K"
        case 0x18: return "MIFARE Classic 4K"
        case 0x09: return "MIFARE Mini"
        case 0x00: return "MIFARE Ultralight / NTAG"
        default: return String(format: "SAK 0x%02X", sak)
        }
    }
    public var sectorCount: Int { sak == 0x18 ? 40 : 16 }
    public var blockCount: Int { sak == 0x18 ? 256 : 64 }
}

public struct MifareBlock: Sendable, Equatable, Identifiable {
    public let index: Int
    public var data: Data          // 16 bytes, or empty if unread
    public var keyA: Data?         // recovered/known 6-byte keys for the sector this block is in
    public var keyB: Data?
    public var id: Int { index }
    public var isSectorTrailer: Bool {
        index < 128 ? (index % 4 == 3) : ((index - 128) % 16 == 15)
    }
}

public struct MifareDump: Sendable, Equatable {
    public var info: MifareCardInfo?
    public var blocks: [MifareBlock]
    public init(info: MifareCardInfo? = nil, blocks: [MifareBlock] = []) { self.info = info; self.blocks = blocks }

    /// MFD binary (raw block dump) for round-tripping with other tools.
    public func binary() -> Data { blocks.reduce(into: Data()) { $0.append($1.data.isEmpty ? Data(count: 16) : $1.data) } }
}

public struct LFCard: Sendable, Equatable {
    public let format: String      // "EM4100 / ID", "HID Prox", …
    public let raw: Data
    public var idHex: String { hex(raw) }
}

/// A 125 kHz door fob captured from the firmware's streaming scan.
/// The final 24-byte LF_ID_RES_CB record carries the mode at [0], res at [2],
/// two little-endian 32-bit ID fields at [8] and [12], and run_done at [20].
/// Field offsets were observed live on an H00S02 with an EM4100 fob; the HID
/// Prox field semantics are inferred from the same record shape.
public struct DoorFob: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        case em4100 = 0, hidProx = 1
        public var label: String { self == .em4100 ? "EM4100" : "HID Prox" }
    }

    public let kind: Kind
    public let record: Data          // final scan record, echoed by the write path
    public let customer: UInt32      // EM4100 customer byte / HID facility code
    public let number: UInt32        // card number

    public var idHex: String { String(format: "%02X%08X", customer, number) }

    /// Identity is the decoded ID, not the scan metadata (timing words differ between runs).
    public static func == (lhs: DoorFob, rhs: DoorFob) -> Bool {
        lhs.kind == rhs.kind && lhs.customer == rhs.customer && lhs.number == rhs.number
    }

    /// Parse the final record of a completed scan. Returns nil when the scan found no fob.
    public static func parse(finalRecord: Data, mode: UInt8) throws -> DoorFob? {
        let bytes = [UInt8](finalRecord)
        guard bytes.count == 24, bytes[0] == mode, bytes[1] == 1,
              bytes[2] <= 1, bytes[20] == 1, let kind = Kind(rawValue: mode)
        else { throw DoorFobError.invalidRecord }
        guard bytes[2] == 1 else { return nil }
        func word(_ i: Int) -> UInt32 {
            UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
        }
        return DoorFob(kind: kind, record: finalRecord, customer: word(8), number: word(12))
    }
}

public enum DoorFobError: Error, LocalizedError {
    case invalidRecord, noFob, sourceStillPresent

    public var errorDescription: String? {
        switch self {
        case .invalidRecord: return "The reader returned an unrecognized fob scan record. Keep one fob still and try again."
        case .noFob: return "No 125 kHz door fob detected. Place one fob flat on the reader and try again."
        case .sourceStillPresent: return "The source fob is still on the reader. Swap it for the writable blank and check again."
        }
    }
}

public struct NtagDump: Sendable, Equatable {
    public let pageCount: Int
    public let data: Data          // 4 bytes per page
    public func page(_ i: Int) -> Data { data.count >= (i + 1) * 4 ? data.subdata(in: i*4 ..< i*4+4) : Data() }
}
