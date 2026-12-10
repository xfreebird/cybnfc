namespace CybNfc.Tests;

public class TagFrequencyTests
{
    private static byte[] Selection(byte[] uid, byte sak = 0)
    {
        var reply = new byte[19];
        reply[0] = 1;
        reply.Put(2, uid);
        reply[12] = (byte)uid.Length;
        reply[13] = (byte)(uid.Length == 7 ? 0x44 : 0x04);
        reply[15] = sak;
        return reply;
    }

    [Fact]
    public void DetectsBothBandsAndLabelsClassicOnlyAsCompatible()
    {
        var modes = new List<byte>();
        var report = CybDevice.ScanFrequencies((command, payload, _) =>
        {
            Assert.Equal(Cmd.MifareInfo, command);
            Assert.Empty(payload);
            return Selection(new byte[] { 1, 2, 3, 4 }, sak: 0x08);
        }, mode =>
        {
            modes.Add(mode);
            return mode == 1;
        });
        Assert.Equal(new byte[] { 0, 1 }, modes);
        Assert.Equal(new TagFrequencyReport(TagBandResult.Detected, TagBandResult.Detected, "MIFARE Classic-compatible"), report);
    }

    [Fact]
    public void NeitherBandNeedsASelectionNegativeAndTwoNegativeFobProbes()
    {
        var modes = new List<byte>();
        var report = CybDevice.ScanFrequencies((command, _, _) =>
        {
            Assert.Equal(Cmd.MifareInfo, command);
            return new byte[19];
        }, mode => { modes.Add(mode); return false; });
        Assert.Equal(new byte[] { 0, 1 }, modes);
        Assert.Equal(new TagFrequencyReport(TagBandResult.NotDetected, TagBandResult.NotDetected), report);
    }

    [Fact]
    public void ASuccessfulSecondFobModeSurvivesOtherReaderFailures()
    {
        var timeout = new ReaderTimeoutException((ushort)Cmd.MifareInfo);
        var report = CybDevice.ScanFrequencies((_, _, _) => throw timeout, mode =>
        {
            if (mode == 0) throw new ReaderTimeoutException((ushort)Cmd.LfReadID);
            return true;
        });
        Assert.Equal(new TagFrequencyReport(TagBandResult.Inconclusive(timeout.Message), TagBandResult.Detected), report);
    }

    [Fact]
    public void OneNegativeAndOneFailedFobModeLeavesOnlyThatBandInconclusive()
    {
        var timeout = new ReaderTimeoutException((ushort)Cmd.LfReadID);
        foreach (byte failedMode in new byte[] { 0, 1 })
        {
            var report = CybDevice.ScanFrequencies((_, _, _) => Selection(new byte[] { 1, 2, 3, 4 }, sak: 0x20), mode =>
            {
                if (mode == failedMode) throw timeout;
                return false;
            });
            Assert.Equal(new TagFrequencyReport(TagBandResult.Detected, TagBandResult.Inconclusive(timeout.Message)), report);
        }
    }

    [Fact]
    public void OptionalStickerModelRunsAfterBothBandsAndMustIdentifySameTag()
    {
        var uid = new byte[] { 4, 1, 2, 3, 4, 5, 6 };
        foreach (bool matches in new[] { true, false })
        {
            var modes = new List<byte>();
            var report = CybDevice.ScanFrequencies((command, payload, _) =>
            {
                if (command == Cmd.MifareInfo) return Selection(uid);
                Assert.Equal(new byte[] { 0, 1 }, modes);
                Assert.Equal(Cmd.NtagGetInfo, command);
                Assert.Equal(new byte[] { 0, 1 }, payload);
                var info = new byte[64];
                info[4] = 3;
                info.Put(42, uid);
                if (!matches) info[48] ^= 1;
                return info;
            }, mode => { modes.Add(mode); return false; });
            Assert.Equal(new TagFrequencyReport(TagBandResult.Detected, TagBandResult.NotDetected, matches ? "NTAG215" : null), report);
        }
    }

    [Fact]
    public void UnknownH00ProfileRequiresMatchingPublicGeometryAndFinalSelection()
    {
        var uid = new byte[] { 4, 1, 2, 3, 4, 5, 6 };
        foreach (bool swapTag in new[] { true, false })
        {
            var commands = new List<Cmd>();
            var report = CybDevice.ScanFrequencies((command, payload, _) =>
            {
                commands.Add(command);
                switch (command)
                {
                    case Cmd.MifareInfo:
                        var selected = (byte[])uid.Clone();
                        if (swapTag && commands.Count == 5) selected[6] ^= 1;
                        return Selection(selected);
                    case Cmd.NtagGetInfo:
                        Assert.Equal(new byte[] { 0, 1 }, payload);
                        var unknown = new byte[64];
                        unknown[0] = 4;
                        unknown[4] = 5;
                        return unknown;
                    case Cmd.NtagReadCard:
                        Assert.Equal(StickerReaderInfo.RequestHeaderFor(5, 16), payload);
                        var reply = new byte[0x504];
                        reply.Put(4, 4, 1, 2, 0x8F, 3, 4, 5, 6, 4);
                        reply.Put(16, 0xE1, 0x10, 0x3E, 0);
                        reply[20] = 0x80;   // Unrecognized user TLV has no bearing on the chip model.
                        reply[4 + 131 * 4 + 3] = 0xFF;
                        reply.Put(0x404, Bytes.Repeat(1, 135));
                        return reply;
                    default:
                        Assert.Fail("Unexpected command during read-only scan");
                        throw new NotConnectedException();
                }
            }, _ => true);
            Assert.Equal(new[] { Cmd.MifareInfo, Cmd.NtagGetInfo, Cmd.MifareInfo, Cmd.NtagReadCard, Cmd.MifareInfo }, commands);
            Assert.Equal(new TagFrequencyReport(TagBandResult.Detected, TagBandResult.Detected, swapTag ? null : "NTAG215"), report);
        }
    }
}
