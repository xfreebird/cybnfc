namespace CybNfc;

/// <summary>Firmware command codes (READR_COM_CMD_E), from the vendor binary's debug info.</summary>
public enum Cmd : ushort
{
    // System / device
    FileEnter = 0x40,
    HostTakeoverEnable = 0x51,
    CallDevice = 0x52,          // "find device" — beep/LED
    DeviceLegalSet = 0x53,
    DeviceGetVersion = 0x54,
    DeviceBeepLedSet = 0x55,
    // HF MIFARE Classic
    MifareMFOC = 0x61,
    MifareReader = 0x62,        // identify + full read attempt
    MifareStaticEncNonce = 0x63,
    MifareNested = 0x64,
    MifareStaticNonce = 0x65,
    MifareStaticNested = 0x66,
    MifareAcqEncNonces = 0x67,
    MifareCheckKeys = 0x68,
    MifareInfo = 0x69,
    MifareWriteBlock = 0x6A,
    MifareCheckKeysFile = 0x6B,
    MifareReadBlock = 0x6C,
    MifareLockUPFUID = 0x6D,
    MifareUnlockFUID = 0x6E,
    // LF 125 kHz
    LfGetCapacity = 0x71,
    LfReadID = 0x72,
    LfWriteID = 0x73,
    // NTAG / MIFARE Ultralight
    NtagReadCard = 0x81,
    NtagWriteCard = 0x82,
    NtagGetInfo = 0x83,
    NtagFormat = 0x84,
    NtagUpdateTable = 0x85,
    // APDU / CPU card tunnel (H10 "NFC ultra" only)
    ApduMsgRun = 0xA6,
    // Device parameters
    DevParamSleep = 0xA9,
    DevParamKeyA = 0xAA,
    DevParamChkSelf = 0xAB,
}

public enum MifareKeyType : byte
{
    KeyA = 0x60,
    KeyB = 0x61,
}

public static class MifareKeyTypeExtensions
{
    public static string Label(this MifareKeyType t) => t == MifareKeyType.KeyA ? "A" : "B";
}

public static class Hex
{
    public static string Of(ReadOnlySpan<byte> d)
    {
        var sb = new System.Text.StringBuilder(d.Length * 2);
        foreach (var b in d) sb.Append(b.ToString("X2"));
        return sb.ToString();
    }

    public static byte[] FromString(string s)
    {
        var digits = new System.Text.StringBuilder();
        foreach (var c in s) if (Uri.IsHexDigit(c)) digits.Append(c);
        var list = new List<byte>();
        var str = digits.ToString();
        for (int i = 0; i + 1 < str.Length; i += 2)
            list.Add(Convert.ToByte(str.Substring(i, 2), 16));
        return list.ToArray();
    }
}

public static class MifareKeys
{
    public static readonly byte[][] Default =
    {
        new byte[] {0xFF,0xFF,0xFF,0xFF,0xFF,0xFF}, new byte[] {0xA0,0xA1,0xA2,0xA3,0xA4,0xA5},
        new byte[] {0xD3,0xF7,0xD3,0xF7,0xD3,0xF7}, new byte[] {0x00,0x00,0x00,0x00,0x00,0x00},
        new byte[] {0xB0,0xB1,0xB2,0xB3,0xB4,0xB5}, new byte[] {0x4D,0x3A,0x99,0xC3,0x51,0xDD},
        new byte[] {0x1A,0x98,0x2C,0x7E,0x45,0x9A}, new byte[] {0xAA,0xBB,0xCC,0xDD,0xEE,0xFF},
        new byte[] {0x71,0x4C,0x5C,0x88,0x6E,0x97}, new byte[] {0x58,0x7E,0xE5,0xF9,0x35,0x0F},
        new byte[] {0xA0,0x47,0x8C,0xC3,0x90,0x91}, new byte[] {0x53,0x3C,0xB6,0xC7,0x23,0xF6},
        new byte[] {0x8F,0xD0,0xA4,0xF2,0x56,0xE9},
    };
}
