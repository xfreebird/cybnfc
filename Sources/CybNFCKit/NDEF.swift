import Foundation

/// NDEF message builders (NFC Forum spec — fully standard, independent of the reader).
public enum NDEF {
    /// Wrap an NDEF message in the Type-2-tag TLV the NTAG expects (0x03, length, message, 0xFE).
    public static func tlv(_ message: Data) -> Data {
        var out = Data([0x03])
        if message.count < 0xFF { out.append(UInt8(message.count)) }
        else { out.append(contentsOf: [0xFF, UInt8(message.count >> 8), UInt8(message.count & 0xFF)]) }
        out.append(message)
        out.append(0xFE)
        return out
    }

    private static func record(tnf: UInt8, type: Data, payload: Data, first: Bool = true, last: Bool = true) -> Data {
        var header: UInt8 = tnf & 0x07
        if first { header |= 0x80 }           // MB
        if last { header |= 0x40 }            // ME
        if payload.count < 256 { header |= 0x10 } // SR (short record)
        var r = Data([header, UInt8(type.count)])
        if payload.count < 256 { r.append(UInt8(payload.count)) }
        else { r.append(contentsOf: [UInt8(payload.count >> 24), UInt8(payload.count >> 16), UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]) }
        r.append(type); r.append(payload)
        return r
    }

    private static let uriPrefixes = ["", "http://www.", "https://www.", "http://", "https://",
                                      "tel:", "mailto:", "ftp://anonymous:anonymous@", "ftp://ftp.",
                                      "ftps://", "sftp://", "smb://", "nfs://", "ftp://", "dav://",
                                      "news:", "telnet://", "imap:", "rtsp://", "urn:", "pop:",
                                      "sip:", "sips:", "tftp:", "btspp://", "btl2cap://", "btgoep://",
                                      "tcpobex://", "irdaobex://", "file://", "urn:epc:id:",
                                      "urn:epc:tag:", "urn:epc:pat:", "urn:epc:raw:", "urn:epc:", "urn:nfc:"]

    /// A "U" (URI) record with the best-matching abbreviation prefix.
    public static func uri(_ url: String) -> Data {
        var best = 0, bestLen = 0
        for (i, p) in uriPrefixes.enumerated() where !p.isEmpty && url.hasPrefix(p) && p.count > bestLen {
            best = i; bestLen = p.count
        }
        var payload = Data([UInt8(best)])
        payload.append(Data(url.dropFirst(bestLen).utf8))
        return record(tnf: 0x01, type: Data("U".utf8), payload: payload)
    }

    /// A "T" (text) record.
    public static func text(_ string: String, language: String = "en") -> Data {
        var payload = Data([UInt8(language.utf8.count)])
        payload.append(Data(language.utf8)); payload.append(Data(string.utf8))
        return record(tnf: 0x01, type: Data("T".utf8), payload: payload)
    }

    private static let wifiRecordType = Data("application/vnd.wfa.wsc".utf8)

    public static func validWiFiCredentials(ssid: String, password: String) -> Bool {
        guard (1...32).contains(ssid.utf8.count) else { return false }
        if (8...63).contains(password.utf8.count) { return true }
        return password.utf8.count == 64 && password.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }

    /// A Wi-Fi Simple Config record (joins a WPA2/PSK network).
    public static func wifi(ssid: String, password: String, auth: String = "WPA2PSK") -> Data {
        func tlv16(_ id: UInt16, _ v: Data) -> Data {
            Data([UInt8(id >> 8), UInt8(id & 0xFF), UInt8(v.count >> 8), UInt8(v.count & 0xFF)]) + v
        }
        let authVal: Data = auth == "OPEN" ? Data([0x00,0x01]) : auth == "WPA2PSK" ? Data([0x00,0x20]) : Data([0x00,0x22])
        var cred = Data()
        cred += tlv16(0x1045, Data(ssid.utf8))                 // SSID
        cred += tlv16(0x1003, authVal)                         // Auth type
        cred += tlv16(0x100F, Data([0x00,0x08]))               // Encryption: AES
        cred += tlv16(0x1027, Data(password.utf8))             // Network key
        let msg = tlv16(0x100E, cred)                          // Credential
        return record(tnf: 0x02, type: wifiRecordType, payload: msg)
    }

    /// A vCard (business card) record.
    public static func vcard(name: String, phone: String = "", email: String = "", org: String = "") -> Data {
        var v = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:\(name)\r\nFN:\(name)\r\n"
        if !org.isEmpty { v += "ORG:\(org)\r\n" }
        if !phone.isEmpty { v += "TEL;TYPE=CELL:\(phone)\r\n" }
        if !email.isEmpty { v += "EMAIL:\(email)\r\n" }
        v += "END:VCARD\r\n"
        return record(tnf: 0x02, type: Data("text/vcard".utf8), payload: Data(v.utf8))
    }
}

extension NDEF {
    enum StickerRecordError: LocalizedError {
        case malformed
        case unsupported

        var errorDescription: String? {
            switch self {
            case .malformed: return "The NFC message is incomplete or malformed. Read the sticker again."
            case .unsupported: return "This sticker contains an unsupported NFC record."
            }
        }
    }

    static func stickerContent(_ message: Data) throws -> (preview: String, copyable: Bool) {
        var cursor = message.startIndex
        func take(_ count: Int) throws -> Data {
            guard count <= message.endIndex - cursor else { throw StickerRecordError.malformed }
            let start = cursor
            cursor += count
            return message[start..<cursor]
        }
        func byte() throws -> UInt8 {
            guard cursor < message.endIndex else { throw StickerRecordError.malformed }
            defer { cursor += 1 }
            return message[cursor]
        }

        var previews: [String] = []
        while cursor < message.endIndex {
            let flags = try byte()
            let isFirst = flags & 0x80 != 0
            let isLast = flags & 0x40 != 0
            guard isFirst == previews.isEmpty else { throw StickerRecordError.malformed }
            // The editor produces a single short MIME record for Wi-Fi settings.
            let isSingleMIME = flags == 0xD2
            guard isSingleMIME || (flags & 0x20 == 0 && flags & 0x07 == 0x01) else { throw StickerRecordError.unsupported }
            let typeLength = Int(try byte())
            let lengthBytes = try take(flags & 0x10 == 0 ? 4 : 1)
            let payloadLength = lengthBytes.reduce(0) { ($0 << 8) | Int($1) }
            let idLength = flags & 0x08 == 0 ? 0 : Int(try byte())
            let type = try take(typeLength)
            _ = try take(idLength)
            let payload = try take(payloadLength)
            guard isLast == (cursor == message.endIndex) else { throw StickerRecordError.malformed }
            if isSingleMIME {
                guard type == wifiRecordType else { throw StickerRecordError.unsupported }
                try validateEditorWiFiPayload(payload)
                return ("Wi-Fi network settings", false)
            }
            guard type.count == 1, let name = type.first else { throw StickerRecordError.unsupported }
            switch name {
            case 0x54:
                previews.append(try textPreview(payload))
            case 0x55:
                guard let code = payload.first, Int(code) < uriPrefixes.count,
                      let remainder = String(data: payload.dropFirst(), encoding: .utf8)
                else { throw StickerRecordError.malformed }
                let link = uriPrefixes[Int(code)] + remainder
                guard !link.isEmpty, link.rangeOfCharacter(from: .controlCharacters) == nil
                else { throw StickerRecordError.malformed }
                previews.append(link)
            default:
                throw StickerRecordError.unsupported
            }
        }
        guard !previews.isEmpty else { throw StickerRecordError.malformed }
        return (previews.joined(separator: "\n"), true)
    }

    private static func validateEditorWiFiPayload(_ payload: Data) throws {
        var remaining = payload[...]
        func attribute(_ tag: UInt16) throws -> Data {
            guard remaining.count >= 4 else { throw StickerRecordError.malformed }
            let prefix = remaining.startIndex
            let actualTag = UInt16(remaining[prefix]) << 8 | UInt16(remaining[prefix + 1])
            let length = Int(remaining[prefix + 2]) << 8 | Int(remaining[prefix + 3])
            guard actualTag == tag, length <= remaining.count - 4 else { throw StickerRecordError.malformed }
            let value = remaining.dropFirst(4).prefix(length)
            remaining = remaining.dropFirst(4 + length)
            return value
        }

        let credential = try attribute(0x100E)
        guard remaining.isEmpty else { throw StickerRecordError.malformed }
        remaining = credential
        let network = try attribute(0x1045)
        let authentication = try attribute(0x1003)
        let encryption = try attribute(0x100F)
        let key = try attribute(0x1027)
        guard remaining.isEmpty, authentication == Data([0, 0x20]), encryption == Data([0, 8]),
              let ssid = String(data: network, encoding: .utf8),
              let password = String(data: key, encoding: .utf8),
              validWiFiCredentials(ssid: ssid, password: password) else { throw StickerRecordError.malformed }
    }

    private static func textPreview(_ payload: Data) throws -> String {
        guard let status = payload.first else { throw StickerRecordError.malformed }
        let languageLength = Int(status & 0x3F)
        let language = payload.dropFirst().prefix(languageLength)
        guard languageLength > 0, language.count == languageLength,
              language.allSatisfy({ (0x21...0x7E).contains($0) })
        else { throw StickerRecordError.malformed }

        var textBytes = payload.dropFirst(1 + languageLength)
        var encoding: String.Encoding = .utf8
        if status & 0x80 != 0 {
            guard textBytes.count.isMultiple(of: 2) else { throw StickerRecordError.malformed }
            encoding = .utf16BigEndian
            if textBytes.starts(with: [0xFF, 0xFE]) {
                encoding = .utf16LittleEndian
                textBytes = textBytes.dropFirst(2)
            } else if textBytes.starts(with: [0xFE, 0xFF]) {
                textBytes = textBytes.dropFirst(2)
            }
        }
        guard let string = String(data: textBytes, encoding: encoding) else { throw StickerRecordError.malformed }
        return string.isEmpty ? "(Empty text)" : string
    }
}
