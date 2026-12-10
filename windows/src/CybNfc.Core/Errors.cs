namespace CybNfc;

/// <summary>Base for all reader/protocol errors, carrying a user-facing message.</summary>
public class CybException : Exception
{
    public CybException(string message) : base(message) { }
}

public sealed class NotConnectedException() : CybException("reader not connected");
public sealed class DeviceNotFoundException() : CybException("NFC-X reader (USB 0483:4343) not found — check the cable supports data");
public sealed class ReaderTimeoutException(ushort command) : CybException($"no reply to command 0x{command:X2}") { public ushort Command { get; } = command; }
public sealed class BadChecksumException(ushort command) : CybException($"corrupt reply to command 0x{command:X2}");
public sealed class ShortResponseException(ushort command, int got, int want) : CybException($"reply to 0x{command:X2} too short ({got}/{want})");
public sealed class OpenFailedException(string detail) : CybException($"could not open the reader ({detail})");
public sealed class WriteFailedException(string detail) : CybException($"USB write failed ({detail})");

public enum StickerTransportKind
{
    UnreadableReply, NoSticker, UnsupportedSticker, IncompleteRead, IncompleteWrite, DestinationChanged, ReaderStatus,
}

public sealed class StickerTransportException : CybException
{
    public StickerTransportKind Kind { get; }
    public StickerTransportException(StickerTransportKind kind) : base(Describe(kind, 0)) { Kind = kind; }
    public StickerTransportException(StickerTransportKind kind, uint status) : base(Describe(kind, status)) { Kind = kind; }

    private static string Describe(StickerTransportKind kind, uint status) => kind switch
    {
        StickerTransportKind.UnreadableReply => "The reader returned an unrecognized sticker response.",
        StickerTransportKind.NoSticker => "No NFC sticker was detected. Place one sticker flat on the reader.",
        StickerTransportKind.UnsupportedSticker => "Use an NTAG213, NTAG215 or NTAG216 NFC sticker.",
        StickerTransportKind.IncompleteRead => "Some sticker pages could not be read. Keep one sticker still and read it again.",
        StickerTransportKind.IncompleteWrite => "The reader could not confirm every page. Inspect the destination again.",
        StickerTransportKind.DestinationChanged => "The destination changed. Inspect the sticker on the reader again.",
        StickerTransportKind.ReaderStatus => $"The reader could not complete the sticker operation (status 0x{status:X}).",
        _ => "Sticker transport error.",
    };
}

public enum DoorFobKind { InvalidRecord, NoFob, SourceStillPresent }

public sealed class DoorFobException : CybException
{
    public DoorFobKind Kind { get; }
    public DoorFobException(DoorFobKind kind) : base(Describe(kind)) { Kind = kind; }

    private static string Describe(DoorFobKind kind) => kind switch
    {
        DoorFobKind.InvalidRecord => "The reader returned an unrecognized fob scan record. Keep one fob still and try again.",
        DoorFobKind.NoFob => "No 125 kHz door fob detected. Place one fob flat on the reader and try again.",
        DoorFobKind.SourceStillPresent => "The source fob is still on the reader. Swap it for the writable blank and check again.",
        _ => "Door fob error.",
    };
}

public enum PublicTagKind { NoTag, InvalidReply, NoSupportedTag }

public sealed class PublicTagException : CybException
{
    public PublicTagKind Kind { get; }
    public PublicTagException(PublicTagKind kind) : base(Describe(kind)) { Kind = kind; }

    private static string Describe(PublicTagKind kind) => kind switch
    {
        PublicTagKind.NoTag => "No ISO 14443-A tag found. Place one tag flat on the reader and try again.",
        PublicTagKind.NoSupportedTag => "No supported door tag detected. Place one tag flat on the reader and try again, or use the door system's enrollment reader.",
        PublicTagKind.InvalidReply => "The reader could not identify this tag. Try again or use your door system's enrollment reader.",
        _ => "Tag identification error.",
    };
}
