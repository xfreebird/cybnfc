using Microsoft.UI.Dispatching;

namespace CybNfc.App;

/// <summary>
/// Owns the single <see cref="CybDevice"/>, serializes every reader operation (the firmware handles one
/// command at a time), runs them off the UI thread, and raises <see cref="Changed"/> on the UI thread.
/// The WinUI counterpart of the Linux ReaderController / macOS AppModel.
/// </summary>
public sealed class ReaderController
{
    private readonly CybDevice _device = new();
    private readonly DispatcherQueue _ui;
    private readonly SemaphoreSlim _gate = new(1, 1);

    public bool IsConnected { get; private set; }
    public DeviceVersion? Version { get; private set; }
    public string? LastConnectError { get; private set; }

    /// <summary>Handoff for the sticker clone flow: the source image captured on one reader.</summary>
    public Type2Sticker? PendingCloneSource;

    public event Action? Changed;
    public event Action<bool, byte[]>? Trace;

    public ReaderController(DispatcherQueue ui)
    {
        _ui = ui;
        _device.OnTrace = (outbound, bytes) => _ui.TryEnqueue(() => Trace?.Invoke(outbound, bytes));
    }

    private void Notify() => _ui.TryEnqueue(() => Changed?.Invoke());

    /// <summary>Marshal an action onto the UI thread (for progress callbacks raised on a worker thread).</summary>
    public void OnUi(Action action) => _ui.TryEnqueue(() => action());

    /// <summary>Run a reader operation under the serial gate, off the UI thread.</summary>
    public async Task<T> Perform<T>(Func<CybDevice, T> work)
    {
        await _gate.WaitAsync();
        try { return await Task.Run(() => work(_device)); }
        finally { _gate.Release(); }
    }

    public Task Perform(Action<CybDevice> work) => Perform(d => { work(d); return true; });

    public async Task Connect()
    {
        LastConnectError = null;
        try
        {
            await Perform(d => { if (!d.IsOpen) d.Connect(); return 0; });
            try { Version = await Perform(d => d.Version()); } catch { Version = null; }
            IsConnected = _device.IsOpen;
        }
        catch (Exception e)
        {
            IsConnected = false;
            Version = null;
            LastConnectError = e.Message;
        }
        Notify();
    }

    public async Task ConnectOnLaunch()
    {
        if (await Task.Run(CybDevice.IsPresent)) await Connect();
    }

    public async Task Disconnect()
    {
        try { await Perform(d => { if (d.IsOpen) d.Disconnect(); return 0; }); } catch { /* ignore */ }
        IsConnected = false;
        Version = null;
        Notify();
    }
}
