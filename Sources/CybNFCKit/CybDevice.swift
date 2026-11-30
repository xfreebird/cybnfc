import Foundation
import IOKit
import IOKit.hid

public enum CybError: Error, CustomStringConvertible, Sendable {
    case notConnected
    case deviceNotFound
    case openFailed(IOReturn)
    case writeFailed(IOReturn)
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

/// Live connection to the reader. HID runs on a private thread/run-loop; `request` is a blocking
/// request/response that can be called from any background thread (never the main actor).
public final class CybDevice: @unchecked Sendable {
    public static let vendorID = 0x0483
    public static let productID = 0x4343

    private let cond = NSCondition()
    private var rxBuffer = Data()
    private var traceIncoming = true  // Protected by cond.
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var thread: Thread?
    private var sessionEnded: DispatchGroup?
    private(set) public var isOpen = false

    public var onTrace: (@Sendable (_ outbound: Bool, _ bytes: Data) -> Void)?

    public init() {}

    // MARK: connect / disconnect

    public func connect(enableTakeover: Bool = true) throws {
        if isOpen { return }
        let ready = DispatchSemaphore(value: 0)
        let ended = DispatchGroup()
        ended.enter()
        var setupError: CybError?
        let t = Thread { [weak self] in
            defer { ended.leave() }
            guard let self else { return }
            let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            let match: [String: Any] = [
                kIOHIDVendorIDKey: Self.vendorID,
                kIOHIDProductIDKey: Self.productID,
                kIOHIDPrimaryUsagePageKey: 0x00FF,
            ]
            IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)
            IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            let r = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            guard r == kIOReturnSuccess else { setupError = .openFailed(r); ready.signal(); return }
            defer { IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) }
            guard let set = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>, let dev = set.first else {
                setupError = .deviceNotFound; ready.signal(); return
            }
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            // IOKit retains this pointer for the entire callback registration.
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
            defer { buffer.deallocate() }
            IOHIDDeviceRegisterInputReportCallback(dev, buffer, 64, { ctx, _, _, _, _, report, len in
                let me = Unmanaged<CybDevice>.fromOpaque(ctx!).takeUnretainedValue()
                me.cond.lock()
                me.rxBuffer.append(report, count: len)
                let trace = me.traceIncoming ? me.onTrace : nil
                me.cond.signal()
                me.cond.unlock()
                trace?(false, Data(bytes: report, count: len))
            }, ctx)
            defer { IOHIDDeviceRegisterInputReportCallback(dev, buffer, 64, nil, nil) }
            self.manager = mgr
            self.device = dev
            self.isOpen = true
            ready.signal()
            while !Thread.current.isCancelled {
                CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.25, true)
            }
        }
        t.name = "cybnfc.hid"
        thread = t
        sessionEnded = ended
        t.start()
        ready.wait()
        if let e = setupError { thread = nil; throw e }
        // The vendor tool puts the reader under host control before card operations; do the same so
        // MIFARE/NTAG/LF/self-check commands respond. (Version and beep work without it.)
        if enableTakeover { _ = try? request(Cmd.hostTakeoverEnable.rawValue, Data([1]), timeout: 2) }
    }

    public func disconnect() {
        if isOpen { _ = try? request(Cmd.hostTakeoverEnable.rawValue, Data([0]), timeout: 1) }
        thread?.cancel()
        if Thread.current !== thread { sessionEnded?.wait() }
        sessionEnded = nil
        thread = nil
        device = nil
        manager = nil
        isOpen = false
    }

    // MARK: request / response

    private func writeReports(_ frame: Data) throws {
        guard let device else { throw CybError.notConnected }
        onTrace?(true, frame)
        var offset = 0
        let bytes = [UInt8](frame)
        while offset < bytes.count {
            var chunk = Array(bytes[offset ..< min(offset + 64, bytes.count)])
            offset += chunk.count
            if chunk.count < 64 { chunk.append(contentsOf: repeatElement(0, count: 64 - chunk.count)) }
            let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, chunk, 64)
            guard r == kIOReturnSuccess else { throw CybError.writeFailed(r) }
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
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID] as CFDictionary)
        IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        defer { IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) }
        let set = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>
        return !(set?.isEmpty ?? true)
    }
}
