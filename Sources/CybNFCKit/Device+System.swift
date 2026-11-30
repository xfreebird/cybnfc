import Foundation

extension CybDevice {
    /// Device identity. Verified live against an H00S02 unit.
    public func version() throws -> DeviceVersion {
        let d = try request(Cmd.deviceGetVersion.rawValue, Data([0x00]), timeout: 2)
        let model = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
        return DeviceVersion(model: model, featureByte: d.last ?? 0, raw: d)
    }

    /// Make the reader beep / flash — the vendor "find device" action. `value` is a 16-bit tone/duration
    /// word, `mode` the pattern (0,1,2…). Harmless; good for confirming a live link without a card.
    public func beep(value: UInt16 = 0x0500, mode: UInt8 = 1) throws {
        try sendNoReply(Cmd.deviceBeepLedSet.rawValue, Data([UInt8(value & 0xFF), UInt8(value >> 8), mode, 0]))
    }

    /// Ask the device to self-identify (buzzer + LED). Fire-and-forget — the firmware sends no reply.
    public func findDevice() throws {
        try sendNoReply(Cmd.callDevice.rawValue, Data([0x01]))
    }

    /// Built-in self-test. Returns the raw 200-byte status block (layout not fully decoded).
    public func selfCheck() throws -> Data {
        try request(Cmd.devParamChkSelf.rawValue, Data(), timeout: 2)
    }

    /// Enable/disable host takeover (the mode the PC tool uses to drive the radio directly).
    @discardableResult
    public func setHostTakeover(_ on: Bool) throws -> Data {
        try request(Cmd.hostTakeoverEnable.rawValue, Data([on ? 1 : 0]), timeout: 2)
    }
}
