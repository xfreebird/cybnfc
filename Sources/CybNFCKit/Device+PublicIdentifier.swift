import Foundation

public enum DoorTagDetection: Equatable, Sendable {
    case publicID(Data)
    case fob125kHz
}

public enum TagBandResult: Equatable, Sendable {
    case detected
    case notDetected
    case inconclusive(String)
}

public struct TagFrequencyReport: Equatable, Sendable {
    public let nfcA: TagBandResult
    public let lowFrequency: TagBandResult
    public let nfcModel: String?

    public init(nfcA: TagBandResult, lowFrequency: TagBandResult, nfcModel: String? = nil) {
        self.nfcA = nfcA
        self.lowFrequency = lowFrequency
        self.nfcModel = nfcModel
    }
}

enum FobScanStatus: Equatable { case scanning, absent, detected }

extension CybDevice {
    /// Read the public identifier returned during ISO 14443-A selection.
    public func readPublicTagID() throws -> Data {
        let reply = try request(Cmd.mifareInfo.rawValue, timeout: 5)
        return try Self.parsePublicTagID(reply)
    }

    /// Probe both bands in sequence. A successful scan on one band does not rule out the other.
    public func detectTagFrequencies() -> TagFrequencyReport {
        Self.scanFrequencies(read: { command, payload, timeout in
            try self.request(command.rawValue, payload, timeout: timeout, updateCommand: nil,
                             traceResponses: false, onUpdate: { _ in })
        }, scanFob: scanFob)
    }

    static func scanFrequencies(read: (Cmd, Data, TimeInterval) throws -> Data,
                                scanFob: (UInt8) throws -> Bool) -> TagFrequencyReport {
        let nfcA: TagBandResult
        var selection: Data?
        do {
            let reply = try read(.mifareInfo, Data(), 5)
            _ = try parsePublicTagID(reply)
            nfcA = .detected
            selection = reply
        } catch PublicTagIDError.noTag {
            nfcA = .notDetected
        } catch {
            nfcA = .inconclusive(String(describing: error))
        }

        var lowFrequency = TagBandResult.notDetected
        for mode: UInt8 in [0, 1] {
            do {
                if try scanFob(mode) {
                    lowFrequency = .detected
                    break
                }
            } catch {
                lowFrequency = .inconclusive(String(describing: error))
            }
        }
        let model = selection.flatMap { try? publicModel(for: $0, read: read) }
        return TagFrequencyReport(nfcA: nfcA, lowFrequency: lowFrequency, nfcModel: model)
    }

    private static func publicModel(for selection: Data, read: (Cmd, Data, TimeInterval) throws -> Data) throws -> String? {
        let header = Array(selection.prefix(19))
        if header[12] == 4, header[15] == 0x08 { return "MIFARE Classic-compatible" }
        guard let uid = try? PublicNTAG215.selectedUID(selection) else { return nil }
        // An empty list requests public metadata. Some H00S02 units return an unknown profile.
        let identification = try read(.ntagGetInfo, Data([0, 1]), 5)
        if PublicNTAG215.needsIdentification(identification) {
            guard try PublicNTAG215.selectedUID(read(.mifareInfo, Data(), 5)) == uid else { return nil }
            let request = StickerReaderInfo.requestHeader(cardType: 5, length: 16)
            let reply = try read(.ntagReadCard, request, 20)
            _ = try PublicNTAG215.validatedPublicPages(from: reply, selectedUID: uid)
            guard try PublicNTAG215.selectedUID(read(.mifareInfo, Data(), 5)) == uid else { return nil }
            return "NTAG215"
        }
        let info = try StickerReaderInfo(identification)
        return info.uid == uid ? info.model : nil
    }

    static func parsePublicTagID(_ reply: Data) throws -> Data {
        // The vendor's identify command returns two status bytes followed by
        // iso14a_card_select_t. Its first fields are uid[10] and uidlen.
        let header = Array(reply.prefix(19))
        guard header.count == 19 else { throw PublicTagIDError.invalidReply }
        guard header[0] != 0 else { throw PublicTagIDError.noTag }
        let length = Int(header[12])
        guard [4, 7, 10].contains(length) else { throw PublicTagIDError.invalidReply }
        let uid = header[2..<(2 + length)]
        guard !uid.allSatisfy({ $0 == 0 }), !uid.allSatisfy({ $0 == 0xFF }) else {
            throw PublicTagIDError.invalidReply
        }
        return Data(uid)
    }

    /// Return the ISO 14443-A public ID, or a presence indication for supported 125 kHz fobs.
    public func detectDoorTag() throws -> DoorTagDetection {
        do {
            return .publicID(try readPublicTagID())
        } catch PublicTagIDError.noTag {
            // The vendor exposes separate 125 kHz ID and HID scan modes.
            for mode: UInt8 in [0, 1] {
                if try scanFob(mode) { return .fob125kHz }
            }
            throw PublicTagIDError.noSupportedTag
        }
    }

    private func scanFob(_ mode: UInt8) throws -> Bool {
        var detected = false
        _ = try request(Cmd.lfReadID.rawValue, Data([mode, 1]), timeout: 5,
                        updateCommand: nil, traceResponses: false, acceptingReply: { reply in
            let status = try Self.fobScanStatus(reply, mode: mode)
            detected = status == .detected
            return status != .scanning
        }, onUpdate: { _ in })
        return detected
    }

    static func fobScanStatus(_ reply: Data, mode: UInt8) throws -> FobScanStatus {
        // LF_ID_RES_CB carries several scan updates. Inspect only readType, freq_index,
        // res and run_done. The identifier fields have no role in presence detection.
        guard reply.count == 24 else { throw PublicTagIDError.invalidReply }
        let start = reply.startIndex
        let result = reply[start + 2]
        let finished = reply[start + 20]
        guard result <= 1, finished <= 1 else { throw PublicTagIDError.invalidReply }
        if result == 1 {
            guard reply[start] == mode, reply[start + 1] == 1 else {
                throw PublicTagIDError.invalidReply
            }
            return .detected
        }
        return finished == 1 ? .absent : .scanning
    }
}

private enum PublicTagIDError: Error, CustomStringConvertible {
    case noTag, invalidReply, noSupportedTag

    var description: String {
        switch self {
        case .noTag: return "No ISO 14443-A tag found. Place one tag flat on the reader and try again."
        case .noSupportedTag: return "No supported door tag detected. Place one tag flat on the reader and try again, or use the door system’s enrollment reader."
        case .invalidReply: return "The reader could not identify this tag. Try again or use your door system’s enrollment reader."
        }
    }
}
