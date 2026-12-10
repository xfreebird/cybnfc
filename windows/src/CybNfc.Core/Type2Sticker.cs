using System.Security.Cryptography;

namespace CybNfc;

public sealed class Type2StickerException(string message) : CybException(message);

/// <summary>Public NDEF content from a page-zero NTAG21x memory image. Port of Swift <c>Type2Sticker</c>.</summary>
public sealed class Type2Sticker : IEquatable<Type2Sticker>
{
    public byte[] Uid { get; }
    public string Model { get; }
    public int Capacity { get; }
    public byte[]? Message { get; }
    public string? Preview { get; }
    public bool HasCopyableContent { get; }
    public string? WriteRestriction { get; }

    public bool CanWrite => WriteRestriction is null;
    public bool RequiresReplacement => Message is not null || _emptyDataFingerprint is not null;

    private readonly int _ndefOffset;              // relative to page 4, in bytes
    public int NdefTypeOffsetInFirstPage => _ndefOffset % 4;
    private readonly byte[] _leadingPageBytes;
    private readonly int? _trailingDataEnd;        // end of nonzero data after the terminator, relative to page 4
    private readonly byte[]? _emptyDataFingerprint;

    private Type2Sticker(byte[] uid, string model, int capacity, byte[]? message, string? preview,
        bool hasCopyableContent, string? writeRestriction, int ndefOffset, byte[] leadingPageBytes,
        int? trailingDataEnd, byte[]? emptyDataFingerprint)
    {
        Uid = uid; Model = model; Capacity = capacity; Message = message; Preview = preview;
        HasCopyableContent = hasCopyableContent; WriteRestriction = writeRestriction;
        _ndefOffset = ndefOffset; _leadingPageBytes = leadingPageBytes;
        _trailingDataEnd = trailingDataEnd; _emptyDataFingerprint = emptyDataFingerprint;
    }

    public static Type2Sticker Parse(byte[] dump)
    {
        var b = dump;
        if (b.Length < 16) throw new Type2StickerException("The reader returned an incomplete sticker image. Hold one sticker still and read it again.");
        if (!(b[0] == 0x04 && b[3] == (0x88 ^ b[0] ^ b[1] ^ b[2]) && b[8] == (b[4] ^ b[5] ^ b[6] ^ b[7]) && b[12] == 0xE1 && b[13] == 0x10))
            throw new Type2StickerException("Use an NTAG213, NTAG215 or NTAG216 sticker formatted for NDEF.");
        if (b[15] >> 4 != 0) throw new Type2StickerException("This sticker restricts reading its data area. Use a sticker with public text or links.");

        string model; int lockPage;
        switch (b[14])
        {
            case 0x12: model = "NTAG213"; lockPage = 0x28; break;
            case 0x3E: model = "NTAG215"; lockPage = 0x82; break;
            case 0x6D: model = "NTAG216"; lockPage = 0xE2; break;
            default: throw new Type2StickerException("Use an NTAG213, NTAG215 or NTAG216 sticker formatted for NDEF.");
        }

        int capacity = b[14] * 8;
        if (b.Length < 16 + capacity) throw new Type2StickerException("The reader returned an incomplete sticker image. Hold one sticker still and read it again.");
        string? writeRestriction = Restriction(b, lockPage, (16 + capacity) / 4);
        var area = b[16..(16 + capacity)];
        var (message, offset, end) = ReadTLV(area, hasFactoryLockTLV: lockPage == 0x28);
        (string Preview, bool Copyable)? content = message is null ? null : Ndef.StickerContent(message);

        int? trailingDataEnd = null;
        for (int i = area.Length - 1; i >= end; i--) { if (area[i] != 0) { trailingDataEnd = i + 1; break; } }
        bool needsCleanup = message is null && trailingDataEnd is not null;

        var uid = new byte[7];
        Array.Copy(b, 0, uid, 0, 3);
        Array.Copy(b, 4, uid, 3, 4);

        var leading = area[((offset / 4) * 4)..offset];
        byte[]? fingerprint = needsCleanup ? SHA256.HashData(area) : null;

        return new Type2Sticker(uid, model, capacity, message,
            needsCleanup ? "No active NFC message. Replacing the content will erase the remaining data in the message area." : content?.Preview,
            content?.Copyable == true, writeRestriction, offset, leading, trailingDataEnd, fingerprint);
    }

    private static string? Restriction(byte[] b, int lockPage, int endPage)
    {
        int lockByte = lockPage * 4;
        int config = lockByte + 4;
        if (b.Length > config + 4)
        {
            bool protectionInDataArea = b[config + 3] < endPage;
            if (protectionInDataArea && (b[config + 4] & 0x80) != 0)
                throw new Type2StickerException("This sticker restricts reading its data area. Use a sticker with public text or links.");
            if (protectionInDataArea) return "This sticker has password-protected pages. Use an unlocked destination.";
            if ((b[config] & 0xC0) != 0) return "This sticker inserts live data into its pages. Use a destination with static storage.";
        }
        if (b[15] != 0) return "The sticker declares its data area read-only. Use a writable destination.";
        if ((b[10] & 0xF0) != 0 || b[11] != 0) return "This sticker has locked data pages. Use an unlocked destination.";
        if (!(b.Length > config + 4)) return "The reader could not confirm the sticker's write settings. Read the destination again.";
        if (b[lockByte] != 0 || b[lockByte + 1] != 0) return "This sticker has locked data pages. Use an unlocked destination.";
        return null;
    }

    private static (byte[]? Message, int Offset, int End) ReadTLV(byte[] area, bool hasFactoryLockTLV)
    {
        byte[] factoryLock = { 0x01, 0x03, 0xA0, 0x0C, 0x34 };
        int cursor = 0, prefixEnd = 0;
        int? ndefOffset = null;
        byte[]? message = null;
        while (cursor < area.Length)
        {
            byte tag = area[cursor];
            if (tag == 0x00) { cursor += 1; }
            else if (tag == 0xFE) { return (message, ndefOffset ?? prefixEnd, cursor + 1); }
            else if (tag == 0x01 && hasFactoryLockTLV && prefixEnd == 0 && ndefOffset is null
                     && cursor + factoryLock.Length <= area.Length && area[cursor..(cursor + factoryLock.Length)].SequenceEqual(factoryLock))
            {
                cursor += factoryLock.Length;
                prefixEnd = cursor;
            }
            else if (tag == 0x03 && ndefOffset is null)
            {
                ndefOffset = cursor;
                cursor += 1;
                if (cursor >= area.Length) throw new Type2StickerException("This sticker has a data layout the transfer tool cannot safely copy.");
                int size = area[cursor];
                cursor += 1;
                if (size == 0xFF)
                {
                    if (cursor + 2 > area.Length) throw new Type2StickerException("This sticker has a data layout the transfer tool cannot safely copy.");
                    size = (area[cursor] << 8) | area[cursor + 1];
                    if (size < 0xFF) throw new Type2StickerException("This sticker has a data layout the transfer tool cannot safely copy.");
                    cursor += 2;
                }
                if (cursor + size > area.Length) throw new Type2StickerException("This sticker has a data layout the transfer tool cannot safely copy.");
                if (size > 0) message = area[cursor..(cursor + size)];
                cursor += size;
            }
            else { throw new Type2StickerException("This sticker has a data layout the transfer tool cannot safely copy."); }
        }
        return (message, ndefOffset ?? prefixEnd, cursor);
    }

    public bool CanStore(byte[] message)
    {
        try { PagesForWriting(message); return true; } catch { return false; }
    }

    public bool VerifiesWrite(byte[] expectedMessage, Type2Sticker destination) =>
        BytesEqual(Uid, destination.Uid)
        && BytesEqual(Message, expectedMessage)
        && (destination._emptyDataFingerprint is null || _trailingDataEnd is null);

    /// <summary>Page-aligned write data: the destination's own TLV prefix plus the new NDEF message.</summary>
    public (byte StartPage, byte[] Pages) PagesForWriting(byte[] message)
    {
        if (WriteRestriction is not null) throw new Type2StickerException(WriteRestriction);
        int remaining = Capacity - _ndefOffset;
        int headerSize = message.Length < 0xFF ? 2 : 4;
        if (message.Length > remaining - headerSize) throw new Type2StickerException("The message is too large for this sticker.");
        _ = Ndef.StickerContent(message);

        var pages = new List<byte>(_leadingPageBytes);
        var tlv = Ndef.Tlv(message);
        pages.AddRange(tlv.Take(remaining));

        int eraseThrough;
        if (Message is not null)
        {
            int previousHeader = Message.Length < 0xFF ? 2 : 4;
            eraseThrough = _ndefOffset + previousHeader + Message.Length;
        }
        else
        {
            eraseThrough = _trailingDataEnd ?? _ndefOffset;
        }
        int pageStart = _ndefOffset - _leadingPageBytes.Length;
        int bytesToClear = eraseThrough - (pageStart + pages.Count);
        if (bytesToClear > 0) pages.AddRange(new byte[bytesToClear]);
        int padding = (4 - pages.Count % 4) % 4;
        if (padding > 0) pages.AddRange(new byte[padding]);
        return ((byte)(4 + _ndefOffset / 4), pages.ToArray());
    }

    // MARK: equality (mirrors Swift's synthesized Equatable over all stored properties)

    public bool Equals(Type2Sticker? o) =>
        o is not null && BytesEqual(Uid, o.Uid) && Model == o.Model && Capacity == o.Capacity
        && BytesEqual(Message, o.Message) && Preview == o.Preview && HasCopyableContent == o.HasCopyableContent
        && WriteRestriction == o.WriteRestriction && _ndefOffset == o._ndefOffset
        && BytesEqual(_leadingPageBytes, o._leadingPageBytes) && _trailingDataEnd == o._trailingDataEnd
        && BytesEqual(_emptyDataFingerprint, o._emptyDataFingerprint);
    public override bool Equals(object? obj) => Equals(obj as Type2Sticker);
    public override int GetHashCode() => HashCode.Combine(Hex.Of(Uid), Model, Capacity, _ndefOffset, Preview);
    public static bool operator ==(Type2Sticker? a, Type2Sticker? b) => a is null ? b is null : a.Equals(b);
    public static bool operator !=(Type2Sticker? a, Type2Sticker? b) => !(a == b);

    internal static bool BytesEqual(byte[]? a, byte[]? b)
    {
        if (a is null) return b is null;
        return b is not null && a.AsSpan().SequenceEqual(b);
    }
}
