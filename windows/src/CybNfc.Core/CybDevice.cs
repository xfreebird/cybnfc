namespace CybNfc;

/// <summary>
/// Live connection to the reader. The raw USB I/O runs on a HidSharp reader thread; <see cref="Request"/>
/// is a blocking request/response callable from any background thread. A faithful port of the Swift
/// <c>CybDevice</c>: the framing state machine is identical; only the HID backend differs per platform.
/// </summary>
public sealed partial class CybDevice
{
    public const int VendorId = 0x0483;
    public const int ProductId = 0x4343;

    private readonly object _lock = new();
    private readonly List<byte> _rx = new();
    private bool _traceIncoming = true;      // protected by _lock
    private readonly HidTransport _transport = new();

    public bool IsOpen { get; private set; }

    /// <summary>Wire trace: (outbound, bytes). Called from the reader thread for inbound reports.</summary>
    public Action<bool, byte[]>? OnTrace;

    public CybDevice()
    {
        _transport.OnReport = Receive;
    }

    private void Receive(byte[] bytes)
    {
        Action<bool, byte[]>? trace = null;
        lock (_lock)
        {
            _rx.AddRange(bytes);
            if (_traceIncoming) trace = OnTrace;
            Monitor.PulseAll(_lock);
        }
        trace?.Invoke(false, bytes);
    }

    // MARK: connect / disconnect

    public void Connect(bool enableTakeover = true)
    {
        if (IsOpen) return;
        _transport.Open(VendorId, ProductId);
        IsOpen = true;
        // The vendor tool puts the reader under host control before card operations; do the same so
        // MIFARE/NTAG/LF/self-check commands respond. (Version and beep work without it.)
        if (enableTakeover)
        {
            try { Request((ushort)Cmd.HostTakeoverEnable, new byte[] { 1 }, timeoutSeconds: 2); }
            catch { /* best effort */ }
        }
    }

    public void Disconnect()
    {
        if (IsOpen)
        {
            try { Request((ushort)Cmd.HostTakeoverEnable, new byte[] { 0 }, timeoutSeconds: 1); }
            catch { /* best effort */ }
        }
        _transport.Close();
        lock (_lock) { _rx.Clear(); }
        IsOpen = false;
    }

    public static bool IsPresent() => HidTransport.IsPresent(VendorId, ProductId);

    // MARK: request / response

    private void WriteReports(byte[] frame)
    {
        if (!IsOpen) throw new NotConnectedException();
        OnTrace?.Invoke(true, frame);
        int offset = 0;
        while (offset < frame.Length)
        {
            int len = Math.Min(HidTransport.ReportSize, frame.Length - offset);
            var chunk = new byte[HidTransport.ReportSize];   // zero-padded to a full report
            Array.Copy(frame, offset, chunk, 0, len);
            offset += len;
            _transport.Write(chunk);
        }
    }

    /// <summary>
    /// Send <paramref name="command"/> with <paramref name="payload"/>, wait for the first reply frame
    /// carrying the same command code, and return its data field. The firmware can stream page updates
    /// under another command (<paramref name="updateCommand"/>) or progress under the same one
    /// (<paramref name="acceptingReply"/>).
    /// </summary>
    public byte[] Request(ushort command, byte[]? payload = null, double timeoutSeconds = 5,
        int? expectedLength = null, ushort? updateCommand = null, bool traceResponses = true,
        Func<byte[], bool>? acceptingReply = null, Action<byte[]>? onUpdate = null)
    {
        if (!IsOpen) throw new NotConnectedException();
        lock (_lock)
        {
            _traceIncoming = traceResponses;
            _rx.Clear();
        }

        WriteReports(CybFrame.Encode(command, payload ?? Array.Empty<byte>()));

        var elapsed = System.Diagnostics.Stopwatch.StartNew();   // monotonic: immune to clock changes
        double timeoutMs = timeoutSeconds * 1000;
        lock (_lock)
        {
            while (true)
            {
                while (CybFrame.Parse(_rx) is var (frame, consumed))
                {
                    _rx.RemoveRange(0, consumed);
                    if (!(frame.Command == command || (updateCommand.HasValue && frame.Command == updateCommand.Value)))
                        continue;
                    if (!frame.ChecksumOK) throw new BadChecksumException(frame.Command);
                    if (frame.Command != command) { onUpdate?.Invoke(frame.Data); continue; }
                    if (expectedLength is int want && frame.Data.Length < want)
                        throw new ShortResponseException(command, frame.Data.Length, want);
                    if (acceptingReply != null && !acceptingReply(frame.Data)) continue;
                    return frame.Data;
                }
                double remaining = timeoutMs - elapsed.Elapsed.TotalMilliseconds;
                if (remaining <= 0) throw new ReaderTimeoutException(command);
                Monitor.Wait(_lock, (int)Math.Ceiling(Math.Min(remaining, 250)));
            }
        }
    }

    public byte[] Request(Cmd command, byte[]? payload = null, double timeoutSeconds = 5, int? expectedLength = null)
        => Request((ushort)command, payload, timeoutSeconds, expectedLength);

    /// <summary>Send a frame without waiting for a reply (beep / find).</summary>
    public void SendNoReply(ushort command, byte[]? payload = null)
    {
        if (!IsOpen) throw new NotConnectedException();
        WriteReports(CybFrame.Encode(command, payload ?? Array.Empty<byte>()));
    }
}
