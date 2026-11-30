import Foundation

/// 125 kHz door-fob capture built on the verified streaming scan protocol
/// (cmd 0x72, payload [mode, 1], 24-byte LF_ID_RES_CB updates until run_done).
extension CybDevice {
    /// Run the firmware's 125 kHz scan in `mode` (0 = EM4100/ID, 1 = HID Prox) and collect
    /// every 24-byte scan update in arrival order, until the firmware marks the scan finished
    /// (run_done). Stopping earlier leaves the scan streaming late frames into the next request.
    public func lfScanUpdates(mode: UInt8, timeout: TimeInterval = 10) throws -> [Data] {
        var updates: [Data] = []
        _ = try request(Cmd.lfReadID.rawValue, Data([mode, 1]), timeout: timeout,
                        updateCommand: nil, traceResponses: true, acceptingReply: { reply in
            _ = try Self.fobScanStatus(reply, mode: mode)
            updates.append(reply)
            return reply[reply.startIndex + 20] == 1
        }, onUpdate: { _ in })
        return updates
    }

    /// Scan both 125 kHz modes (EM4100/ID, then HID Prox) and return the detected fob,
    /// or nil when neither mode finds one. Read-only.
    public func scanDoorFob() throws -> DoorFob? {
        for mode: UInt8 in [0, 1] {
            let updates = try lfScanUpdates(mode: mode)
            if let fob = try DoorFob.parse(finalRecord: updates.last ?? Data(), mode: mode) {
                return fob
            }
        }
        return nil
    }

    /// Capture the door fob on the reader; throws when none responds.
    public func readDoorFob() throws -> DoorFob {
        guard let fob = try scanDoorFob() else { throw DoorFobError.noFob }
        return fob
    }

    /// Program a captured fob onto a writable 125 kHz blank (T5577/EM4305).
    /// The write payload echoes the captured 24-byte scan record — a derived layout that
    /// stays **unverified until a physical blank is tested**. The firmware is given no
    /// target identity. Read-back can only confirm the ID observed after writing.
    public func writeDoorFob(_ fob: DoorFob) throws {
        try writeDoorFob(fob, validateDestination: { _ in })
    }

    /// Validate the final scan against the caller's destination review. Throwing cancels the write.
    public func writeDoorFob(_ fob: DoorFob, validateDestination: (DoorFob?) throws -> Void) throws {
        let present = try scanDoorFob()
        guard present != fob else { throw DoorFobError.sourceStillPresent }
        try validateDestination(present)
        var payload = fob.record.prefix(24)
        if payload.count < 24 { payload.append(contentsOf: repeatElement(0, count: 24 - payload.count)) }
        _ = try request(Cmd.lfWriteID.rawValue, Data(payload), timeout: 20)
    }
}
