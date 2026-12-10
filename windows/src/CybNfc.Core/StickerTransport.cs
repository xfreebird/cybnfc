namespace CybNfc;

/// Layouts from the vendor host's hf_ntag.h / hf_ntag_small.h. Port of Swift Device+Sticker.swift.
internal static class StickerTransport
{
    internal static bool Eq(byte[] a, byte[] b) => a.AsSpan().SequenceEqual(b);
}

/// <summary>A run of consecutive tag pages (the counterpart of Swift's <c>Range&lt;Int&gt;</c>).</summary>
internal readonly record struct PageSpan(int Start, int Count)
{
    public IEnumerable<int> Pages => Enumerable.Range(Start, Count);
}

internal sealed class StickerReaderInfo
{
    public bool Compact { get; }
    public byte CardType { get; }
    public byte[] Uid { get; }

    public StickerReaderInfo(byte[] reply)
    {
        var b = reply;
        if (!(b.Length == 64 || b.Length == 65)) throw new StickerTransportException(StickerTransportKind.UnreadableReply);
        uint status = Word(b, 0);
        if (status == 1) throw new StickerTransportException(StickerTransportKind.NoSticker);
        if (!(status == 0 || status == 4)) throw new StickerTransportException(StickerTransportKind.ReaderStatus, status);
        uint type = Word(b, 4);
        if (!(type >= 2 && type <= 4 && b[42] == 0x04)) throw new StickerTransportException(StickerTransportKind.UnsupportedSticker);
        Compact = b.Length == 65;
        CardType = (byte)type;
        Uid = b[42..49];
    }

    public string Model => new[] { "NTAG213", "NTAG215", "NTAG216" }[CardType - 2];
    public int DataEndPage => new[] { 40, 128, 222 }[CardType - 2];
    public int LastConfigPage => new[] { 42, 132, 228 }[CardType - 2];

    public static uint Word(byte[] b, int i) => (uint)(b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24));

    public byte[] RequestHeader(int length) => RequestHeaderFor(CardType, length);

    public static byte[] RequestHeaderFor(byte cardType, int length)
    {
        var d = new byte[length];
        for (int i = 0; i < 8; i++) d[i] = 0xFF;    // UINT64_MAX absent-password sentinel
        d[8] = cardType;
        return d;
    }

    public List<(PageSpan Range, byte[] Payload)> WritePackets(byte startPage, byte[] pages, int typeOffset)
    {
        int start = startPage;
        int count = pages.Length / 4;
        if (!(pages.Length != 0 && pages.Length % 4 == 0 && start >= 4 && start + count <= DataEndPage
              && typeOffset >= 0 && typeOffset < 4 && pages[typeOffset] == 0x03))
            throw new StickerTransportException(StickerTransportKind.IncompleteWrite);
        if (count <= 1) return new() { WritePacket(start, pages) };

        var header = pages[0..4];
        var empty = (byte[])header.Clone();
        if (typeOffset <= 1) { empty[typeOffset + 1] = 0; empty[typeOffset + 2] = 0xFE; }
        else { empty[typeOffset] = 0xFE; }

        var packets = new List<(PageSpan, byte[])> { WritePacket(start, empty) };
        int pagesPerPacket = Compact ? 12 : count - 1;
        for (int first = 1; first < count; first += pagesPerPacket)
        {
            int bodyStart = 4 * first;
            int bodyLen = Math.Min(pagesPerPacket * 4, pages.Length - bodyStart);
            var body = pages[bodyStart..(bodyStart + bodyLen)];
            packets.Add(WritePacket(start + first, body));
        }
        packets.Add(WritePacket(start, header));
        return packets;
    }

    private (PageSpan Range, byte[] Payload) WritePacket(int start, byte[] pages)
    {
        int count = pages.Length / 4;
        var packet = RequestHeader(Compact ? 0x50 : 0x530);
        packet[12] = 1; // NDEF write mode
        int dataOffset, stateOffset;
        if (Compact) { packet[16] = (byte)start; packet[17] = (byte)count; dataOffset = 0x12; stateOffset = 0x42; }
        else { dataOffset = 0x30 + 4 * start; stateOffset = 0x430 + start; }
        Array.Copy(pages, 0, packet, dataOffset, pages.Length);
        for (int i = 0; i < count; i++) packet[stateOffset + i] = 2;
        return (new PageSpan(start, count), packet);
    }
}

internal static class PublicNTAG215
{
    public static bool NeedsIdentification(byte[] reply)
    {
        if (reply.Length != 64) return false;
        return StickerReaderInfo.Word(reply, 0) == 4 && StickerReaderInfo.Word(reply, 4) == 5
            && reply[42..52].All(x => x == 0);
    }

    public static byte[] SelectedUID(byte[] reply)
    {
        var uid = CybDevice.ParsePublicTagID(reply);
        if (!(uid.Length == 7 && uid[0] == 0x04 && reply[13] == 0x44 && reply[14] == 0 && reply[15] == 0))
            throw new StickerTransportException(StickerTransportKind.UnsupportedSticker);
        return uid;
    }

    public static byte[] ValidatedPublicPages(byte[] reply, byte[] selectedUID)
    {
        var b = reply;
        if (!(b.Length == 0x504 && StickerReaderInfo.Word(b, 0) == 0
              && b[0x404..(0x404 + 135)].All(x => x == 1)
              && b[(0x404 + 135)..].All(x => x == 0 || x == 3)))
            throw new StickerTransportException(StickerTransportKind.IncompleteRead);
        var pages = b[4..(4 + 133 * 4)];
        bool ok = pages[0] == 0x04 && pages[3] == (0x88 ^ pages[0] ^ pages[1] ^ pages[2])
            && pages[8] == (pages[4] ^ pages[5] ^ pages[6] ^ pages[7])
            && pages[12] == 0xE1 && pages[13] == 0x10 && pages[14] == 0x3E && pages[15] == 0
            && (pages[10] & 0xF0) == 0 && pages[11] == 0
            && pages[130 * 4] == 0 && pages[130 * 4 + 1] == 0
            && (pages[131 * 4] & 0xC0) == 0 && pages[131 * 4 + 3] == 0xFF && pages[132 * 4] == 0;
        if (!ok) throw new StickerTransportException(StickerTransportKind.UnsupportedSticker);
        var pageUid = new byte[7];
        Array.Copy(pages, 0, pageUid, 0, 3);
        Array.Copy(pages, 4, pageUid, 3, 4);
        if (!StickerTransport.Eq(pageUid, selectedUID)) throw new StickerTransportException(StickerTransportKind.DestinationChanged);
        return pages;
    }

    public static Type2Sticker Sticker(byte[] reply, byte[] selectedUID)
    {
        var pages = ValidatedPublicPages(reply, selectedUID);
        var sticker = Type2Sticker.Parse(pages);
        if (sticker.Model != "NTAG215" || !sticker.CanWrite) throw new StickerTransportException(StickerTransportKind.UnsupportedSticker);
        return sticker;
    }

    public static StickerReaderInfo ConfirmedInfo(byte[] reply, byte[] uid)
    {
        var info = new StickerReaderInfo(reply);
        if (!(!info.Compact && info.CardType == 3 && StickerTransport.Eq(info.Uid, uid) && reply[0..4].All(x => x == 0)))
            throw new StickerTransportException(StickerTransportKind.DestinationChanged);
        return info;
    }
}

internal sealed class StickerPageResults
{
    private byte[] _pages = new byte[1024];
    private byte[] _states = new byte[256];

    public void Record(byte[] update, bool writing)
    {
        if (!(update.Length == 7 && (update[0] != 0) == writing)) throw new StickerTransportException(StickerTransportKind.UnreadableReply);
        int page = update[1];
        _states[page] = update[2];
        if (!writing) Array.Copy(update, 3, _pages, page * 4, 4);
    }

    public byte[] Image(byte[] reply, StickerReaderInfo info)
    {
        var b = reply;
        if (info.Compact)
        {
            if (b.Length != 16) throw new StickerTransportException(StickerTransportKind.UnreadableReply);
            uint status = (uint)(b[4] | (b[5] << 8));
            if (status != 0) throw new StickerTransportException(StickerTransportKind.ReaderStatus, status);
            if (b[0] != info.CardType) throw new StickerTransportException(StickerTransportKind.DestinationChanged);
        }
        else
        {
            if (b.Length != 0x504) throw new StickerTransportException(StickerTransportKind.UnreadableReply);
            uint status = StickerReaderInfo.Word(b, 0);
            if (status != 0) throw new StickerTransportException(StickerTransportKind.ReaderStatus, status);
            _pages = b[4..0x404];
            _states = b[0x404..0x504];
        }
        int limit = Math.Min(_states.Length, info.LastConfigPage + 1);
        int end = 0;
        while (end < limit && _states[end] == 1) end++;
        if (end < info.DataEndPage) throw new StickerTransportException(StickerTransportKind.IncompleteRead);
        return _pages[0..(4 * end)];
    }

    public void ConfirmWrite(byte[] reply, bool compact, PageSpan range)
    {
        var b = reply;
        if (b.Length != (compact ? 4 : 0x104)) throw new StickerTransportException(StickerTransportKind.UnreadableReply);
        uint status = StickerReaderInfo.Word(b, 0);
        if (status != 0) throw new StickerTransportException(StickerTransportKind.ReaderStatus, status);
        foreach (int page in range.Pages)
            if ((compact ? _states[page] : b[4 + page]) != 1) throw new StickerTransportException(StickerTransportKind.IncompleteWrite);
    }
}

public sealed partial class CybDevice
{
    private byte[] SelectedPublic215UID() => PublicNTAG215.SelectedUID(Request(Cmd.MifareInfo, Array.Empty<byte>(), 5));

    private (StickerReaderInfo Info, Type2Sticker Sticker, bool UsedPublic215) InspectSticker()
    {
        var identification = Request(Cmd.NtagGetInfo, new byte[] { 0, 1 }, 5);
        if (PublicNTAG215.NeedsIdentification(identification))
        {
            var uid = SelectedPublic215UID();
            var header = StickerReaderInfo.RequestHeaderFor(5, 16);
            var publicPages = Request(Cmd.NtagReadCard, header, 20);
            var pub = PublicNTAG215.Sticker(publicPages, uid);
            if (!StickerTransport.Eq(SelectedPublic215UID(), uid)) throw new StickerTransportException(StickerTransportKind.DestinationChanged);
            var confirmed = Request(Cmd.NtagGetInfo, new byte[] { 1, 1, 0xFF, 0xFF, 0xFF, 0xFF }, 5);
            return (PublicNTAG215.ConfirmedInfo(confirmed, uid), pub, true);
        }
        var info = new StickerReaderInfo(identification);
        var results = new StickerPageResults();
        var reply = Request((ushort)Cmd.NtagReadCard, info.RequestHeader(16), 20,
            updateCommand: info.Compact ? (ushort)Cmd.NtagUpdateTable : null,
            onUpdate: u => results.Record(u, false));
        var sticker = Type2Sticker.Parse(results.Image(reply, info));
        if (!StickerTransport.Eq(sticker.Uid, info.Uid) || sticker.Model != info.Model)
            throw new StickerTransportException(StickerTransportKind.DestinationChanged);
        return (info, sticker, false);
    }

    public Type2Sticker ReadType2Sticker() => InspectSticker().Sticker;

    public void WriteType2Sticker(byte[] message, Type2Sticker destination)
    {
        var (info, current, usedPublic215) = InspectSticker();
        if (current != destination) throw new StickerTransportException(StickerTransportKind.DestinationChanged);
        var (start, pages) = current.PagesForWriting(message);
        var packets = info.WritePackets(start, pages, current.NdefTypeOffsetInFirstPage);
        for (int index = 0; index < packets.Count; index++)
        {
            var packet = packets[index];
            if (index > 0)
            {
                if (usedPublic215)
                {
                    if (!StickerTransport.Eq(SelectedPublic215UID(), info.Uid)) throw new StickerTransportException(StickerTransportKind.DestinationChanged);
                }
                else
                {
                    var present = new StickerReaderInfo(Request(Cmd.NtagGetInfo, new byte[] { 0, 1 }, 5));
                    if (!StickerTransport.Eq(present.Uid, info.Uid) || present.CardType != info.CardType || present.Compact != info.Compact)
                        throw new StickerTransportException(StickerTransportKind.DestinationChanged);
                }
            }
            var results = new StickerPageResults();
            var reply = Request((ushort)Cmd.NtagWriteCard, packet.Payload, 20,
                updateCommand: info.Compact ? (ushort)Cmd.NtagUpdateTable : null,
                onUpdate: u => results.Record(u, true));
            results.ConfirmWrite(reply, info.Compact, packet.Range);
        }
    }
}
