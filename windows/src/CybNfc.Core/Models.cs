namespace CybNfc;

public sealed class DeviceVersion(string model, byte featureByte, byte[] raw)
{
    public string Model { get; } = model;
    public byte FeatureByte { get; } = featureByte;
    public byte[] Raw { get; } = raw;

    /// The CPU-card / ISO-14443-4 APDU tunnel exists only on "NFC ultra" (H10) hardware.
    public bool SupportsCPUCard => !Model.StartsWith("H00");
    public string Family => Model.StartsWith("H00") ? "NFC-X (H00)" : Model.StartsWith("H10") ? "NFC ultra (H10)" : Model;
}

public sealed class MifareCardInfo(byte[] uid, ushort atqa, byte sak, byte[] raw)
{
    public byte[] Uid { get; } = uid;
    public ushort Atqa { get; } = atqa;
    public byte Sak { get; } = sak;
    public byte[] Raw { get; } = raw;

    public string Kind => Sak switch
    {
        0x08 or 0x88 => "MIFARE Classic 1K",
        0x18 => "MIFARE Classic 4K",
        0x09 => "MIFARE Mini",
        0x00 => "MIFARE Ultralight / NTAG",
        _ => $"SAK 0x{Sak:X2}",
    };
    public int SectorCount => Sak == 0x18 ? 40 : 16;
    public int BlockCount => Sak == 0x18 ? 256 : 64;
}

public sealed class MifareBlock(int index, byte[] data, byte[]? keyA = null, byte[]? keyB = null)
{
    public int Index { get; } = index;
    public byte[] Data { get; set; } = data;      // 16 bytes, or empty if unread
    public byte[]? KeyA { get; set; } = keyA;
    public byte[]? KeyB { get; set; } = keyB;

    public bool IsSectorTrailer => Index < 128 ? Index % 4 == 3 : (Index - 128) % 16 == 15;
}

public sealed class MifareDump
{
    public MifareCardInfo? Info { get; set; }
    public List<MifareBlock> Blocks { get; set; } = new();

    public byte[] Binary()
    {
        var o = new byte[Blocks.Count * 16];
        for (int i = 0; i < Blocks.Count; i++)
        {
            var d = Blocks[i].Data;
            if (d.Length == 16) Array.Copy(d, 0, o, i * 16, 16);
        }
        return o;
    }
}

public sealed class LFCard(string format, byte[] raw)
{
    public string Format { get; } = format;
    public byte[] Raw { get; } = raw;
    public string IdHex => Hex.Of(Raw);
}

public enum DoorFobType : byte { Em4100 = 0, HidProx = 1 }

public static class DoorFobTypeExtensions
{
    public static string Label(this DoorFobType t) => t == DoorFobType.Em4100 ? "EM4100" : "HID Prox";
}

/// A 125 kHz door fob captured from the firmware's streaming scan. The final 24-byte LF_ID_RES_CB
/// record carries the mode at [0], res at [2], two little-endian 32-bit ID fields at [8] and [12],
/// and run_done at [20]. Identity is the decoded ID (timing words differ between runs).
public sealed class DoorFob(DoorFobType kind, byte[] record, uint customer, uint number) : IEquatable<DoorFob>
{
    public DoorFobType Kind { get; } = kind;
    public byte[] Record { get; } = record;
    public uint Customer { get; } = customer;
    public uint Number { get; } = number;

    public string IdHex => $"{Customer:X2}{Number:X8}";

    public bool Equals(DoorFob? other) =>
        other is not null && Kind == other.Kind && Customer == other.Customer && Number == other.Number;
    public override bool Equals(object? obj) => Equals(obj as DoorFob);
    public override int GetHashCode() => HashCode.Combine(Kind, Customer, Number);
    public static bool operator ==(DoorFob? a, DoorFob? b) => a is null ? b is null : a.Equals(b);
    public static bool operator !=(DoorFob? a, DoorFob? b) => !(a == b);

    /// <summary>Parse the final record of a completed scan. Returns null when the scan found no fob.</summary>
    public static DoorFob? Parse(byte[] finalRecord, byte mode)
    {
        var b = finalRecord;
        if (!(b.Length == 24 && b[0] == mode && b[1] == 1 && b[2] <= 1 && b[20] == 1 && (mode == 0 || mode == 1)))
            throw new DoorFobException(DoorFobKind.InvalidRecord);
        if (b[2] != 1) return null;
        uint Word(int i) => (uint)(b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24));
        return new DoorFob((DoorFobType)mode, finalRecord, Word(8), Word(12));
    }
}

public sealed class NtagDump(int pageCount, byte[] data)
{
    public int PageCount { get; } = pageCount;
    public byte[] Data { get; } = data;    // 4 bytes per page
    public byte[] Page(int i) => Data.Length >= (i + 1) * 4 ? Data[(i * 4)..(i * 4 + 4)] : Array.Empty<byte>();
}
