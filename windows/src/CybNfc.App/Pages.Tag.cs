using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace CybNfc.App;

internal sealed class TagDetectionPage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "Tag detection";
    public override string Glyph => "";

    private readonly InfoBar _bar = Ui.Status();
    private readonly TextBlock _nfc = Ui.Body("—");
    private readonly TextBlock _lf = Ui.Body("—");

    protected override FrameworkElement Build()
    {
        Busy = new ProgressRing { IsActive = false, Width = 20, Height = 20, HorizontalAlignment = HorizontalAlignment.Left };

        var scan = Gated(Ui.Action("Scan for tags", async (_, _) => await Scan(), primary: true));

        var fob = Ui.Action("Clone a door fob →", (_, _) => Navigate<DoorFobPage>());
        var sticker = Ui.Action("Clone a sticker →", (_, _) => Navigate<StickerClonePage>());
        var mifare = Ui.Action("Read a MIFARE card →", (_, _) => Navigate<MifarePage>());

        return Ui.VStack(16,
            Ui.Card("Detect",
                Ui.Body("Place a card or fob flat on the reader, then scan. Each band is probed in turn; a hit on one band does not rule out the other.", secondary: true),
                Ui.HStack(8, scan, Busy)),
            Ui.Card("Result",
                Ui.Row("13.56 MHz (NFC-A)", _nfc),
                Ui.Row("125 kHz (LF)", _lf)),
            Ui.Card("Next steps",
                Ui.Body("Choose the workflow that matches what was detected:", secondary: true),
                Ui.HStack(8, fob, sticker, mifare)),
            _bar);
    }

    private async Task Scan()
    {
        if (!Controller.IsConnected) await Controller.Connect();
        if (!Controller.IsConnected) { Report(_bar, InfoBarSeverity.Error, Controller.LastConnectError ?? "Reader not connected."); return; }
        await Run(_bar, "Scanning both bands…", d => d.DetectTagFrequencies(), r =>
        {
            _nfc.Text = Describe(r.NfcA) + (r.NfcModel is { } m ? $" — {m}" : "");
            _lf.Text = Describe(r.LowFrequency);
            bool any = r.NfcA.Band == TagBand.Detected || r.LowFrequency.Band == TagBand.Detected;
            Report(_bar, any ? InfoBarSeverity.Success : InfoBarSeverity.Warning,
                any ? "Tag detected — pick a workflow below." : "No tag detected. Reseat the tag and scan again.");
        });
    }

    private static string Describe(TagBandResult r) => r.Band switch
    {
        TagBand.Detected => "detected",
        TagBand.NotDetected => "not detected",
        _ => $"inconclusive ({r.Reason})",
    };

}
