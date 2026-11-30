import Foundation

/// MIFARE Classic operations.
///
/// Command codes are verified from the vendor binary; the request **field layouts** below are my best
/// reconstruction and are flagged where unconfirmed. Every call returns the device's raw reply too, and
/// the app's Raw Console lets you confirm/adjust a layout against your own card. None of this touches a
/// contact smartcard — it is 13.56 MHz MIFARE only.
extension CybDevice {

    public struct Reply: Sendable {
        public let raw: Data
        /// Leading signed 32-bit status word used by the reader (negative = failure) when present.
        public var status: Int32? { raw.count >= 4 ? raw.withUnsafeBytes { $0.load(as: Int32.self) } : nil }
        public var ok: Bool { (status ?? 0) >= 0 }
    }

    /// Identify the card in the field (UID / ATQA / SAK). Request has no payload.
    public func mifareIdentify() throws -> MifareCardInfo {
        let d = try request(Cmd.mifareInfo.rawValue, Data(), timeout: 3)
        // Observed firmware layout: [uidLen, uid(uidLen), atqa(2 LE), sak] — parsed defensively.
        var uid = Data(), atqa: UInt16 = 0, sak: UInt8 = 0
        if let n = d.first, n >= 4, n <= 10, d.count >= Int(n) + 4 {
            uid = d.subdata(in: 1 ..< 1 + Int(n))
            atqa = UInt16(d[1 + Int(n)]) | UInt16(d[2 + Int(n)]) << 8
            sak = d[3 + Int(n)]
        } else if d.count >= 7 {
            uid = d.subdata(in: 0 ..< 4)           // fall back to a plain 4-byte UID slice
        }
        return MifareCardInfo(uid: uid, atqa: atqa, sak: sak, raw: d)
    }

    /// Full identify + crack attempt (vendor "Start"). Long-running on the device (up to ~120 s).
    /// Request: 3 bytes [cardType, keySlot, flags]. Returns the 36-byte status/info block.
    public func mifareReaderScan(cardType: UInt8 = 0, keySlot: UInt8 = 0, flags: UInt8 = 0) throws -> Reply {
        let d = try request(Cmd.mifareReader.rawValue, Data([cardType, keySlot, flags]),
                            timeout: 125, expectedLength: nil)
        return Reply(raw: d)
    }

    /// Read one 16-byte block authenticating with a 6-byte key.
    /// Request layout (best-effort): [block, keyType, key(6)] padded to 15 bytes.
    public func mifareReadBlock(_ block: Int, key: [UInt8], keyType: MifareKeyType = .keyA) throws -> Data {
        precondition(key.count == 6)
        var p = Data([UInt8(block), keyType.rawValue]); p.append(contentsOf: key)
        p.append(contentsOf: repeatElement(0, count: 15 - p.count))
        let d = try request(Cmd.mifareReadBlock.rawValue, p, timeout: 2)
        // Reply carries a small header then the 16 data bytes; return the trailing 16 bytes when present.
        return d.count >= 16 ? d.suffix(16) : d
    }

    /// Write one 16-byte block. Request (best-effort): [block, keyType, key(6), data(16)].
    @discardableResult
    public func mifareWriteBlock(_ block: Int, data: Data, key: [UInt8], keyType: MifareKeyType = .keyA) throws -> Reply {
        precondition(key.count == 6 && data.count == 16)
        var p = Data([UInt8(block), keyType.rawValue]); p.append(contentsOf: key); p.append(data)
        return Reply(raw: try request(Cmd.mifareWriteBlock.rawValue, p, timeout: 3))
    }

    /// Test a key against a block (vendor "check keys"). Request (best-effort): [block, keyType, key(6)].
    public func mifareCheckKey(_ block: Int, key: [UInt8], keyType: MifareKeyType = .keyA) throws -> Bool {
        precondition(key.count == 6)
        var p = Data([UInt8(block), keyType.rawValue]); p.append(contentsOf: key)
        let d = try request(Cmd.mifareCheckKeys.rawValue, p, timeout: 5)
        return (d.first ?? 0xFF) == 0
    }

    /// Nested-authentication key-recovery attack (needs one known key on the card).
    /// This recovers keys you do not have — use only on cards/systems you own or are authorised to test.
    /// Request (best-effort): [knownBlock, knownKeyType, knownKey(6), targetBlock, targetKeyType].
    public func mifareNested(knownBlock: Int, knownKey: [UInt8], knownKeyType: MifareKeyType,
                             targetBlock: Int, targetKeyType: MifareKeyType) throws -> Reply {
        precondition(knownKey.count == 6)
        var p = Data([UInt8(knownBlock), knownKeyType.rawValue]); p.append(contentsOf: knownKey)
        p.append(contentsOf: [UInt8(targetBlock), targetKeyType.rawValue])
        return Reply(raw: try request(Cmd.mifareNested.rawValue, p, timeout: 10))
    }

    /// Darkside / MFOC-style recovery with no known key (vendor cmd 0x61). Long-running.
    public func mifareDarkside(keySlot: UInt8 = 0) throws -> Reply {
        Reply(raw: try request(Cmd.mifareMFOC.rawValue, Data([keySlot, 0, 0]), timeout: 125))
    }

    /// Clone a captured dump onto a blank/magic card, block by block, using a per-sector key.
    /// `keyFor(block)` supplies the 6-byte write key (often FF…FF on magic cards, block 0 via backdoor).
    public func mifareClone(_ dump: MifareDump, keyFor: (Int) -> [UInt8],
                            progress: (Int, Int) -> Void = { _,_ in }) throws {
        let blocks = dump.blocks.filter { !$0.data.isEmpty }
        for (i, b) in blocks.enumerated() {
            _ = try mifareWriteBlock(b.index, data: b.data, key: keyFor(b.index), keyType: .keyA)
            progress(i + 1, blocks.count)
        }
    }

    /// Read a whole card into a dump using supplied / default keys (clone capture path).
    public func mifareReadCard(info: MifareCardInfo, keys: [[UInt8]] = mifareDefaultKeys,
                               progress: (Int, Int) -> Void = { _,_ in }) throws -> MifareDump {
        var dump = MifareDump(info: info, blocks: [])
        let total = info.blockCount
        for block in 0 ..< total {
            var data = Data(), usedA: Data?, usedB: Data?
            for k in keys {
                if let d = try? mifareReadBlock(block, key: k, keyType: .keyA), d.count == 16 {
                    data = d; usedA = Data(k); break
                }
                if let d = try? mifareReadBlock(block, key: k, keyType: .keyB), d.count == 16 {
                    data = d; usedB = Data(k); break
                }
            }
            dump.blocks.append(MifareBlock(index: block, data: data, keyA: usedA, keyB: usedB))
            progress(block + 1, total)
        }
        return dump
    }
}
