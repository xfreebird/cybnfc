#if canImport(IOKit)
import Foundation
import IOKit
import IOKit.hid

/// macOS HID transport over IOKit / IOHIDManager. Verified byte-for-byte against an H00S02 unit.
/// The reader runs on a private thread with its own run-loop; inbound reports are delivered through
/// `onReport` from that thread.
final class IOKitBackend: HIDBackend, @unchecked Sendable {
    var onReport: ((Data) -> Void)?

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var thread: Thread?
    private var sessionEnded: DispatchGroup?

    func open(vendorID: Int, productID: Int) throws {
        let ready = DispatchSemaphore(value: 0)
        let ended = DispatchGroup()
        ended.enter()
        var setupError: CybError?
        let t = Thread { [weak self] in
            defer { ended.leave() }
            guard let self else { return }
            let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            let match: [String: Any] = [
                kIOHIDVendorIDKey: vendorID,
                kIOHIDProductIDKey: productID,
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
                let me = Unmanaged<IOKitBackend>.fromOpaque(ctx!).takeUnretainedValue()
                me.onReport?(Data(bytes: report, count: len))
            }, ctx)
            defer { IOHIDDeviceRegisterInputReportCallback(dev, buffer, 64, nil, nil) }
            self.manager = mgr
            self.device = dev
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
    }

    func close() {
        thread?.cancel()
        if Thread.current !== thread { sessionEnded?.wait() }
        sessionEnded = nil
        thread = nil
        device = nil
        manager = nil
    }

    func write(_ report: [UInt8]) throws {
        guard let device else { throw CybError.notConnected }
        let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, report, report.count)
        guard r == kIOReturnSuccess else { throw CybError.writeFailed(r) }
    }
}

func makeHIDBackend() -> HIDBackend { IOKitBackend() }

func hidBackendIsPresent(vendorID: Int, productID: Int) -> Bool {
    let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID] as CFDictionary)
    IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
    defer { IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) }
    let set = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>
    return !(set?.isEmpty ?? true)
}
#endif
