import Foundation

/// Wire framing for the Camelote / CYB "NFC-X / NFC ultra" reader (USB 0483:4343, CH58x firmware).
///
/// Reverse-engineered from the vendor's `Cyb_Nfctool.exe` (`Agreement_TxAddData` /
/// `Agreement_GetFrameCheck`) and confirmed live against an `H00S02` unit with the version command.
///
///     55 | cmd(BE16) | len(BE16) | data[len] | ~x | x
///
/// where `x` = XOR of the first `(len & 0xFF)` data bytes. The firmware deliberately checksums only
/// the low byte of the length, so frames longer than 255 bytes cover just their first 48/… bytes —
/// this quirk is reproduced on purpose so our frames match the device's.
public enum CybFrame {
    public static let start: UInt8 = 0x55

    public static func checksumSpan(_ len: Int) -> Int { len & 0xFF }

    static func xor(_ data: Data) -> UInt8 {
        data.prefix(checksumSpan(data.count)).reduce(UInt8(0), ^)
    }

    /// Encode a command + payload into one wire frame.
    public static func encode(command: UInt16, data: Data) -> Data {
        let n = data.count
        precondition(n <= 0xFFFF, "payload too large for a single frame")
        let x = xor(data)
        var f = Data([start, UInt8(command >> 8), UInt8(command & 0xFF), UInt8(n >> 8), UInt8(n & 0xFF)])
        f.append(data)
        f.append(~x)
        f.append(x)
        return f
    }

    public struct Frame: Equatable, Sendable {
        public let command: UInt16
        public let data: Data
        public let checksumOK: Bool
    }

    /// Parse the first complete frame out of a rolling byte buffer.
    /// Returns the frame and the number of bytes consumed (0 = need more bytes, nil = resync past junk).
    public static func parse(_ buffer: Data) -> (frame: Frame, consumed: Int)? {
        let b = [UInt8](buffer)
        guard let start = b.firstIndex(of: Self.start) else { return nil }
        let rest = Array(b[start...])
        guard rest.count >= 7 else { return nil }
        let command = UInt16(rest[1]) << 8 | UInt16(rest[2])
        let len = Int(rest[3]) << 8 | Int(rest[4])
        guard rest.count >= len + 7 else { return nil }
        let data = Data(rest[5 ..< 5 + len])
        let x = xor(data)
        let ok = rest[5 + len] == UInt8(~x) && rest[6 + len] == x
        return (Frame(command: command, data: data, checksumOK: ok), start + len + 7)
    }
}
