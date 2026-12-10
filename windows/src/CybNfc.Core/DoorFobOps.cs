namespace CybNfc;

public enum TagBand { Detected, NotDetected, Inconclusive }

public readonly record struct TagBandResult(TagBand Band, string? Reason = null)
{
    public static readonly TagBandResult Detected = new(TagBand.Detected);
    public static readonly TagBandResult NotDetected = new(TagBand.NotDetected);
    public static TagBandResult Inconclusive(string reason) => new(TagBand.Inconclusive, reason);
}

/// <summary>Result of the read-only band scan. Either band can respond independently.</summary>
public sealed record TagFrequencyReport(TagBandResult NfcA, TagBandResult LowFrequency, string? NfcModel = null);

internal enum FobScanStatus { Scanning, Absent, Detected }

/// <summary>One reader exchange of the band scan: command, payload, timeout in seconds; returns the reply data.</summary>
internal delegate byte[] ReaderRead(Cmd command, byte[] payload, double timeoutSeconds);

public sealed partial class CybDevice
{
    // MARK: 125 kHz door fob (streaming scan: cmd 0x72, payload [mode, 1], 24-byte updates until run_done)

    /// <summary>
    /// Run the firmware's 125 kHz scan in <paramref name="mode"/> (0 = EM4100/ID, 1 = HID Prox) and collect
    /// every 24-byte scan update in arrival order, until the firmware marks the scan finished (run_done).
    /// Stopping earlier leaves the scan streaming late frames into the next request.
    /// </summary>
    public List<byte[]> LfScanUpdates(byte mode, double timeoutSeconds = 10)
    {
        var updates = new List<byte[]>();
        Request((ushort)Cmd.LfReadID, new byte[] { mode, 1 }, timeoutSeconds,
            acceptingReply: reply =>
            {
                _ = FobScanStatusOf(reply, mode);   // validates the record shape
                updates.Add(reply);
                return reply[20] == 1;              // run_done
            });
        return updates;
    }

    /// <summary>Scan both 125 kHz modes and return the detected fob, or null when neither finds one. Read-only.</summary>
    public DoorFob? ScanDoorFob()
    {
        foreach (byte mode in new byte[] { 0, 1 })
        {
            var updates = LfScanUpdates(mode);
            var fob = DoorFob.Parse(updates.Count > 0 ? updates[^1] : Array.Empty<byte>(), mode);
            if (fob is not null) return fob;
        }
        return null;
    }

    /// <summary>Capture the door fob on the reader; throws when none responds.</summary>
    public DoorFob ReadDoorFob() => ScanDoorFob() ?? throw new DoorFobException(DoorFobKind.NoFob);

    /// <summary>
    /// Program a captured fob onto a writable 125 kHz blank (T5577/EM4305). The write payload echoes the
    /// captured 24-byte scan record. <paramref name="validateDestination"/> sees the final scan before the
    /// write; throwing from it cancels the write.
    /// </summary>
    public void WriteDoorFob(DoorFob fob, Action<DoorFob?>? validateDestination = null)
    {
        var present = ScanDoorFob();
        if (present == fob) throw new DoorFobException(DoorFobKind.SourceStillPresent);
        validateDestination?.Invoke(present);
        var payload = new byte[24];
        Array.Copy(fob.Record, 0, payload, 0, Math.Min(24, fob.Record.Length));
        Request((ushort)Cmd.LfWriteID, payload, 20);
    }

    private bool ScanFob(byte mode)
    {
        bool detected = false;
        Request((ushort)Cmd.LfReadID, new byte[] { mode, 1 }, 5, traceResponses: false,
            acceptingReply: reply =>
            {
                var status = FobScanStatusOf(reply, mode);
                detected = status == FobScanStatus.Detected;
                return status != FobScanStatus.Scanning;
            });
        return detected;
    }

    /// <summary>
    /// LF_ID_RES_CB carries several scan updates. Only readType, freq_index, res and run_done are
    /// inspected; the identifier fields have no role in presence detection.
    /// </summary>
    internal static FobScanStatus FobScanStatusOf(byte[] reply, byte mode)
    {
        if (reply.Length != 24) throw new PublicTagException(PublicTagKind.InvalidReply);
        byte result = reply[2], finished = reply[20];
        if (result > 1 || finished > 1) throw new PublicTagException(PublicTagKind.InvalidReply);
        if (result == 1)
        {
            if (reply[0] != mode || reply[1] != 1) throw new PublicTagException(PublicTagKind.InvalidReply);
            return FobScanStatus.Detected;
        }
        return finished == 1 ? FobScanStatus.Absent : FobScanStatus.Scanning;
    }

    // MARK: ISO 14443-A public identifier

    /// <summary>Read the public identifier returned during ISO 14443-A selection.</summary>
    public byte[] ReadPublicTagID() => ParsePublicTagID(Request(Cmd.MifareInfo, Array.Empty<byte>(), 5));

    /// <summary>
    /// The identify command returns two status bytes followed by iso14a_card_select_t, whose first
    /// fields are uid[10] and uidlen.
    /// </summary>
    internal static byte[] ParsePublicTagID(byte[] reply)
    {
        if (reply.Length < 19) throw new PublicTagException(PublicTagKind.InvalidReply);
        if (reply[0] == 0) throw new PublicTagException(PublicTagKind.NoTag);
        int length = reply[12];
        if (length != 4 && length != 7 && length != 10) throw new PublicTagException(PublicTagKind.InvalidReply);
        var uid = reply[2..(2 + length)];
        if (uid.All(b => b == 0) || uid.All(b => b == 0xFF)) throw new PublicTagException(PublicTagKind.InvalidReply);
        return uid;
    }

    /// <summary>Probe both bands in sequence. A successful scan on one band does not rule out the other.</summary>
    public TagFrequencyReport DetectTagFrequencies() =>
        ScanFrequencies((command, payload, timeout) => Request((ushort)command, payload, timeout, traceResponses: false), ScanFob);

    internal static TagFrequencyReport ScanFrequencies(ReaderRead read, Func<byte, bool> scanFob)
    {
        TagBandResult nfcA;
        byte[]? selection = null;
        try
        {
            var reply = read(Cmd.MifareInfo, Array.Empty<byte>(), 5);
            ParsePublicTagID(reply);
            nfcA = TagBandResult.Detected;
            selection = reply;
        }
        catch (PublicTagException e) when (e.Kind == PublicTagKind.NoTag) { nfcA = TagBandResult.NotDetected; }
        catch (Exception e) { nfcA = TagBandResult.Inconclusive(e.Message); }

        var lowFrequency = TagBandResult.NotDetected;
        foreach (byte mode in new byte[] { 0, 1 })
        {
            try
            {
                if (scanFob(mode)) { lowFrequency = TagBandResult.Detected; break; }
            }
            catch (Exception e) { lowFrequency = TagBandResult.Inconclusive(e.Message); }
        }

        // The model is a best-effort label: any failure while identifying leaves it unknown.
        string? model = null;
        if (selection is not null)
        {
            try { model = PublicModel(selection, read); }
            catch (Exception) { model = null; }
        }
        return new TagFrequencyReport(nfcA, lowFrequency, model);
    }

    private static string? PublicModel(byte[] selection, ReaderRead read)
    {
        if (selection[12] == 4 && selection[15] == 0x08) return "MIFARE Classic-compatible";
        byte[] uid;
        try { uid = PublicNTAG215.SelectedUID(selection); }
        catch (CybException) { return null; }

        // An empty list requests public metadata. Some H00S02 units return an unknown profile.
        var identification = read(Cmd.NtagGetInfo, new byte[] { 0, 1 }, 5);
        if (PublicNTAG215.NeedsIdentification(identification))
        {
            if (!StickerTransport.Eq(PublicNTAG215.SelectedUID(read(Cmd.MifareInfo, Array.Empty<byte>(), 5)), uid)) return null;
            var reply = read(Cmd.NtagReadCard, StickerReaderInfo.RequestHeaderFor(5, 16), 20);
            PublicNTAG215.ValidatedPublicPages(reply, uid);
            if (!StickerTransport.Eq(PublicNTAG215.SelectedUID(read(Cmd.MifareInfo, Array.Empty<byte>(), 5)), uid)) return null;
            return "NTAG215";
        }
        var info = new StickerReaderInfo(identification);
        return StickerTransport.Eq(info.Uid, uid) ? info.Model : null;
    }
}
