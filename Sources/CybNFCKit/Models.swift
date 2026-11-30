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
