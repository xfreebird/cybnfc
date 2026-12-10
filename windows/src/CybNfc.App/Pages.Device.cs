using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace CybNfc.App;

internal sealed class DevicePage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "Device";
    public override string Glyph => "";

    private readonly InfoBar _bar = Ui.Status();
    private readonly TextBlock _model = Ui.Body("—");
    private readonly TextBlock _family = Ui.Body("—");
    private readonly TextBlock _cpu = Ui.Body("—");
    private readonly TextBlock _raw = Ui.Mono("—");

    protected override FrameworkElement Build()
    {
        Busy = new ProgressRing { IsActive = false, Width = 20, Height = 20, HorizontalAlignment = HorizontalAlignment.Left };

        var refresh = Gated(Ui.Action("Refresh", async (_, _) => await ReadVersion(), primary: true));
        var beep = Gated(Ui.Action("Beep", async (_, _) =>
            await Run(_bar, "Sending beep…", d => d.Beep(), () => Report(_bar, InfoBarSeverity.Success, "Beeped."))));
        var find = Gated(Ui.Action("Find device", async (_, _) =>
            await Run(_bar, "Flashing + beeping…", d => d.FindDevice(), () => Report(_bar, InfoBarSeverity.Success, "Find command sent."))));
        var self = Gated(Ui.Action("Self-check", async (_, _) =>
            await Run(_bar, "Running self-test…", d => d.SelfCheck(), r => Report(_bar, InfoBarSeverity.Success, "Self-check: " + Hex.Of(r)))));

        return Ui.VStack(16,
            Ui.Card("Firmware",
                Ui.Row("Model", _model),
                Ui.Row("Family", _family),
                Ui.Row("CPU-card tunnel", _cpu),
                Ui.Row("Version bytes", _raw)),
            Ui.Card("Actions",
                Ui.HStack(8, refresh, beep, find, self),
                Busy),
            _bar);
    }

    private async Task ReadVersion() =>
        await Run(_bar, "Reading firmware…", d => d.Version(), v =>
        {
            Apply(v);
            Report(_bar, InfoBarSeverity.Success, "Firmware details updated.");
        });

    private void Apply(DeviceVersion v)
    {
        _model.Text = v.Model;
        _family.Text = v.Family;
        _cpu.Text = v.SupportsCPUCard ? "supported" : "not available";
        _raw.Text = Hex.Of(v.Raw);
    }

    protected override void OnConnectionChanged()
    {
        base.OnConnectionChanged();
        if (Controller.IsConnected && Controller.Version is { } v) Apply(v);
    }
}
