#if canImport(CHID)
import Foundation
import CHID

/// Cross-platform HID transport over hidapi (hidraw on Linux). A dedicated reader thread pumps
/// `hid_read_timeout` and forwards each 64-byte input report through `onReport`.
///
/// Not built on macOS: there `canImport(IOKit)` selects `IOKitBackend` instead, and `CHID` is not a
/// dependency. This path is exercised on Linux against the same H00S02 firmware.
final class HidapiBackend: HIDBackend, @unchecked Sendable {
    var onReport: ((Data) -> Void)?

    private let lock = NSLock()
    private var handle: OpaquePointer?
    private var running = false
    private var readThread: Thread?
    private var finished: DispatchSemaphore?

    func open(vendorID: Int, productID: Int) throws {
        _ = hid_init()
        let opened = Self.openMatching(vendorID: UInt16(vendorID), productID: UInt16(productID))
        guard let h = opened else { throw CybError.deviceNotFound }
        _ = hid_set_nonblocking(h, 0)

        let done = DispatchSemaphore(value: 0)
        lock.lock()
        handle = h
        running = true
        finished = done
        lock.unlock()

        let t = Thread { [weak self] in self?.readLoop(done) }
        t.name = "cybnfc.hid"
        t.stackSize = 1 << 20
        readThread = t
        t.start()
    }

    private func readLoop(_ done: DispatchSemaphore) {
        defer { done.signal() }
        var buffer = [UInt8](repeating: 0, count: 64)
        while true {
            lock.lock()
            let go = running
            let h = handle
            lock.unlock()
            guard go, let h else { break }
            let n = buffer.withUnsafeMutableBufferPointer { hid_read_timeout(h, $0.baseAddress, 64, 250) }
            if n > 0 {
                onReport?(Data(buffer[0 ..< Int(n)]))
            } else if n < 0 {
                break // device error / unplugged
            }
        }
    }

    func close() {
        lock.lock()
        running = false
        let h = handle
        let done = finished
        lock.unlock()
        // Let the reader thread leave hid_read_timeout before freeing the handle (it polls `running`
        // every 250 ms). Skip the wait when close() is called from the reader thread itself.
        if Thread.current !== readThread { done?.wait() }
        if let h { hid_close(h) }
        lock.lock()
        handle = nil
        finished = nil
        lock.unlock()
        readThread = nil
    }

    func write(_ report: [UInt8]) throws {
        lock.lock()
        let h = handle
        lock.unlock()
        guard let h else { throw CybError.notConnected }
        // hidapi takes the report number as the first byte; this device uses unnumbered reports, so
        // prepend 0x00. hidraw strips it for devices without numbered reports.
        var framed = [UInt8](repeating: 0, count: 1)
        framed.append(contentsOf: report)
        let n = framed.withUnsafeBufferPointer { hid_write(h, $0.baseAddress, framed.count) }
        guard n >= 0 else { throw CybError.writeFailed(Int32(truncatingIfNeeded: n)) }
    }

    /// Prefer the interface carrying the vendor-defined usage page (0xFF00) when the OS exposes it;
    /// otherwise open the first matching VID/PID.
    private static func openMatching(vendorID: UInt16, productID: UInt16) -> OpaquePointer? {
        guard let list = hid_enumerate(vendorID, productID) else {
            return hid_open(vendorID, productID, nil)
        }
        defer { hid_free_enumeration(list) }
        var fallback: String?
        var node: UnsafeMutablePointer<hid_device_info>? = list
        while let info = node {
            let entry = info.pointee
            if let pathPtr = entry.path {
                let path = String(cString: pathPtr)
                if fallback == nil { fallback = path }
                if entry.usage_page == 0xFF00, let opened = hid_open_path(path) {
                    return opened
                }
            }
            node = entry.next
        }
        if let fallback, let opened = hid_open_path(fallback) { return opened }
        return hid_open(vendorID, productID, nil)
    }
}

func makeHIDBackend() -> HIDBackend { HidapiBackend() }

func hidBackendIsPresent(vendorID: Int, productID: Int) -> Bool {
    _ = hid_init()
    guard let list = hid_enumerate(UInt16(vendorID), UInt16(productID)) else { return false }
    hid_free_enumeration(list)
    return true
}
#endif
