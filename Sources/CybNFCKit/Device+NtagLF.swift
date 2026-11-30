import Foundation

// MARK: NTAG / Ultralight

extension CybDevice {
    /// Read an NTAG/Ultralight dump. Request (derived): [uid/pwd(8), startPage, …] = 16 bytes.
    /// Returns the raw reply; `NtagDump` wraps the page data region.
    public func ntagRead(uid: Data = Data(count: 8), startPage: UInt8 = 0) throws -> (NtagDump, Data) {
        var p = Data(uid.prefix(8)); p.append(contentsOf: repeatElement(0, count: 8 - p.count))
        p.append(startPage); p.append(contentsOf: repeatElement(0, count: 16 - p.count))
        let d = try request(Cmd.ntagReadCard.rawValue, p, timeout: 3)
        // Page data follows a short status header; expose everything and a 4-byte-page view.
        let body = d.count > 4 ? d.suffix(from: d.startIndex + 0) : d
        return (NtagDump(pageCount: body.count / 4, data: Data(body)), d)
    }

    public func ntagInfo() throws -> Data { try request(Cmd.ntagGetInfo.rawValue, Data(count: 8), timeout: 3) }

    /// Write raw page data (e.g. an NDEF message) starting at `startPage`.
    /// Request (derived): [startPage, pageCount, data(pageCount*4)].
    @discardableResult
    public func ntagWrite(pages: Data, startPage: UInt8 = 4) throws -> Data {
        let count = UInt8((pages.count + 3) / 4)
        var padded = pages; if padded.count % 4 != 0 { padded.append(contentsOf: repeatElement(0, count: 4 - padded.count % 4)) }
        var p = Data([startPage, count]); p.append(padded)
        return try request(Cmd.ntagWriteCard.rawValue, p, timeout: 5)
    }

    /// Write an NDEF message to an NTAG (TLV-wrapped, from page 4).
    @discardableResult
    public func ntagWriteNDEF(_ message: Data, startPage: UInt8 = 4) throws -> Data {
        try ntagWrite(pages: NDEF.tlv(message), startPage: startPage)
    }

    @discardableResult
    public func ntagFormat(uid: Data = Data(count: 8)) throws -> Data {
        var p = Data(uid.prefix(8)); p.append(contentsOf: repeatElement(0, count: 8 - p.count))
        return try request(Cmd.ntagFormat.rawValue, p, timeout: 5)
    }
}

// MARK: LF 125 kHz

extension CybDevice {
    /// Read a 125 kHz tag. `format`: 0 = auto-scan 125–500 kHz. Request (derived) = [format, 0].
    public func lfRead(format: UInt8 = 0) throws -> LFCard {
        let d = try request(Cmd.lfReadID.rawValue, Data([format, 0]), timeout: 5)
        return LFCard(format: format == 0 ? "auto" : "fmt \(format)", raw: d)
    }

    /// Clone a 125 kHz ID/HID number onto a writable tag (T5577/EM4305/…).
    /// Request (derived): the 24-byte block returned by `lfRead` (echo the captured card record).
    @discardableResult
    public func lfWrite(record: Data) throws -> Data {
        var p = record.prefix(24); if p.count < 24 { p.append(contentsOf: repeatElement(0, count: 24 - p.count)) }
        return try request(Cmd.lfWriteID.rawValue, Data(p), timeout: 20)
    }
}
