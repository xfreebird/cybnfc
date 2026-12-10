namespace CybNfc.Tests;

public class NdefStickerRecordTests
{
    [Fact]
    public void TextAndURIInOneMessage()
    {
        var first = Ndef.Text("Visitor information");
        first[0] &= unchecked((byte)~0x40);
        var last = Ndef.Uri("https://www.example.org/visitors");
        last[0] &= unchecked((byte)~0x80);
        var content = Ndef.StickerContent(Bytes.Cat(first, last));
        Assert.Equal("Visitor information\nhttps://www.example.org/visitors", content.Preview);
        Assert.True(content.Copyable);
    }

    [Fact]
    public void LongRecordAndOptionalID()
    {
        var longText = new string('ñ', 150);
        Assert.Equal(longText, Ndef.StickerContent(Ndef.Text(longText)).Preview);
        var identified = new byte[] { 0xD9, 0x01, 0x04, 0x03, 0x54, 0x61, 0x62, 0x63, 0x02, 0x65, 0x6E, 0x78 };
        Assert.Equal("x", Ndef.StickerContent(identified).Preview);
    }

    [Fact]
    public void UTF16TextWithAndWithoutByteOrderMark()
    {
        var encodings = new[]
        {
            new byte[] { 0x03, 0xA9 }, new byte[] { 0xFE, 0xFF, 0x03, 0xA9 }, new byte[] { 0xFF, 0xFE, 0xA9, 0x03 },
        };
        foreach (var encoded in encodings)
        {
            var payload = new byte[] { 0x82, 0x65, 0x6E };
            var record = Bytes.Cat(new byte[] { 0xD1, 0x01, (byte)(payload.Length + encoded.Length), 0x54 }, payload, encoded);
            Assert.Equal("Ω", Ndef.StickerContent(record).Preview);
        }
    }

    [Fact]
    public void RejectsPartialAndUnsupportedMessages()
    {
        var text = Ndef.Text("Sample");
        var invalidMessages = new[]
        {
            Array.Empty<byte>(), text[..^1], Bytes.Cat(text, text), Bytes.Cat(new byte[] { 0x11 }, text[1..]),
            Bytes.Cat(new byte[] { 0xB1 }, text[1..]), Bytes.Cat(new byte[] { 0x91 }, text[1..]),
            new byte[] { 0xC1, 1, 0xFF, 0xFF, 0xFF, 0xFF, 0x54 },     // 4 GiB payload length
            new byte[] { 0xD1, 1, 2, 0x54, 0x03, 0x65 },
            new byte[] { 0xD1, 1, 4, 0x54, 0x82, 0x65, 0x6E, 0x01 },
            new byte[] { 0xD1, 1, 2, 0x55, 0x04, 0xFF },              // invalid UTF-8 in a link
            new byte[] { 0xD1, 1, 1, 0x55, 0xFF },
            Ndef.Vcard("Visitor"),
        };
        // Tag contents are untrusted: every rejection must be the typed error the UI reports,
        // never an index/overflow exception.
        foreach (var message in invalidMessages)
            Assert.Throws<NdefException>(() => Ndef.StickerContent(message));
    }

    [Fact]
    public void RejectsControlCharactersAndInvalidTextEncodings()
    {
        byte[] Uri(params byte[] tail) => Bytes.Cat(new byte[] { 0xD1, 1, (byte)(1 + tail.Length), 0x55, 0x04 }, tail);
        Assert.Throws<NdefException>(() => Ndef.StickerContent(Uri(0x61, 0x0A, 0x62)));          // newline (Cc)
        Assert.Throws<NdefException>(() => Ndef.StickerContent(Uri(0x61, 0xE2, 0x80, 0x8B)));    // zero-width space (Cf)
        Assert.Equal("https://a", Ndef.StickerContent(Uri(0x61)).Preview);

        byte[] Text(params byte[] tail) => Bytes.Cat(new byte[] { 0xD1, 1, (byte)(3 + tail.Length), 0x54, 0x02, 0x65, 0x6E }, tail);
        Assert.Throws<NdefException>(() => Ndef.StickerContent(Text(0xC3)));                      // truncated UTF-8
        Assert.Equal("(Empty text)", Ndef.StickerContent(Text()).Preview);
    }

    [Fact]
    public void OnlyTheEditorsSingleWiFiRecordIsRecognized()
    {
        var wifi = Ndef.Wifi("Example", "example-passphrase");
        var content = Ndef.StickerContent(wifi);
        Assert.False(content.Copyable);
        Assert.Equal("Wi-Fi network settings", content.Preview);
        Assert.Throws<NdefException>(() => Ndef.StickerContent(wifi[..^1]));
        Assert.Throws<NdefException>(() => Ndef.StickerContent(Bytes.Cat(wifi, Ndef.Text("extra"))));
        var malformed = (byte[])wifi.Clone();
        malformed[malformed.Length - "example-passphrase".Length - 1] -= 1;   // Bad WSC key length.
        Assert.Throws<NdefException>(() => Ndef.StickerContent(malformed));
        var open = Ndef.Wifi("Example", "example-passphrase", auth: "OPEN");
        Assert.Throws<NdefException>(() => Ndef.StickerContent(open));
        var tooLong = Ndef.Wifi("Example", new string('A', 256));
        Assert.Throws<NdefException>(() => Ndef.StickerContent(tooLong));
    }

    [Fact]
    public void WiFiCredentialRules()
    {
        Assert.True(Ndef.ValidWiFiCredentials("lab", "12345678"));
        Assert.False(Ndef.ValidWiFiCredentials("lab", "1234567"));
        Assert.False(Ndef.ValidWiFiCredentials("", "12345678"));
        Assert.False(Ndef.ValidWiFiCredentials(new string('s', 33), "12345678"));
        Assert.True(Ndef.ValidWiFiCredentials("lab", new string('a', 63)));
        Assert.True(Ndef.ValidWiFiCredentials("lab", new string('F', 64)));       // 64 hex digits = raw PSK
        Assert.False(Ndef.ValidWiFiCredentials("lab", new string('g', 64)));
        Assert.False(Ndef.ValidWiFiCredentials("lab", new string('a', 65)));
        Assert.False(Ndef.ValidWiFiCredentials(new string('ñ', 17), "12345678")); // 34 UTF-8 bytes
    }
}
