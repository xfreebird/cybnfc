using System.Text;

namespace CybNfc.Tests;

public class FrameTests
{
    // Frame round-trips against the live-captured GET_VER exchange.
    [Fact]
    public void EncodeGetVer() =>
        Assert.Equal("550054000100FF00", Hex.Of(CybFrame.Encode(0x0054, new byte[] { 0x00 })));

    [Fact]
    public void ParseLiveVersionReply()
    {
        // The H00S02 unit's reply payload: "H00S02" + zero padding + feature byte 0x01 (17 bytes).
        var payload = new byte[17];
        payload.Put(0, Encoding.ASCII.GetBytes("H00S02"));
        payload[16] = 0x01;
        var wire = CybFrame.Encode(0x0054, payload);
        // Device appended checksum E7 18 (= ~x, x with x = 0x18): match our encoder exactly.
        Assert.Equal("E718", Hex.Of(wire.AsSpan(wire.Length - 2)));

        var parsed = CybFrame.Parse(wire);
        Assert.NotNull(parsed);
        var frame = parsed.Value.Frame;
        Assert.Equal(0x0054, frame.Command);
        Assert.True(frame.ChecksumOK);
        Assert.Equal(wire.Length, parsed.Value.Consumed);
        Assert.Equal("H00S02", Encoding.UTF8.GetString(frame.Data.TakeWhile(b => b != 0).ToArray()));
    }

    [Fact]
    public void ChecksumSpanQuirk()
    {
        // > 255-byte payloads checksum only (len & 0xFF) bytes, matching the firmware.
        Assert.Equal(0x30, CybFrame.ChecksumSpan(0x530));
        Assert.Equal(17, CybFrame.ChecksumSpan(17));
    }

    [Fact]
    public void LongFrameChecksumCoversOnlyTheLowLengthByte()
    {
        var payload = new byte[0x530];
        payload[0] = 0x5A;                 // inside the checksummed span
        payload[0x30] = 0xFF;              // first byte outside it
        var wire = CybFrame.Encode(0x0082, payload);
        Assert.Equal(0x5A, wire[^1]);
        Assert.Equal(0xA5, wire[^2]);
        Assert.True(CybFrame.Parse(wire)!.Value.Frame.ChecksumOK);
    }

    [Fact]
    public void ParseResyncsPastJunk()
    {
        var wire = Bytes.Cat(new byte[] { 0xAA, 0xBB }, Bytes.FromHex("550054000100FF00"));
        var parsed = CybFrame.Parse(wire);
        Assert.NotNull(parsed);
        Assert.Equal(0x0054, parsed.Value.Frame.Command);
        Assert.Equal(wire.Length, parsed.Value.Consumed);   // the junk is consumed with the frame
    }

    [Fact]
    public void ParseWaitsForACompleteFrameAndFlagsCorruption()
    {
        var wire = Bytes.FromHex("550054000100FF00");
        Assert.Null(CybFrame.Parse(wire[..^1]));
        Assert.Null(CybFrame.Parse(Array.Empty<byte>()));
        wire[^1] ^= 1;
        Assert.False(CybFrame.Parse(wire)!.Value.Frame.ChecksumOK);
    }

    [Fact]
    public void NdefUriPrefix()
    {
        var record = Ndef.Uri("https://example.com");
        // type 'U', payload starts with prefix index 0x04 (https://) then "example.com"
        Assert.Equal(Bytes.Cat(new byte[] { 0xD1, 0x01, 0x0C, 0x55, 0x04 }, Bytes.Utf8("example.com")), record);
    }

    [Fact]
    public void NdefTlvWrap()
    {
        var message = new byte[] { 0xD1, 0x01, 0x01, 0x55, 0x00 };
        var tlv = Ndef.Tlv(message);
        Assert.Equal(0x03, tlv[0]);
        Assert.Equal(message.Length, tlv[1]);
        Assert.Equal(0xFE, tlv[^1]);

        var extended = Ndef.Tlv(new byte[300]);
        Assert.Equal(new byte[] { 0x03, 0xFF, 0x01, 0x2C }, extended[..4]);
        Assert.Equal(300 + 5, extended.Length);
    }

    [Fact]
    public void HexHelpersRoundTripAndIgnoreSeparators()
    {
        Assert.Equal(new byte[] { 0xDE, 0xAD, 0xBE, 0xEF }, Hex.FromString("de ad:BE-ef"));
        Assert.Equal("DEADBEEF", Hex.Of(new byte[] { 0xDE, 0xAD, 0xBE, 0xEF }));
        Assert.Empty(Hex.FromString(""));
    }
}
