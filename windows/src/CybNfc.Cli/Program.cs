using CybNfc;

// Headless validator for the Windows port. Exercises the reader protocol end-to-end against real
// hardware in the Windows VM. Mirrors the macOS `cybnfc` CLI subcommands.

var argv = args;
string command = argv.Length > 0 ? argv[0] : "ver";

var device = new CybDevice();
if (Environment.GetEnvironmentVariable("CYB_TRACE") == "1")
    device.OnTrace = (outbound, bytes) => Console.Error.WriteLine($"{(outbound ? "tx" : "rx")} {Hex.Of(bytes)}");

if (command is "-h" or "--help" or "help")
{
    PrintUsage();
    return 0;
}

try
{
    if (!CybDevice.IsPresent())
    {
        Console.Error.WriteLine($"No reader found (USB {CybDevice.VendorId:X4}:{CybDevice.ProductId:X4}). Plug in the NFC-X device.");
        return 2;
    }

    device.Connect();
    try
    {
        switch (command)
        {
            case "ver":
            {
                var v = device.Version();
                Console.WriteLine($"model={v.Model} family={v.Family} cpuCard={v.SupportsCPUCard} raw={Hex.Of(v.Raw)}");
                break;
            }
            case "beep":
                device.Beep();
                Console.WriteLine("beep sent");
                break;
            case "find":
                device.FindDevice();
                Console.WriteLine("find sent");
                break;
            case "selfcheck":
                Console.WriteLine("selfcheck: " + Hex.Of(device.SelfCheck()));
                break;
            case "mifare-id":
            {
                var c = device.MifareIdentify();
                Console.WriteLine($"uid={Hex.Of(c.Uid)} atqa={c.Atqa:X4} sak={c.Sak:X2} kind={c.Kind}");
                break;
            }
            case "mifare-read":
            {
                var info = device.MifareIdentify();
                if (info.Uid.Length == 0) { Console.Error.WriteLine("no card"); return 1; }
                var dump = device.MifareReadCard(info, progress: (done, total) => Console.Error.Write($"\rreading {done}/{total}"));
                Console.Error.WriteLine();
                string? path = argv.Length > 1 ? argv[1] : null;
                if (path is not null) { File.WriteAllBytes(path, dump.Binary()); Console.WriteLine($"wrote {dump.Binary().Length} bytes to {path}"); }
                else foreach (var b in dump.Blocks) Console.WriteLine($"{b.Index:D3}{(b.IsSectorTrailer ? "*" : " ")} {Hex.Of(b.Data)}");
                break;
            }
            case "scan":
                Console.WriteLine("reader scan: " + Hex.Of(device.MifareReaderScan().Raw));
                break;
            case "lf":
                Console.WriteLine("lf id: " + device.LfRead().IdHex);
                break;
            case "fob":
            {
                var f = device.ReadDoorFob();
                Console.WriteLine($"kind={f.Kind.Label()} id={f.IdHex} customer={f.Customer} number={f.Number}");
                Console.WriteLine("record=" + Hex.Of(f.Record));
                break;
            }
            case "frequencies":
            {
                var r = device.DetectTagFrequencies();
                Console.WriteLine($"NFC-A: {Describe(r.NfcA)}{(r.NfcModel is { } m ? $" ({m})" : "")}");
                Console.WriteLine($"125 kHz: {Describe(r.LowFrequency)}");
                break;
            }
            case "public-id":
                Console.WriteLine("public tag id: " + Hex.Of(device.ReadPublicTagID()));
                break;
            case "sticker":
            {
                var s = device.ReadType2Sticker();
                Console.WriteLine($"{s.Model} uid={Hex.Of(s.Uid)} capacity={s.Capacity}B writable={s.CanWrite}");
                if (s.WriteRestriction is { } wr) Console.WriteLine("restriction: " + wr);
                Console.WriteLine("content:");
                Console.WriteLine(s.Preview ?? "(empty)");
                break;
            }
            case "sticker-url":
            {
                if (argv.Length < 2) { Console.Error.WriteLine("usage: sticker-url <https://...>"); return 1; }
                var dest = device.ReadType2Sticker();
                device.WriteType2Sticker(Ndef.Uri(argv[1]), dest); // PagesForWriting wraps the message in the TLV
                Console.WriteLine("wrote URL; re-reading to verify...");
                var after = device.ReadType2Sticker();
                Console.WriteLine(after.Preview ?? "(empty)");
                break;
            }
            case "raw":
            {
                if (argv.Length < 2) { Console.Error.WriteLine("usage: raw <cmdHex> [dataHex]"); return 1; }
                ushort cmd = Convert.ToUInt16(argv[1], 16);
                byte[] data = argv.Length > 2 ? Hex.FromString(argv[2]) : Array.Empty<byte>();
                Console.WriteLine("response: " + Hex.Of(device.Request(cmd, data, 5)));
                break;
            }
            default:
                Console.Error.WriteLine($"unknown command: {command}");
                PrintUsage();
                return 1;
        }
    }
    finally
    {
        device.Disconnect();
    }
}
catch (Exception e)
{
    Console.Error.WriteLine("error: " + e.Message);
    return 1;
}
return 0;

static string Describe(TagBandResult r) => r.Band switch
{
    TagBand.Detected => "detected",
    TagBand.NotDetected => "not detected",
    _ => $"inconclusive ({r.Reason})",
};

static void PrintUsage()
{
    Console.WriteLine("""
        cybnfc <command> [args]

          ver                     print firmware model / family
          beep                    sound the buzzer
          find                    flash + beep to locate the reader
          selfcheck               run the device self-test
          mifare-id               identify the MIFARE card on the reader
          mifare-read [out.mfd]    dump all blocks (optionally to a file)
          scan                    raw reader field scan
          lf                      read a 125 kHz tag id
          fob                     read a 125 kHz door fob (decoded)
          frequencies             probe both NFC-A and 125 kHz bands
          public-id               read the ISO 14443-A public UID
          sticker                 read an NTAG21x sticker's NDEF content
          sticker-url <url>       write a URL to the sticker and verify
          raw <cmdHex> [dataHex]  send a raw framed command

        Set CYB_TRACE=1 to log every HID frame to stderr.
        """);
}
