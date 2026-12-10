using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Storage;
using Windows.Storage.Pickers;

namespace CybNfc.App;

internal sealed class MifarePage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "MIFARE Classic";
    public override string Glyph => "";

    private readonly InfoBar _bar = Ui.Status();
    private readonly TextBlock _card = Ui.Body("No card identified yet.", secondary: true);
    private readonly TextBlock _progress = Ui.Body("");
    private readonly TextBlock _blocks = Ui.Mono("");
    private Button _read = null!, _save = null!, _clone = null!;

    private MifareCardInfo? _info;
    private MifareDump _dump = new();

    protected override FrameworkElement Build()
    {
        Busy = new ProgressRing { IsActive = false, Width = 20, Height = 20, HorizontalAlignment = HorizontalAlignment.Left };

        var identify = Gated(Ui.Action("Identify card", async (_, _) => await Identify(), primary: true));
        _read = Gated(Ui.Action("Read all blocks", async (_, _) => await ReadCard()));
        _save = Gated(Ui.Action("Save .mfd…", async (_, _) => await Save()));
        _clone = Gated(Ui.Action("Clone to magic card", async (_, _) => await Clone()));

        var blockScroll = new ScrollViewer
        {
            Content = _blocks,
            MaxHeight = 320,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        };

        return Ui.VStack(16,
            Ui.Card("Card", _card,
                Ui.HStack(8, identify, _read, _save, _clone),
                Ui.HStack(8, Busy, _progress)),
            Ui.Card("Blocks", blockScroll),
            Ui.Card("Cloning",
                Ui.Body("Reading recovers each block with the known-key list; cloning writes every recovered block to a writable gen1/gen2 \"magic\" card. Blank destinations usually take the factory key FF FF FF FF FF FF.", secondary: true)),
            _bar);
    }

    private async Task Identify() =>
        await Run(_bar, "Identifying card…", d => d.MifareIdentify(), info =>
        {
            _info = info;
            if (info.Uid.Length == 0) { _card.Text = "No card on the reader."; Report(_bar, InfoBarSeverity.Warning, "Place a MIFARE card on the reader."); return; }
            _card.Text = $"{info.Kind} · UID {Hex.Of(info.Uid)} · ATQA {info.Atqa:X4} · SAK {info.Sak:X2} · {info.BlockCount} blocks";
            Report(_bar, InfoBarSeverity.Success, "Card identified.");
        });

    private async Task ReadCard()
    {
        if (_info is null || _info.Uid.Length == 0) { Report(_bar, InfoBarSeverity.Warning, "Identify a card first."); return; }
        var info = _info;
        bool ok = await Run(_bar, "Reading blocks…", d => d.MifareReadCard(info,
            progress: (done, total) => Controller.OnUi(() => _progress.Text = $"read {done}/{total}")), dump =>
        {
            _dump = dump;
            _blocks.Text = RenderBlocks(dump);
            int read = dump.Blocks.Count(b => b.Data.Length == 16);
            Report(_bar, InfoBarSeverity.Success, $"Read {read}/{dump.Blocks.Count} blocks.");
        });
        _progress.Text = "";
        OnConnectionChanged();
        _ = ok;
    }

    private async Task Save()
    {
        if (_dump.Blocks.Count == 0) { Report(_bar, InfoBarSeverity.Warning, "Read a card first."); return; }
        var picker = new FileSavePicker { SuggestedFileName = $"mifare-{(_info is { } i ? Hex.Of(i.Uid) : "dump")}" };
        WinRT.Interop.InitializeWithWindow.Initialize(picker, MainWindow.Hwnd);
        picker.FileTypeChoices.Add("MIFARE dump", new List<string> { ".mfd" });
        var file = await picker.PickSaveFileAsync();
        if (file is null) return;
        await FileIO.WriteBytesAsync(file, _dump.Binary());
        Report(_bar, InfoBarSeverity.Success, $"Saved {_dump.Binary().Length} bytes to {file.Name}.");
    }

    private async Task Clone()
    {
        if (_dump.Blocks.Count == 0) { Report(_bar, InfoBarSeverity.Warning, "Read a card first."); return; }
        var dump = _dump;
        await Run(_bar, "Writing to magic card…", d =>
        {
            d.MifareClone(dump,
                keyFor: block => dump.Blocks[block].KeyA ?? new byte[] { 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF },
                progress: (done, total) => Controller.OnUi(() => _progress.Text = $"wrote {done}/{total}"));
            return true;
        }, _ =>
        {
            _progress.Text = "";
            Report(_bar, InfoBarSeverity.Success, "Clone written — read the destination card again to verify.");
        });
    }

    private static string RenderBlocks(MifareDump dump) =>
        string.Join("\n", dump.Blocks.Select(b =>
            $"{b.Index,3}  {(b.Data.Length == 16 ? Hex.Of(b.Data) : "—— unread ——")}{(b.IsSectorTrailer ? "   (trailer)" : "")}"));

    protected override void OnConnectionChanged()
    {
        base.OnConnectionChanged();
        bool ready = Controller.IsConnected && (Busy is null || !Busy.IsActive);
        _read.IsEnabled = ready && _info is { Uid.Length: > 0 };
        _save.IsEnabled = _dump.Blocks.Count > 0;
        _clone.IsEnabled = ready && _dump.Blocks.Count > 0;
    }
}
