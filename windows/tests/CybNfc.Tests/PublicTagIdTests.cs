namespace CybNfc.Tests;

public class PublicTagIdTests
{
    [Fact]
    public void ReturnsOnlyThePublicIdentifierForEachSupportedLength()
    {
        foreach (int length in new[] { 4, 7, 10 })
        {
            var uid = Enumerable.Range(1, length).Select(i => (byte)i).ToArray();
            var reply = new byte[21];
            reply[0] = 1;
            reply.Put(2, uid);
            reply[12] = (byte)length;
            reply[13] = 0x04;
            reply[15] = 0x08;
            Assert.Equal(uid, CybDevice.ParsePublicTagID(reply));
        }
    }

    [Fact]
    public void RejectsMissingTagAndMalformedIdentifiers()
    {
        var response = new byte[19];
        response[2] = 0x12;
        response[12] = 4;
        Assert.Equal(PublicTagKind.NoTag, Assert.Throws<PublicTagException>(() => CybDevice.ParsePublicTagID(response)).Kind);
        response[0] = 1;
        Assert.Throws<PublicTagException>(() => CybDevice.ParsePublicTagID(response[..18]));
        response[12] = 5;
        Assert.Throws<PublicTagException>(() => CybDevice.ParsePublicTagID(response));
        response[12] = 4;
        response[2] = 0;
        Assert.Equal(PublicTagKind.InvalidReply, Assert.Throws<PublicTagException>(() => CybDevice.ParsePublicTagID(response)).Kind);
    }

    [Fact]
    public void LowFrequencyPresenceRequiresMatchingModeFrequencyAndSuccess()
    {
        foreach (byte mode in new byte[] { 0, 1 })
        {
            var report = new byte[24];
            report[0] = mode;
            report[1] = 1;
            Assert.Equal(FobScanStatus.Scanning, CybDevice.FobScanStatusOf(report, mode));
            report[20] = 1;
            Assert.Equal(FobScanStatus.Absent, CybDevice.FobScanStatusOf(report, mode));
            report[2] = 1;
            Assert.Equal(FobScanStatus.Detected, CybDevice.FobScanStatusOf(report, mode));
            report[20] = 0;
            Assert.Equal(FobScanStatus.Detected, CybDevice.FobScanStatusOf(report, mode));
            Assert.Throws<PublicTagException>(() => CybDevice.FobScanStatusOf(report, (byte)(1 - mode)));
            report[1] = 2;
            Assert.Throws<PublicTagException>(() => CybDevice.FobScanStatusOf(report, mode));
        }
    }

    [Fact]
    public void MalformedLFReportsNeverCountAsPresence()
    {
        var report = new byte[24];
        Assert.Throws<PublicTagException>(() => CybDevice.FobScanStatusOf(report[..23], 0));
        report[2] = 0xFF;
        Assert.Throws<PublicTagException>(() => CybDevice.FobScanStatusOf(report, 0));
        report[2] = 0;
        report[20] = 0xFF;
        Assert.Throws<PublicTagException>(() => CybDevice.FobScanStatusOf(report, 0));
    }
}
