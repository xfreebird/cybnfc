namespace CybNfc.Tests;

public class DoorFobTests
{
    // H00S02 final scan fixtures. The detected fob uses synthetic identifier fields.
    private static byte[] DetectedEM4100 => Bytes.FromHex("0001010000000000AB000000EFCDAB890000C84201000000");
    private static byte[] AbsentMode0 => Bytes.FromHex("000100000000000000000000000000000000C84201000000");
    private static byte[] AbsentMode1 => Bytes.FromHex("010100000000000000000000000000000000C84201000000");

    [Fact]
    public void ParsesEM4100Record()
    {
        var fob = DoorFob.Parse(DetectedEM4100, 0);
        Assert.NotNull(fob);
        Assert.Equal(DoorFobType.Em4100, fob.Kind);
        Assert.Equal(0xABu, fob.Customer);
        Assert.Equal(0x89ABCDEFu, fob.Number);
        Assert.Equal("AB89ABCDEF", fob.IdHex);
        Assert.Equal(DetectedEM4100, fob.Record);
    }

    [Fact]
    public void CompletedScanWithoutDetectionParsesToNull()
    {
        Assert.Null(DoorFob.Parse(AbsentMode0, 0));
        Assert.Null(DoorFob.Parse(AbsentMode1, 1));
    }

    [Fact]
    public void HIDModeUsesTheSameRecordShape()
    {
        var record = DetectedEM4100;
        record[0] = 1;
        var fob = DoorFob.Parse(record, 1);
        Assert.NotNull(fob);
        Assert.Equal(DoorFobType.HidProx, fob.Kind);
        Assert.Equal(0xABu, fob.Customer);
        Assert.Equal(0x89ABCDEFu, fob.Number);
    }

    [Fact]
    public void IdentityIgnoresScanMetadata()
    {
        var other = DetectedEM4100;
        other.Put(16, 0x55, 0x55, 0x85, 0x41);   // single-shot timing word
        var a = DoorFob.Parse(DetectedEM4100, 0);
        var b = DoorFob.Parse(other, 0);
        Assert.NotNull(a);
        Assert.NotNull(b);
        Assert.Equal(a, b);
        Assert.True(a == b);
        Assert.Equal(a.GetHashCode(), b.GetHashCode());
        Assert.NotEqual(a.Record, b.Record);
    }

    [Fact]
    public void DifferentIDIsADifferentFob()
    {
        var other = DetectedEM4100;
        other[12] ^= 1;
        var a = DoorFob.Parse(DetectedEM4100, 0);
        var b = DoorFob.Parse(other, 0);
        Assert.NotEqual(a, b);
        Assert.True(a != b);
    }

    [Fact]
    public void RejectsRecordsThatAreNotAFinishedScan()
    {
        var unfinished = DetectedEM4100;
        unfinished[20] = 0;
        var wrongMode = DetectedEM4100;
        wrongMode[0] = 1;
        var badStatus = DetectedEM4100;
        badStatus[2] = 2;
        foreach (var record in new[] { unfinished, wrongMode, badStatus, DetectedEM4100[..23], Array.Empty<byte>() })
        {
            var error = Assert.Throws<DoorFobException>(() => DoorFob.Parse(record, 0));
            Assert.Equal(DoorFobKind.InvalidRecord, error.Kind);
        }
    }

    [Fact]
    public void RejectsScanModesTheReaderDoesNotHave()
    {
        var record = DetectedEM4100;
        record[0] = 2;
        Assert.Throws<DoorFobException>(() => DoorFob.Parse(record, 2));
    }
}
