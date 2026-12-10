using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace CybNfc.App;

internal sealed class LFPage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "125 kHz";
    public override string Glyph => "";

    private readonly InfoBar _bar = Ui.Status();
    private readonly TextBlock _info = Ui.Mono("—");
    private Button _clone = null!;
    private byte[] _captured = Array.Empty<byte>();

    protected override FrameworkElement Build()
    {
        Busy = new ProgressRing { IsActive = false, Width = 20, Height = 20, HorizontalAlignment = HorizontalAlignment.Left };

        var read = Gated(Ui.Action("Read tag", async (_, _) => await ReadTag(), primary: true));
        _clone = Gated(Ui.Action("Clone to blank (T5577 / EM4305)", async (_, _) => await Write()));

        return Ui.VStack(16,
            Ui.Card("125 kHz (EM4100 / HID Prox)",
                Ui.HStack(8, read, _clone, Busy),
                _info),
            Ui.Card("How it works",
                Ui.Body("Place the source tag and Read, then swap to a writable tag and Clone. Only clone credentials you are authorised to copy. For decoded door fobs, use the Door fob panel instead.", secondary: true)),
            _bar);
    }

    private async Task ReadTag() =>
        await Run(_bar, "Reading 125 kHz tag…", d => d.LfRead(), card =>
        {
            _captured = card.Raw;
            _info.Text = $"captured: {card.IdHex}";
            Report(_bar, InfoBarSeverity.Success, "Tag captured.");
            OnConnectionChanged();
        });

    private async Task Write()
    {
        if (_captured.Length == 0) { Report(_bar, InfoBarSeverity.Warning, "Read a source tag first."); return; }
        var record = _captured;
        await Run(_bar, "Writing to blank…", d => d.LfWrite(record), reply =>
            Report(_bar, InfoBarSeverity.Success, "Clone reply: " + Hex.Of(reply)));
    }

    protected override void OnConnectionChanged()
    {
        base.OnConnectionChanged();
        _clone.IsEnabled = Controller.IsConnected && (Busy is null || !Busy.IsActive) && _captured.Length > 0;
    }
}

internal sealed class KeyRecoveryPage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "Key recovery";
    public override string Glyph => "";

    private readonly InfoBar _bar = Ui.Status();
    private readonly TextBlock _output = Ui.Mono("—");

    protected override FrameworkElement Build()
    {
        Busy = new ProgressRing { IsActive = false, Width = 20, Height = 20, HorizontalAlignment = HorizontalAlignment.Left };

        var dictionary = Gated(Ui.Action("Dictionary / reader scan (0x62)", async (_, _) =>
            await Attack("Reader scan", d => d.MifareReaderScan()), primary: true));
        var darkside = Gated(Ui.Action("Darkside / MFOC (0x61)", async (_, _) =>
            await Attack("Darkside", d => d.MifareDarkside())));

        return Ui.VStack(16,
            Ui.Card("MIFARE Classic key recovery",
                Ui.Body("Recovers MIFARE Classic sector keys you don't have. Use only on cards and systems you own or are explicitly authorised to test. These run on the reader and can take up to ~2 minutes.", secondary: true),
                Ui.HStack(8, dictionary, darkside, Busy),
                new ScrollViewer { Content = _output, MaxHeight = 240, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }),
            _bar);
    }

    private async Task Attack(string name, Func<CybDevice, CybDevice.Reply> work) =>
        await Run(_bar, $"{name} running…", work, reply =>
        {
            _output.Text = $"status={(reply.Status?.ToString() ?? "?")}\n{Hex.Of(reply.Raw)}";
            Report(_bar, reply.Ok ? InfoBarSeverity.Success : InfoBarSeverity.Warning, $"{name} finished (status {reply.Status?.ToString() ?? "?"}).");
        });
}
