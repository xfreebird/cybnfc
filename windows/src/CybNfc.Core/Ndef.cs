using System.Text;

namespace CybNfc;

public sealed class NdefException(string message) : CybException(message);

/// <summary>NDEF message builders and sticker-content parsing (NFC Forum spec). Port of Swift <c>NDEF</c>.</summary>
public static class Ndef
{
    internal static readonly string[] UriPrefixes =
    {
        "", "http://www.", "https://www.", "http://", "https://",
        "tel:", "mailto:", "ftp://anonymous:anonymous@", "ftp://ftp.",
        "ftps://", "sftp://", "smb://", "nfs://", "ftp://", "dav://",
        "news:", "telnet://", "imap:", "rtsp://", "urn:", "pop:",
        "sip:", "sips:", "tftp:", "btspp://", "btl2cap://", "btgoep://",
        "tcpobex://", "irdaobex://", "file://", "urn:epc:id:",
        "urn:epc:tag:", "urn:epc:pat:", "urn:epc:raw:", "urn:epc:", "urn:nfc:",
    };

    private static readonly byte[] WifiRecordType = Encoding.ASCII.GetBytes("application/vnd.wfa.wsc");

    private const string Malformed = "The NFC message is incomplete or malformed. Read the sticker again.";
    private const string Unsupported = "This sticker contains an unsupported NFC record.";

    // Tag data is untrusted: decode strictly, so invalid bytes are rejected instead of being replaced
    // with U+FFFD (the Encoding.UTF8 / Encoding.Unicode singletons substitute silently).
    private static readonly Encoding StrictUtf8 = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);
    private static readonly Encoding StrictUtf16BE = new UnicodeEncoding(bigEndian: true, byteOrderMark: false, throwOnInvalidBytes: true);
    private static readonly Encoding StrictUtf16LE = new UnicodeEncoding(bigEndian: false, byteOrderMark: false, throwOnInvalidBytes: true);

    private static string Decode(Encoding encoding, ReadOnlySpan<byte> bytes)
    {
        try { return encoding.GetString(bytes); }
        catch (DecoderFallbackException) { throw new NdefException(Malformed); }
    }

    /// <summary>Unicode general categories Cc and Cf, as Foundation's <c>CharacterSet.controlCharacters</c>.</summary>
    private static bool IsControlCharacter(char c) =>
        char.GetUnicodeCategory(c) is System.Globalization.UnicodeCategory.Control or System.Globalization.UnicodeCategory.Format;

    /// <summary>Wrap an NDEF message in the Type-2-tag TLV (0x03, length, message, 0xFE).</summary>
    public static byte[] Tlv(byte[] message)
    {
        var o = new List<byte> { 0x03 };
        if (message.Length < 0xFF) o.Add((byte)message.Length);
        else { o.Add(0xFF); o.Add((byte)(message.Length >> 8)); o.Add((byte)(message.Length & 0xFF)); }
        o.AddRange(message);
        o.Add(0xFE);
        return o.ToArray();
    }

    private static byte[] Record(byte tnf, byte[] type, byte[] payload, bool first = true, bool last = true)
    {
        byte header = (byte)(tnf & 0x07);
        if (first) header |= 0x80;   // MB
        if (last) header |= 0x40;    // ME
        if (payload.Length < 256) header |= 0x10; // SR
        var r = new List<byte> { header, (byte)type.Length };
        if (payload.Length < 256) r.Add((byte)payload.Length);
        else r.AddRange(new[] { (byte)(payload.Length >> 24), (byte)(payload.Length >> 16), (byte)(payload.Length >> 8), (byte)(payload.Length & 0xFF) });
        r.AddRange(type);
        r.AddRange(payload);
        return r.ToArray();
    }

    public static byte[] Uri(string url)
    {
        int best = 0, bestLen = 0;
        for (int i = 0; i < UriPrefixes.Length; i++)
        {
            var p = UriPrefixes[i];
            if (p.Length > 0 && url.StartsWith(p, StringComparison.Ordinal) && p.Length > bestLen) { best = i; bestLen = p.Length; }
        }
        var payload = new List<byte> { (byte)best };
        payload.AddRange(Encoding.UTF8.GetBytes(url.Substring(bestLen)));
        return Record(0x01, Encoding.ASCII.GetBytes("U"), payload.ToArray());
    }

    public static byte[] Text(string text, string language = "en")
    {
        var lang = Encoding.UTF8.GetBytes(language);
        var payload = new List<byte> { (byte)lang.Length };
        payload.AddRange(lang);
        payload.AddRange(Encoding.UTF8.GetBytes(text));
        return Record(0x01, Encoding.ASCII.GetBytes("T"), payload.ToArray());
    }

    public static bool ValidWiFiCredentials(string ssid, string password)
    {
        int ssidLen = Encoding.UTF8.GetByteCount(ssid);
        if (ssidLen < 1 || ssidLen > 32) return false;
        int pwLen = Encoding.UTF8.GetByteCount(password);
        if (pwLen >= 8 && pwLen <= 63) return true;
        return pwLen == 64 && password.All(c => (c >= '0' && c <= '9') || (c >= 'A' && c <= 'F') || (c >= 'a' && c <= 'f'));
    }

    public static byte[] Wifi(string ssid, string password, string auth = "WPA2PSK")
    {
        static byte[] Tlv16(ushort id, byte[] v)
        {
            var o = new List<byte> { (byte)(id >> 8), (byte)(id & 0xFF), (byte)(v.Length >> 8), (byte)(v.Length & 0xFF) };
            o.AddRange(v);
            return o.ToArray();
        }
        byte[] authVal = auth == "OPEN" ? new byte[] { 0x00, 0x01 } : auth == "WPA2PSK" ? new byte[] { 0x00, 0x20 } : new byte[] { 0x00, 0x22 };
        var cred = new List<byte>();
        cred.AddRange(Tlv16(0x1045, Encoding.UTF8.GetBytes(ssid)));
        cred.AddRange(Tlv16(0x1003, authVal));
        cred.AddRange(Tlv16(0x100F, new byte[] { 0x00, 0x08 }));
        cred.AddRange(Tlv16(0x1027, Encoding.UTF8.GetBytes(password)));
        var msg = Tlv16(0x100E, cred.ToArray());
        return Record(0x02, WifiRecordType, msg);
    }

    /// <summary>A vCard (business card) record.</summary>
    public static byte[] Vcard(string name, string phone = "", string email = "", string org = "")
    {
        var v = new StringBuilder($"BEGIN:VCARD\r\nVERSION:3.0\r\nN:{name}\r\nFN:{name}\r\n");
        if (org.Length > 0) v.Append($"ORG:{org}\r\n");
        if (phone.Length > 0) v.Append($"TEL;TYPE=CELL:{phone}\r\n");
        if (email.Length > 0) v.Append($"EMAIL:{email}\r\n");
        v.Append("END:VCARD\r\n");
        return Record(0x02, Encoding.ASCII.GetBytes("text/vcard"), Encoding.UTF8.GetBytes(v.ToString()));
    }

    /// <summary>Decode an NDEF message to a preview string and whether its records are copyable text/URIs.</summary>
    public static (string Preview, bool Copyable) StickerContent(byte[] message)
    {
        int cursor = 0;
        byte[] Take(long count)   // long: a 4-byte record length can exceed Int32
        {
            if (count > message.Length - cursor) throw new NdefException(Malformed);
            var slice = message[cursor..(cursor + (int)count)];
            cursor += (int)count;
            return slice;
        }
        byte Byte()
        {
            if (cursor >= message.Length) throw new NdefException(Malformed);
            return message[cursor++];
        }

        var previews = new List<string>();
        while (cursor < message.Length)
        {
            byte flags = Byte();
            bool isFirst = (flags & 0x80) != 0;
            bool isLast = (flags & 0x40) != 0;
            if (isFirst != (previews.Count == 0)) throw new NdefException(Malformed);
            bool isSingleMIME = flags == 0xD2;
            if (!(isSingleMIME || ((flags & 0x20) == 0 && (flags & 0x07) == 0x01)))
                throw new NdefException(Unsupported);
            int typeLength = Byte();
            var lengthBytes = Take((flags & 0x10) == 0 ? 4 : 1);
            long payloadLength = 0;
            foreach (var b in lengthBytes) payloadLength = (payloadLength << 8) | b;
            int idLength = (flags & 0x08) == 0 ? 0 : Byte();
            var type = Take(typeLength);
            Take(idLength);
            var payload = Take(payloadLength);
            if (isLast != (cursor == message.Length)) throw new NdefException(Malformed);

            if (isSingleMIME)
            {
                if (!type.SequenceEqual(WifiRecordType)) throw new NdefException(Unsupported);
                ValidateEditorWiFiPayload(payload);
                return ("Wi-Fi network settings", false);
            }
            if (type.Length != 1) throw new NdefException(Unsupported);
            switch (type[0])
            {
                case 0x54:
                    previews.Add(TextPreview(payload));
                    break;
                case 0x55:
                    if (payload.Length < 1 || payload[0] >= UriPrefixes.Length)
                        throw new NdefException(Malformed);
                    var link = UriPrefixes[payload[0]] + Decode(StrictUtf8, payload.AsSpan(1));
                    if (link.Length == 0 || link.Any(IsControlCharacter))
                        throw new NdefException(Malformed);
                    previews.Add(link);
                    break;
                default:
                    throw new NdefException(Unsupported);
            }
        }
        if (previews.Count == 0) throw new NdefException(Malformed);
        return (string.Join("\n", previews), true);
    }

    private static void ValidateEditorWiFiPayload(byte[] payload)
    {
        ReadOnlyMemory<byte> remaining = payload;
        byte[] Attribute(ushort tag)
        {
            var span = remaining.Span;
            if (span.Length < 4) throw new NdefException(Malformed);
            ushort actualTag = (ushort)((span[0] << 8) | span[1]);
            int length = (span[2] << 8) | span[3];
            if (actualTag != tag || length > span.Length - 4) throw new NdefException(Malformed);
            var value = remaining.Slice(4, length).ToArray();
            remaining = remaining.Slice(4 + length);
            return value;
        }

        var credential = Attribute(0x100E);
        if (!remaining.IsEmpty) throw new NdefException(Malformed);
        remaining = credential;
        var network = Attribute(0x1045);
        var authentication = Attribute(0x1003);
        var encryption = Attribute(0x100F);
        var key = Attribute(0x1027);
        bool ok = remaining.IsEmpty
            && authentication.AsSpan().SequenceEqual(new byte[] { 0, 0x20 })
            && encryption.AsSpan().SequenceEqual(new byte[] { 0, 8 })
            && ValidWiFiCredentials(Decode(StrictUtf8, network), Decode(StrictUtf8, key));
        if (!ok) throw new NdefException(Malformed);
    }

    private static string TextPreview(byte[] payload)
    {
        if (payload.Length < 1) throw new NdefException(Malformed);
        byte status = payload[0];
        int languageLength = status & 0x3F;
        if (languageLength <= 0 || payload.Length < 1 + languageLength) throw new NdefException(Malformed);
        for (int i = 1; i <= languageLength; i++)
            if (!(payload[i] >= 0x21 && payload[i] <= 0x7E)) throw new NdefException(Malformed);

        var textBytes = payload[(1 + languageLength)..];
        var encoding = StrictUtf8;
        if ((status & 0x80) != 0)
        {
            if (textBytes.Length % 2 != 0) throw new NdefException(Malformed);
            encoding = StrictUtf16BE;
            if (textBytes.Length >= 2 && textBytes[0] == 0xFF && textBytes[1] == 0xFE)
            { encoding = StrictUtf16LE; textBytes = textBytes[2..]; }
            else if (textBytes.Length >= 2 && textBytes[0] == 0xFE && textBytes[1] == 0xFF)
            { textBytes = textBytes[2..]; }
        }
        string text = Decode(encoding, textBytes);
        return text.Length == 0 ? "(Empty text)" : text;
    }
}
