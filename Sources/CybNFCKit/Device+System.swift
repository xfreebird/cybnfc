import Foundation

extension CybDevice {
    /// Device identity. Verified live against an H00S02 unit.
    public func version() throws -> DeviceVersion {
        let d = try request(.deviceGetVersion, Data([0x00]), timeout: 2)
        let model = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
        return DeviceVersion(model: model, featureByte: d.last ?? 0, raw: d)
    }

    /// Make the reader beep / flash — the vendor "find device" action. `value` is a 16-bit tone/duration
    /// word, `mode` the pattern (0,1,2…). Harmless; good for confirming a live link without a card.
    public func beep(value: UInt16 = 0x0500, mode: UInt8 = 1) throws {
        try sendNoReply(.deviceBeepLedSet, Data([UInt8(value & 0xFF), UInt8(value >> 8), mode, 0]))
    }

    /// Built-in self-test. Returns the raw 200-byte status block (layout not fully decoded).
    public func selfCheck() throws -> Data {
        try request(.devParamChkSelf, Data(), timeout: 2)
    }
}
