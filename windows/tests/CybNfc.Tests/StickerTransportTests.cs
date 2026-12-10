namespace CybNfc.Tests;

public class StickerTransportTests
{
    private static readonly byte[] SampleUID = { 4, 1, 2, 3, 4, 5, 6 };

    private static byte[] Public215Dump()
    {
        var reply = new byte[0x504];
        reply.Put(4, 4, 1, 2, 0x8F, 3, 4, 5, 6, 4);
        reply.Put(16, 0xE1, 0x10, 0x3E, 0);
        reply[4 + 131 * 4] = 0x04;
        reply[4 + 131 * 4 + 3] = 0xFF;
        reply.Put(0x404, Bytes.Repeat(1, 135));
        reply[0x404 + 135] = 3;
        return reply;
    }

    private static StickerReaderInfo Tag(bool compact)
    {
        var info = new byte[compact ? 65 : 64];
        info[4] = 2;         // NTAG213
        info[42] = 0x04;
        return new StickerReaderInfo(info);
    }

    private static PageSpan[] Ranges(List<(PageSpan Range, byte[] Payload)> packets) => packets.Select(p => p.Range).ToArray();

    /// <summary>Half-open page range, as Swift's <c>start..&lt;end</c>.</summary>
    private static PageSpan Span(int start, int end) => new(start, end - start);

    [Fact]
    public void UnknownMetadataFallbackRequiresExactProfileAndPublicSelection()
    {
        var info = new byte[64];
        info[0] = 4;
        info[4] = 5;
        Assert.True(PublicNTAG215.NeedsIdentification(info));
        Assert.False(PublicNTAG215.NeedsIdentification(Bytes.Cat(info, new byte[] { 0 })));
        info[42] = 4;
        Assert.False(PublicNTAG215.NeedsIdentification(info));
        info[42] = 0;
        info[0] = 0;
        Assert.False(PublicNTAG215.NeedsIdentification(info));

        var selection = new byte[19];
        selection[0] = 1;
        selection.Put(2, SampleUID);
        selection[12] = 7;
        selection[13] = 0x44;
        Assert.Equal(SampleUID, PublicNTAG215.SelectedUID(selection));
        selection[15] = 0x08;
        Assert.Throws<StickerTransportException>(() => PublicNTAG215.SelectedUID(selection));
    }

    [Fact]
    public void Public215MatchesPopulatedStickerAndConfirmedMetadata()
    {
        var reply = Public215Dump();
        Assert.Null(PublicNTAG215.Sticker(reply, SampleUID).Message);
        var message = Ndef.Text("Front desk");
        reply.Put(20, Ndef.Tlv(message));
        Assert.Equal(message, PublicNTAG215.Sticker(reply, SampleUID).Message);
        Assert.Throws<StickerTransportException>(() => PublicNTAG215.Sticker(reply, Bytes.Repeat(1, 7)));

        var info = new byte[64];
        info[4] = 3;
        info.Put(42, SampleUID);
        Assert.Equal("NTAG215", PublicNTAG215.ConfirmedInfo(info, SampleUID).Model);
        info[0] = 4;
        Assert.Throws<StickerTransportException>(() => PublicNTAG215.ConfirmedInfo(info, SampleUID));
        info[0] = 0;
        info[4] = 4;
        Assert.Throws<StickerTransportException>(() => PublicNTAG215.ConfirmedInfo(info, SampleUID));
    }

    [Fact]
    public void Public215RejectsMissingOrExtraPagesAndModifiedConfiguration()
    {
        (int Index, byte Value)[] changes =
        {
            (0x404 + 134, 3), (0x404 + 135, 1), (4 + 3, 0),
            (4 + 14, 0x12), (4 + 15, 0x0F), (4 + 11, 1), (4 + 130 * 4, 1),
            (4 + 131 * 4, 0x40), (4 + 131 * 4 + 3, 0x82),
            (4 + 132 * 4, 0x10), (4 + 132 * 4, 1),
        };
        foreach (var (index, value) in changes)
        {
            var reply = Public215Dump();
            reply[index] = value;
            Assert.ThrowsAny<CybException>(() => PublicNTAG215.Sticker(reply, SampleUID));
        }
    }

    [Fact]
    public void ReaderInfoReportsStatusAndUnsupportedChips()
    {
        var info = new byte[64];
        info[4] = 2;
        info[42] = 0x04;
        info[0] = 1;
        Assert.Equal(StickerTransportKind.NoSticker, Assert.Throws<StickerTransportException>(() => new StickerReaderInfo(info)).Kind);
        info[0] = 7;
        Assert.Equal(StickerTransportKind.ReaderStatus, Assert.Throws<StickerTransportException>(() => new StickerReaderInfo(info)).Kind);
        info[0] = 4;     // password check failure is tolerated for public reads
        Assert.Equal("NTAG213", new StickerReaderInfo(info).Model);
        info[4] = 5;
        Assert.Equal(StickerTransportKind.UnsupportedSticker, Assert.Throws<StickerTransportException>(() => new StickerReaderInfo(info)).Kind);
        Assert.Equal(StickerTransportKind.UnreadableReply, Assert.Throws<StickerTransportException>(() => new StickerReaderInfo(new byte[63])).Kind);
    }

    [Fact]
    public void StandardReplySeparatesPagesStatusAndConfig()
    {
        var info = Tag(compact: false);
        var reply = Bytes.Repeat(0xCC, 0x504);
        reply.Put(0, 0, 0, 0, 0);
        reply.Put(0x404, Bytes.Repeat(1, 256));
        var read = new StickerPageResults();
        Assert.Equal(Bytes.Repeat(0xCC, 43 * 4), read.Image(reply, info));
        reply[0x404 + 42] = 3;
        Assert.Equal(42 * 4, read.Image(reply, info).Length);
        reply[0x404 + 9] = 3;
        Assert.Throws<StickerTransportException>(() => read.Image(reply, info));
    }

    [Fact]
    public void StandardWriteSelectsOnlyNDEFUserPages()
    {
        var info = Tag(compact: false);
        var pages = new byte[] { 0x34, 0x03, 0x06, 0xD1, 1, 2, 0x54, 0, 0x41, 0xFE, 0, 0 };
        var packets = info.WritePackets(5, pages, typeOffset: 1);
        Assert.Equal(new[] { Span(5, 6), Span(6, 8), Span(5, 6) }, Ranges(packets));
        foreach (var packet in packets)
        {
            Assert.Equal(0x530, packet.Payload.Length);
            Assert.Equal(1, packet.Payload[12]);
            var expected = new byte[256];
            foreach (int page in packet.Range.Pages) expected[page] = 2;
            Assert.Equal(expected, packet.Payload[^256..]);
        }
        Assert.Equal(new byte[] { 0x34, 0x03, 0, 0xFE }, packets[0].Payload[0x44..0x48]);
        Assert.Equal(pages[^8..], packets[1].Payload[0x48..0x50]);
        Assert.Equal(pages[..4], packets[2].Payload[0x44..0x48]);
        Assert.Throws<StickerTransportException>(() => info.WritePackets(3, pages, typeOffset: 1));
        Assert.Throws<StickerTransportException>(() => info.WritePackets(39, pages, typeOffset: 1));

        var reply = new byte[0x104];
        reply[4 + 6] = 1;
        var result = new StickerPageResults();
        Assert.Throws<StickerTransportException>(() => result.ConfirmWrite(reply, compact: false, packets[1].Range));
        reply[4 + 7] = 1;
        result.ConfirmWrite(reply, compact: false, packets[1].Range);
    }

    [Fact]
    public void SinglePageUsesOnePacketAndTwoPagesPublishHeaderLast()
    {
        foreach (bool compact in new[] { false, true })
        {
            var info = Tag(compact);
            var one = info.WritePackets(4, new byte[] { 3, 0, 0xFE, 0 }, typeOffset: 0);
            Assert.Equal(new[] { Span(4, 5) }, Ranges(one));
            var two = info.WritePackets(4, new byte[] { 3, 4, 0xD1, 0, 1, 65, 0xFE, 0 }, typeOffset: 0);
            Assert.Equal(new[] { Span(4, 5), Span(5, 6), Span(4, 5) }, Ranges(two));
            int offset = compact ? 0x12 : 0x40;
            Assert.Equal(new byte[] { 3, 0, 0xFE }, two[0].Payload[offset..(offset + 3)]);
            Assert.Equal(new byte[] { 3, 4, 0xD1 }, two[2].Payload[offset..(offset + 3)]);
        }
    }

    [Fact]
    public void CompactReadRequiresAllPublicPages()
    {
        var info = Tag(compact: true);
        var results = new StickerPageResults();
        var reply = new byte[16];
        reply[0] = info.CardType;
        for (int page = 0; page < 39; page++)
            results.Record(new byte[] { 0, (byte)page, 1, 1, 2, 3, 4 }, writing: false);
        Assert.Throws<StickerTransportException>(() => results.Image(reply, info));
        results.Record(new byte[] { 0, 39, 1, 1, 2, 3, 4 }, writing: false);
        var image = results.Image(reply, info);
        Assert.Equal(160, image.Length);
        Assert.Equal(new byte[] { 1, 2, 3, 4 }, image[..4]);
    }

    [Fact]
    public void CompactWriteBatchesAndChecksPageAcknowledgements()
    {
        var info = Tag(compact: true);
        var data = Enumerable.Range(0, 52).Select(i => (byte)i).ToArray();
        data.Put(0, 0x34, 0x03, 48, 0xD1);
        var packets = info.WritePackets(5, data, typeOffset: 1);
        Assert.Equal(new[] { Span(5, 6), Span(6, 18), Span(5, 6) }, Ranges(packets));
        Assert.All(packets, packet => Assert.Equal(80, packet.Payload.Length));
        Assert.Equal(new byte[] { 0x34, 0x03, 0, 0xFE }, packets[0].Payload[0x12..0x16]);
        Assert.Equal(6, packets[1].Payload[16]);
        Assert.Equal(12, packets[1].Payload[17]);
        Assert.Equal(data[^48..], packets[1].Payload[0x12..0x42]);
        Assert.Equal(data[..4], packets[2].Payload[0x12..0x16]);
        Assert.Equal(2, packets[2].Payload[0x42]);
        Assert.Equal(0, packets[2].Payload[0x43]);

        var results = new StickerPageResults();
        var reply = new byte[4];
        Assert.Throws<StickerTransportException>(() => results.ConfirmWrite(reply, compact: true, Span(16, 17)));
        results.Record(new byte[] { 1, 16, 1, 0, 0, 0, 0 }, writing: true);
        results.ConfirmWrite(reply, compact: true, Span(16, 17));
    }

    [Fact]
    public void CompactStagingPreservesPrefixWhenLengthIsOnAnotherPage()
    {
        var info = Tag(compact: true);
        var data = new byte[56];
        data[3] = 0x03;
        data[4] = 49;
        var packets = info.WritePackets(4, data, typeOffset: 3);
        Assert.Equal(new[] { Span(4, 5), Span(5, 17), Span(17, 18), Span(4, 5) }, Ranges(packets));
        Assert.Equal(new byte[] { 0, 0, 0, 0xFE }, packets[0].Payload[0x12..0x16]);
        Assert.Equal(new byte[] { 0, 0, 0, 0x03 }, packets[3].Payload[0x12..0x16]);
    }

    [Fact]
    public void PageUpdatesMustMatchTheDirectionOfTheOperation()
    {
        var results = new StickerPageResults();
        Assert.Throws<StickerTransportException>(() => results.Record(new byte[] { 1, 4, 1, 0, 0, 0, 0 }, writing: false));
        Assert.Throws<StickerTransportException>(() => results.Record(new byte[] { 0, 4, 1, 0, 0, 0, 0 }, writing: true));
        Assert.Throws<StickerTransportException>(() => results.Record(new byte[6], writing: false));
    }
}
