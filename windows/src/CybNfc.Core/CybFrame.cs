namespace CybNfc;

/// <summary>
/// Wire framing for the Camelote / CYB "NFC-X / NFC ultra" reader (USB 0483:4343, CH58x firmware).
///
///     55 | cmd(BE16) | len(BE16) | data[len] | ~x | x
///
/// where x = XOR of the first (len &amp; 0xFF) data bytes. The firmware deliberately checksums only the
/// low byte of the length; that quirk is reproduced on purpose so our frames match the device's.
/// A faithful port of the Swift <c>CybFrame</c>.
/// </summary>
public static class CybFrame
{
    public const byte Start = 0x55;

    public static int ChecksumSpan(int len) => len & 0xFF;

    private static byte Xor(ReadOnlySpan<byte> data)
    {
        byte x = 0;
        int span = ChecksumSpan(data.Length);
        for (int i = 0; i < span; i++) x ^= data[i];
        return x;
    }

    /// <summary>Encode a command + payload into one wire frame.</summary>
    public static byte[] Encode(ushort command, ReadOnlySpan<byte> data)
    {
        int n = data.Length;
        if (n > 0xFFFF) throw new ArgumentException("payload too large for a single frame");
        byte x = Xor(data);
        var frame = new byte[5 + n + 2];
        frame[0] = Start;
        frame[1] = (byte)(command >> 8);
        frame[2] = (byte)(command & 0xFF);
        frame[3] = (byte)(n >> 8);
        frame[4] = (byte)(n & 0xFF);
        data.CopyTo(frame.AsSpan(5));
        frame[5 + n] = (byte)~x;
        frame[6 + n] = x;
        return frame;
    }

    public readonly record struct Frame(ushort Command, byte[] Data, bool ChecksumOK);

    /// <summary>
    /// Parse the first complete frame out of a rolling byte buffer. Returns the frame and the number
    /// of bytes consumed, or null when more bytes are needed / junk should be resynced past.
    /// </summary>
    public static (Frame Frame, int Consumed)? Parse(IReadOnlyList<byte> buffer)
    {
        int start = -1;
        for (int i = 0; i < buffer.Count; i++)
        {
            if (buffer[i] == Start) { start = i; break; }
        }
        if (start < 0) return null;
        int available = buffer.Count - start;
        if (available < 7) return null;

        byte At(int offset) => buffer[start + offset];
        ushort command = (ushort)((At(1) << 8) | At(2));
        int len = (At(3) << 8) | At(4);
        if (available < len + 7) return null;

        var data = new byte[len];
        for (int i = 0; i < len; i++) data[i] = At(5 + i);
        byte x = Xor(data);
        bool ok = At(5 + len) == (byte)~x && At(6 + len) == x;
        return (new Frame(command, data, ok), start + len + 7);
    }
}
