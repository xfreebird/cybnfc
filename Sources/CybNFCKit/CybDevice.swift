import Foundation

public enum CybError: Error, CustomStringConvertible, Sendable {
    case notConnected
    case deviceNotFound
    case openFailed(Int32)
    case writeFailed(Int32)
    case timeout(command: UInt16)
    case badChecksum(command: UInt16)
    case shortResponse(command: UInt16, got: Int, want: Int)
    case deviceError(command: UInt16, status: Int, data: Data)
    case unsupportedOnHardware(String)

    public var description: String {
        switch self {
        case .notConnected: return "reader not connected"
        case .deviceNotFound: return "NFC-X reader (USB 0483:4343) not found — check the cable supports data"
        case .openFailed(let r): return String(format: "could not open the reader (0x%08X)", UInt32(bitPattern: r))
        case .writeFailed(let r): return String(format: "USB write failed (0x%08X)", UInt32(bitPattern: r))
        case .timeout(let c): return String(format: "no reply to command 0x%02X", c)
        case .badChecksum(let c): return String(format: "corrupt reply to command 0x%02X", c)
        case .shortResponse(let c, let g, let w): return String(format: "reply to 0x%02X too short (%d/%d)", c, g, w)
        case .deviceError(let c, let s, _): return String(format: "command 0x%02X failed (status %d)", c, s)
        case .unsupportedOnHardware(let m): return "this reader (\(m)) does not support that operation"
        }
    }
}

/// A platform's raw 64-byte HID report channel. A session delivers inbound reports through
/// `onReport`; `write` sends one already-padded 64-byte output report. The request/response
/// framing above this layer is platform-independent (`CybDevice`).
protocol HIDBackend: AnyObject {
    var onReport: ((Data) -> Void)? { get set }
    /// Open the first matching reader and start delivering inbound reports. Throws on failure.
    func open(vendorID: Int, productID: Int) throws
    /// Close the reader and stop the inbound stream. Safe to call when already closed.
    func close()
    /// Send one output report (exactly 64 payload bytes for this device).
    func write(_ report: [UInt8]) throws
}

/// Live connection to the reader. The raw USB I/O runs on a private backend thread; `request` is a
/// blocking request/response callable from any background thread (never the main actor).
public final class CybDevice: @unchecked Sendable {
    public static let vendorID = 0x0483
    public static let productID = 0x4343

    private let cond = NSCondition()
    private var rxBuffer = Data()
    private var traceIncoming = true  // Protected by cond.
    private let backend: HIDBackend
    private(set) public var isOpen = false

    public var onTrace: (@Sendable (_ outbound: Bool, _ bytes: Data) -> Void)?

    public init() {
        backend = makeHIDBackend()
    }

    /// The inbound-report sink the backend calls on its own thread.
    private func receive(_ bytes: Data) {
        cond.lock()
        rxBuffer.append(bytes)
        let trace = traceIncoming ? onTrace : nil
        cond.signal()
        cond.unlock()
        trace?(false, bytes)
    }

    // MARK: connect / disconnect

    public func connect(enableTakeover: Bool = true) throws {
        if isOpen { return }
        backend.onReport = { [weak self] in self?.receive($0) }
        try backend.open(vendorID: Self.vendorID, productID: Self.productID)
        isOpen = true
        // The vendor tool puts the reader under host control before card operations; do the same so
        // MIFARE/NTAG/LF/self-check commands respond. (Version and beep work without it.)
        if enableTakeover { _ = try? request(Cmd.hostTakeoverEnable.rawValue, Data([1]), timeout: 2) }
    }

    public func disconnect() {
        if isOpen { _ = try? request(Cmd.hostTakeoverEnable.rawValue, Data([0]), timeout: 1) }
        backend.close()
        cond.lock()
        rxBuffer.removeAll(keepingCapacity: true)
        cond.unlock()
        isOpen = false
    }

    // MARK: request / response

    private func writeReports(_ frame: Data) throws {
        guard isOpen else { throw CybError.notConnected }
        onTrace?(true, frame)
        var offset = 0
        let bytes = [UInt8](frame)
        while offset < bytes.count {
            var chunk = Array(bytes[offset ..< min(offset + 64, bytes.count)])
            offset += chunk.count
            if chunk.count < 64 { chunk.append(contentsOf: repeatElement(0, count: 64 - chunk.count)) }
            try backend.write(chunk)
        }
    }

    /// Send `command` with `payload`, wait for the first reply frame carrying the same command code.
    /// Returns that frame's data field. `expectedLength`, when given, is enforced.
    @discardableResult
    public func request(_ command: UInt16, _ payload: Data = Data(),
                        timeout: TimeInterval = 5, expectedLength: Int? = nil) throws -> Data {
        try request(command, payload, timeout: timeout, expectedLength: expectedLength,
                    updateCommand: nil, onUpdate: { _ in })
    }

    /// Firmware can send page updates under another command or scan progress under the same one.
    func request(_ command: UInt16, _ payload: Data, timeout: TimeInterval, expectedLength: Int? = nil,
                 updateCommand: UInt16?, traceResponses: Bool = true,
                 acceptingReply: (Data) throws -> Bool = { _ in true },
                 onUpdate: (Data) throws -> Void) throws -> Data {
        guard isOpen else { throw CybError.notConnected }
        cond.lock()
        // Keep late reports private until the next request starts.
        traceIncoming = traceResponses
        rxBuffer.removeAll(keepingCapacity: true)
        cond.unlock()

        try writeReports(CybFrame.encode(command: command, data: payload))

        let deadline = Date().addingTimeInterval(timeout)
        cond.lock()
        defer { cond.unlock() }
        while true {
            while let (frame, consumed) = CybFrame.parse(rxBuffer) {
                rxBuffer.removeFirst(consumed)
                guard frame.command == command || frame.command == updateCommand else { continue }
                guard frame.checksumOK else { throw CybError.badChecksum(command: frame.command) }
                if frame.command != command {
                    try onUpdate(frame.data)
                    continue
                }
                if let want = expectedLength, frame.data.count < want {
                    throw CybError.shortResponse(command: command, got: frame.data.count, want: want)
                }
                guard try acceptingReply(frame.data) else { continue }
                return frame.data
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { throw CybError.timeout(command: command) }
            _ = cond.wait(until: Date().addingTimeInterval(min(remaining, 0.25)))
        }
    }

    /// Send a frame without waiting for a reply (fire-and-forget commands like beep / find).
    public func sendNoReply(_ command: UInt16, _ payload: Data = Data()) throws {
        guard isOpen else { throw CybError.notConnected }
        try writeReports(CybFrame.encode(command: command, data: payload))
    }

    /// Enumerate attached readers without opening a session (for the connect screen).
    public static func isPresent() -> Bool {
        hidBackendIsPresent(vendorID: vendorID, productID: productID)
    }
}
