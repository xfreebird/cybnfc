namespace CybNfc.Tests;

public class Type2StickerTests
{
    // Synthetic page images with the documented NTAG factory layout.
    private static byte[] Sticker(byte size = 0x12, byte[]? message = null)
    {
        int lockPage = size switch { 0x12 => 0x28, 0x3E => 0x82, _ => 0xE2 };
        var bytes = new byte[(lockPage + 5) * 4];
        bytes.Put(0,
            0x04, 0x11, 0x22, 0xBF, 0x33, 0x44, 0x55, 0x66,
            0x44, 0x48, 0x00, 0x00, 0xE1, 0x10, size, 0x00);
        var contents = Bytes.Cat(
            size == 0x12 ? new byte[] { 0x01, 0x03, 0xA0, 0x0C, 0x34 } : Array.Empty<byte>(),
            Ndef.Tlv(message ?? Array.Empty<byte>()));
        bytes.Put(16, contents);
        bytes[(lockPage + 1) * 4 + 3] = 0xFF;   // AUTH0 disabled
        return bytes;
    }

    [Fact]
    public void FactoryDestinationKeepsLockControlTLV()
    {
        var bytes = Sticker();
        var destination = Type2Sticker.Parse(bytes);
        Assert.Null(destination.Message);
        Assert.Null(destination.Preview);
        Assert.False(destination.RequiresReplacement);
        Assert.False(destination.HasCopyableContent);
        Assert.True(destination.CanWrite);
        Assert.Equal("NTAG213", destination.Model);
        Assert.Equal(144, destination.Capacity);

        var message = Ndef.Uri("https://example.com");
        var write = destination.PagesForWriting(message);
        Assert.Equal(5, write.StartPage);
        Assert.Equal(0x34, write.Pages[0]);
        bytes.Put(write.StartPage * 4, write.Pages);
        var result = Type2Sticker.Parse(bytes);
        Assert.Equal(destination.Uid, result.Uid);
        Assert.Equal(message, result.Message);
        Assert.True(result.HasCopyableContent);
        Assert.Contains("https://example.com", result.Preview);
    }

    [Fact]
    public void WiFiEditorWriteAndVerify()
    {
        var bytes = Sticker();
        var destination = Type2Sticker.Parse(bytes);
        var message = Ndef.Wifi("Example", "example-passphrase");
        var write = destination.PagesForWriting(message);
        int offset = write.StartPage * 4;
        bytes.Put(offset, write.Pages);
        var result = Type2Sticker.Parse(bytes);
        Assert.Equal(message, result.Message);
        Assert.False(result.HasCopyableContent);
        Assert.Equal("Wi-Fi network settings", result.Preview);

        var replacement = result.PagesForWriting(Ndef.Text("Lobby"));
        bytes.Put(offset, replacement.Pages);
        Assert.Equal(-1, bytes.Find(Bytes.Utf8("example-passphrase")));
        Assert.True(Type2Sticker.Parse(bytes).HasCopyableContent);
    }

    [Fact]
    public void RetryClearsDataHiddenByAnInterruptedWiFiReplacement()
    {
        const string password = "test-passphrase";
        var image = Sticker(message: Ndef.Wifi("Example", password));
        var original = Type2Sticker.Parse(image);
        var newMessage = Ndef.Text("Lobby");
        var planned = original.PagesForWriting(newMessage);

        // Stop after the reader's first write packet, while the previous body is still present.
        var info = new byte[64];
        info[4] = 2;
        info[42] = 4;
        var packets = new StickerReaderInfo(info).WritePackets(planned.StartPage, planned.Pages, original.NdefTypeOffsetInFirstPage);
        var first = packets[0];
        int offset = planned.StartPage * 4;
        Assert.Equal(1, first.Range.Count);
        int headerOffset = 0x30 + offset;
        image.Put(offset, first.Payload[headerOffset..(headerOffset + 4)]);
        var interrupted = Type2Sticker.Parse(image);
        Assert.Null(interrupted.Message);
        Assert.True(interrupted.RequiresReplacement);
        Assert.DoesNotContain(password, interrupted.Preview ?? "");
        int keyIndex = image.Find(Bytes.Utf8(password));
        Assert.True(keyIndex >= 0);
        var changed = (byte[])image.Clone();
        changed[keyIndex] ^= 1;
        Assert.NotEqual(interrupted, Type2Sticker.Parse(changed));
        Assert.True(interrupted != Type2Sticker.Parse(changed));

        var retry = interrupted.PagesForWriting(newMessage);
        Assert.Equal(planned.StartPage, retry.StartPage);
        var shortWrite = Type2Sticker.Parse(Sticker()).PagesForWriting(newMessage);
        var missedTail = (byte[])image.Clone();
        missedTail.Put(offset, shortWrite.Pages);
        var partial = Type2Sticker.Parse(missedTail);
        Assert.Equal(newMessage, partial.Message);
        Assert.False(partial.VerifiesWrite(newMessage, interrupted));

        Assert.True(offset + retry.Pages.Length <= 16 + original.Capacity);
        image.Put(offset, retry.Pages);
        Assert.Equal(-1, image.Find(Bytes.Utf8(password)));
        Assert.True(Type2Sticker.Parse(image).VerifiesWrite(newMessage, interrupted));
    }

    [Fact]
    public void ReplacingAnActiveRecordPreservesUnrelatedDataAfterIt()
    {
        var image = Sticker(message: Ndef.Text("Original"));
        int lastUserByte = 16 + 144 - 1;
        image[lastUserByte] = 0x45;
        var destination = Type2Sticker.Parse(image);
        var write = destination.PagesForWriting(Ndef.Text("New"));
        Assert.True(write.StartPage * 4 + write.Pages.Length <= lastUserByte);
    }

    [Fact]
    public void PhysicalBoundsAndExtendedLength()
    {
        var message = Ndef.Text(new string('A', 300));
        var source = Type2Sticker.Parse(Sticker(size: 0x6D, message: message));
        Assert.Equal(message, source.Message);
        Assert.Equal(872, source.Capacity);
        var large = Type2Sticker.Parse(Sticker(size: 0x3E));
        Assert.Equal(496, large.Capacity);
        Assert.True(large.CanStore(message));
        var small = Type2Sticker.Parse(Sticker());
        Assert.False(small.CanStore(message));
        Assert.Throws<Type2StickerException>(() => small.PagesForWriting(message));
        Assert.False(large.CanStore(Ndef.Wifi("lab", "fixture")));
    }

    [Fact]
    public void TerminatorIsOmittedOnlyWhenTheMessageFillsTheDataArea()
    {
        // NTAG213 has a factory lock TLV and a short message length. NTAG215 uses an extended length.
        (byte Size, int TextLength)[] fixtures = { (0x12, 130), (0x3E, 482) };
        foreach (var (size, textLength) in fixtures)
        {
            var image = Sticker(size: size);
            var destination = Type2Sticker.Parse(image);
            var text = new string('A', textLength);
            var message = Ndef.Text(text);
            var exact = destination.PagesForWriting(message);
            int start = exact.StartPage * 4;
            Assert.Equal(16 + destination.Capacity, start + exact.Pages.Length);
            Assert.Equal(0x41, exact.Pages[^1]);
            image.Put(start, exact.Pages);
            Assert.Equal(message, Type2Sticker.Parse(image).Message);

            var shorter = destination.PagesForWriting(Ndef.Text(text[..^1]));
            Assert.Equal(0xFE, shorter.Pages[^1]);
            Assert.Throws<Type2StickerException>(() => destination.PagesForWriting(Ndef.Text(text + "A")));
        }
    }

    [Fact]
    public void PartialIdentityAndUnknownLayoutsAreRejected()
    {
        var allowed = Sticker();
        Assert.ThrowsAny<CybException>(() => Type2Sticker.Parse(new byte[] { 0 }));
        Assert.ThrowsAny<CybException>(() => Type2Sticker.Parse(Bytes.Cat(new byte[] { 0, 0, 0, 0 }, allowed)));
        Assert.ThrowsAny<CybException>(() => Type2Sticker.Parse(allowed[..48]));
        foreach (int index in new[] { 3, 8, 12, 13, 14, 15, 18 })
        {
            var invalid = (byte[])allowed.Clone();
            invalid[index] ^= 0x10;
            Assert.ThrowsAny<CybException>(() => Type2Sticker.Parse(invalid));
        }
        var badLength = (byte[])allowed.Clone();
        badLength[22] = 0xF0;
        Assert.ThrowsAny<CybException>(() => Type2Sticker.Parse(badLength));
        Assert.ThrowsAny<CybException>(() => Type2Sticker.Parse(Sticker(message: Ndef.Wifi("lab", "fixture"))));
    }

    [Fact]
    public void ReadOnlyAndUnconfirmedAccessCanBeReadButCannotBeWritten()
    {
        var message = Ndef.Text("Lobby");
        var original = Sticker(message: message);
        int lockByte = 0x28 * 4;
        int config = lockByte + 4;
        (int Offset, byte Value)[] protections = { (15, 0x0F), (10, 0x10), (lockByte, 1), (config + 3, 4), (config, 0xC0) };
        foreach (var (offset, value) in protections)
        {
            var locked = (byte[])original.Clone();
            locked[offset] = value;
            var snapshot = Type2Sticker.Parse(locked);
            Assert.Equal(message, snapshot.Message);
            Assert.NotNull(snapshot.WriteRestriction);
            Assert.False(snapshot.CanStore(message));
        }
        var partial = Type2Sticker.Parse(original[..160]);
        Assert.Equal(message, partial.Message);
        Assert.False(partial.CanWrite);
        var privateData = (byte[])original.Clone();
        privateData[config + 3] = 4;
        privateData[config + 4] = 0x80;
        Assert.ThrowsAny<CybException>(() => Type2Sticker.Parse(privateData));
    }

    [Fact]
    public void EqualStickersCompareAndHashAlike()
    {
        var a = Type2Sticker.Parse(Sticker(message: Ndef.Text("Lobby")));
        var b = Type2Sticker.Parse(Sticker(message: Ndef.Text("Lobby")));
        Assert.Equal(a, b);
        Assert.True(a == b);
        Assert.Equal(a.GetHashCode(), b.GetHashCode());
        Assert.NotEqual(a, Type2Sticker.Parse(Sticker(message: Ndef.Text("Lobbz"))));
    }
}
