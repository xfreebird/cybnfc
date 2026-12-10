using HidSharp;

namespace CybNfc;

/// <summary>
/// HID transport over HidSharp. A dedicated reader thread pumps the HID input reports and forwards
/// each 64-byte report (report-ID byte stripped) through <see cref="OnReport"/>.
/// The counterpart of the Swift IOKit/hidapi backends.
/// </summary>
internal sealed class HidTransport
{
    /// <summary>The reader's reports are 64 bytes and unnumbered.</summary>
    public const int ReportSize = 64;

    public Action<byte[]>? OnReport;

    private readonly object _lock = new();
    private HidStream? _stream;
    private Thread? _reader;
    private volatile bool _running;

    public static bool IsPresent(int vendorId, int productId) =>
        DeviceList.Local.GetHidDevices(vendorId, productId).Any();

    public void Open(int vendorId, int productId)
    {
        var devices = DeviceList.Local.GetHidDevices(vendorId, productId).ToList();
        if (devices.Count == 0) throw new DeviceNotFoundException();
        // If the device exposes more than one HID interface, prefer the one with 64-byte reports.
        var chosen = devices.FirstOrDefault(d => SafeMaxInput(d) >= ReportSize) ?? devices[0];

        HidStream stream;
        try { stream = chosen.Open(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            // Present but not openable: held exclusively by another program, or (Linux) no hidraw access.
            throw new OpenFailedException(e.Message);
        }

        stream.ReadTimeout = 250;       // lets the read loop notice Close()
        stream.WriteTimeout = 2000;
        lock (_lock) { _stream = stream; _running = true; }

        _reader = new Thread(() => ReadLoop(stream)) { IsBackground = true, Name = "cybnfc.hid" };
        _reader.Start();
    }

    private void ReadLoop(HidStream stream)
    {
        // HidSharp reads whole reports and always puts the report ID first (0 for unnumbered reports).
        var buffer = new byte[Math.Max(ReportSize + 1, SafeMaxInput(stream.Device))];
        while (_running)
        {
            try
            {
                int n = stream.Read(buffer, 0, buffer.Length);
                if (n > 1) OnReport?.Invoke(buffer[1..n]);
            }
            catch (TimeoutException) { /* poll _running again */ }
            catch (Exception e) when (e is IOException or ObjectDisposedException) { break; } // closed or unplugged
        }
    }

    /// <summary>Send one output report (at most <see cref="ReportSize"/> payload bytes).</summary>
    public void Write(byte[] report)
    {
        HidStream stream;
        lock (_lock) { stream = _stream ?? throw new NotConnectedException(); }
        var framed = new byte[Math.Max(ReportSize + 1, SafeMaxOutput(stream.Device))];
        Array.Copy(report, 0, framed, 1, Math.Min(report.Length, framed.Length - 1)); // [0] = report ID 0
        try { stream.Write(framed); }
        catch (Exception e) when (e is IOException or TimeoutException or ObjectDisposedException)
        {
            throw new WriteFailedException(e.Message);
        }
    }

    /// <summary>Close the reader and stop the inbound stream. Safe to call when already closed.</summary>
    public void Close()
    {
        HidStream? stream;
        Thread? reader;
        lock (_lock)
        {
            _running = false;
            stream = _stream; _stream = null;
            reader = _reader; _reader = null;
        }
        // Let the read loop leave Read() (it polls every 250 ms) before the handle goes away.
        if (reader is not null && reader != Thread.CurrentThread) reader.Join(1000);
        try { stream?.Dispose(); } catch (IOException) { /* already gone */ }
    }

    private static int SafeMaxInput(HidDevice device)
    {
        try { return device.GetMaxInputReportLength(); }
        catch (Exception e) when (e is IOException or NotSupportedException) { return 0; }
    }

    private static int SafeMaxOutput(HidDevice device)
    {
        try { return device.GetMaxOutputReportLength(); }
        catch (Exception e) when (e is IOException or NotSupportedException) { return 0; }
    }
}
