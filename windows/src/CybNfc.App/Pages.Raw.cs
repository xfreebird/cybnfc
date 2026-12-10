using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace CybNfc.App;

internal sealed class RawConsolePage : PanelPage
{
    public override string Title => "Raw console";
    public override string Glyph => "";

    private readonly InfoBar _bar = Ui.Status();
    private readonly TextBox _cmd = Ui.TextField("cmd hex", "54");
    private readonly TextBox _data = Ui.TextField("data hex", "00");
    private readonly TextBox _timeout = Ui.TextField("timeout s", "5");
    private readonly TextBlock _output = Ui.Mono("—");
    private readonly TextBlock _trace = Ui.Mono("");
    private readonly List<string> _traceLines = new();

    public RawConsolePage(ReaderController controller) : base(controller)
    {
        controller.Trace += (outbound, bytes) =>
        {
            _traceLines.Add($"{(outbound ? "tx" : "rx")}  {Hex.Of(bytes)}");
            if (_traceLines.Count > 200) _traceLines.RemoveRange(0, _traceLines.Count - 200);
            _trace.Text = string.Join("\n", _traceLines);
        };
    }

    protected override FrameworkElement Build()
    {
        Busy = new ProgressRing { IsActive = false, Width = 20, Height = 20, HorizontalAlignment = HorizontalAlignment.Left };
        _cmd.Width = 90;
        _timeout.Width = 80;
        _data.MinWidth = 160;

        var send = Gated(Ui.Action("Send", async (_, _) => await Send(), primary: true));
        var clearTrace = Ui.Action("Clear trace", (_, _) => { _traceLines.Clear(); _trace.Text = ""; });

        var row = Ui.HStack(8,
            new TextBlock { Text = "cmd", VerticalAlignment = VerticalAlignment.Center }, _cmd,
            new TextBlock { Text = "data", VerticalAlignment = VerticalAlignment.Center }, _data,
            new TextBlock { Text = "timeout", VerticalAlignment = VerticalAlignment.Center }, _timeout,
            send, Busy);

        return Ui.VStack(16,
            Ui.Card("Raw command",
                Ui.Body("Send any firmware command frame and see the decoded reply. This is the ground truth: it uses the verified 55 / cmd / len / data / checksum framing, so it reaches every device capability even where a typed helper's field layout is unconfirmed.", secondary: true),
                row,
                new ScrollViewer { Content = _output, MaxHeight = 220, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }),
            Ui.Card("Wire trace",
                Ui.HStack(8, clearTrace),
                new ScrollViewer { Content = _trace, MaxHeight = 220, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }),
            CommandReference(),
            _bar);
    }

    private async Task Send()
    {
        string cmdHex = _cmd.Text.Replace("0x", "").Trim();
        ushort cmd;
        try { cmd = Convert.ToUInt16(cmdHex, 16); }
        catch { Report(_bar, InfoBarSeverity.Error, "Bad command hex."); return; }
        byte[] data;
        try { data = Hex.FromString(_data.Text); }
        catch { Report(_bar, InfoBarSeverity.Error, "Bad data hex."); return; }
        double timeout = double.TryParse(_timeout.Text, out var t) ? Math.Clamp(t, 1, 125) : 5;

        await Run(_bar, $"Sending 0x{cmd:X4}…", d => d.Request(cmd, data, timeout), reply =>
        {
            _output.Text = $"cmd=0x{cmd:X4} → {reply.Length} bytes\n{Hex.Of(reply)}";
            Report(_bar, InfoBarSeverity.Success, $"Reply: {reply.Length} bytes.");
        });
    }

    private static Border CommandReference()
    {
        (string, string)[] rows =
        {
            ("54", "Get version"), ("55", "Beep / LED"), ("52", "Find device"), ("AB", "Self-check"),
            ("69", "MIFARE identify"), ("62", "MIFARE read/crack"), ("6C", "Read block"), ("6A", "Write block"),
            ("68", "Check keys"), ("64", "Nested attack"), ("61", "MFOC/darkside"),
            ("81", "NTAG read"), ("82", "NTAG write"), ("72", "LF read"), ("73", "LF write"),
        };
        var list = new StackPanel { Spacing = 4 };
        foreach (var (code, name) in rows)
            list.Children.Add(Ui.HStack(10,
                new TextBlock { Text = code, FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Consolas"), Foreground = Ui.ThemeBrush("AccentTextFillColorPrimaryBrush") },
                Ui.Body(name, secondary: true)));
        return Ui.Card("Command reference", list);
    }
}
