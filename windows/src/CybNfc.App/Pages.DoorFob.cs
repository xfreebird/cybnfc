using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace CybNfc.App;

internal sealed class CloneException(string message) : Exception(message);

/// <summary>Shared step / activity / error widgets for the guided clone panels.</summary>
internal static class Guided
{
    public static FrameworkElement StepHeading(int number, string title, bool done)
    {
        var marker = new TextBlock
        {
            Text = done ? "✓" : number.ToString(),
            FontWeight = FontWeights.SemiBold,
            FontSize = 16,
            Foreground = Ui.ThemeBrush(done ? "SystemFillColorSuccessBrush" : "AccentTextFillColorPrimaryBrush"),
        };
        return Ui.HStack(10, marker, new TextBlock { Text = title, FontWeight = FontWeights.SemiBold, FontSize = 15, VerticalAlignment = VerticalAlignment.Center });
    }

    public static FrameworkElement ActivityRow(string text)
    {
        return Ui.HStack(8,
            new ProgressRing { IsActive = true, Width = 18, Height = 18 },
            Ui.Body(text, secondary: true));
    }

    public static FrameworkElement ErrorRow(string text)
    {
        return new InfoBar { IsOpen = true, IsClosable = false, Severity = InfoBarSeverity.Error, Message = text };
    }

    public static Border PlainCard(params UIElement[] children) => Ui.Card(null, children);
}

internal sealed class DoorFobPage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "Door fob";
    public override string Glyph => "";

    private sealed class FobTransfer
    {
        public DoorFob? Source;
        public DoorFob? Destination;
        public Guid? DestinationCheckId;
        public bool DestinationChecked => DestinationCheckId != null;
        public bool Verified;
        public string? Activity;
        public string? Error;
    }

    private FobTransfer _transfer = new();
    private bool _confirmingWrite;
    private bool _busy;
    private readonly StackPanel _steps = new() { Spacing = 12 };

    protected override FrameworkElement Build()
    {
        var note = Ui.Body("Only clone fobs you own or are explicitly authorised to copy. The blank must be a writable T5577 or EM4305 tag.", secondary: true);
        Render();
        return Ui.VStack(16, _steps, note);
    }

    // MARK: operations

    private async Task ReadSource()
    {
        if (!Controller.IsConnected || _busy) return;
        _transfer = new FobTransfer { Activity = "Reading source fob…" };
        _busy = true; Render();
        try
        {
            var fob = await Controller.Perform(d => d.ScanDoorFob()
                ?? throw new CloneException("No 125 kHz door fob detected. Place the source fob flat in the center of the reader."));
            _transfer = new FobTransfer { Source = fob };
        }
        catch (Exception e) { _transfer = new FobTransfer { Error = e.Message }; }
        _busy = false; Render();
    }

    private async Task CheckDestination()
    {
        if (!(Controller.IsConnected && !_busy && _transfer.Source is { } source)) return;
        _confirmingWrite = false;
        _transfer = new FobTransfer { Source = source, Activity = "Checking the destination…" };
        _busy = true; Render();
        try
        {
            var present = await Controller.Perform(d => d.ScanDoorFob());
            _transfer = present == source
                ? new FobTransfer { Source = source, Error = "The source fob is still on the reader. Swap it for the writable blank and check again." }
                : new FobTransfer { Source = source, Destination = present, DestinationCheckId = Guid.NewGuid() };
        }
        catch (Exception e) { _transfer = new FobTransfer { Source = source, Error = e.Message }; }
        _busy = false; Render();
    }

    private async Task Write()
    {
        if (!(Controller.IsConnected && !_busy && !_transfer.Verified && _transfer.DestinationChecked && _transfer.Source is { } source)) return;
        var reviewed = _transfer.Destination;
        var checkId = _transfer.DestinationCheckId;
        _confirmingWrite = false;
        _transfer.Activity = "Writing and reading back the blank…";
        _transfer.Error = null;
        _busy = true; Render();
        try
        {
            var readBack = await Controller.Perform(d =>
            {
                d.WriteDoorFob(source, present =>
                {
                    if (present != reviewed) throw new CloneException("The destination changed after you checked it. Check it again before writing.");
                });
                var rb = d.ScanDoorFob() ?? throw new CloneException("The write was sent, but the blank did not respond. Keep it on the reader and check the destination again.");
                if (rb != source) throw new CloneException("Verification failed. The blank reports a different ID. Check the destination again before retrying.");
                return rb;
            });
            _transfer = new FobTransfer { Source = source, Destination = readBack, DestinationCheckId = checkId, Verified = true };
        }
        catch (Exception e) { _transfer = new FobTransfer { Source = source, Error = e.Message }; }
        _busy = false; Render();
    }

    private void UseAnotherDestination() { _transfer = new FobTransfer { Source = _transfer.Source }; _confirmingWrite = false; Render(); }
    private void StartOver() { _transfer = new FobTransfer(); _confirmingWrite = false; Render(); }

    // MARK: rendering

    private Button Btn(string text, Func<Task> handler, bool primary = false, bool needsConnection = true)
    {
        var b = new Button { Content = text };
        if (primary) b.Style = Application.Current.Resources["AccentButtonStyle"] as Style;
        b.Click += async (_, _) => await handler();
        b.IsEnabled = !needsConnection || (Controller.IsConnected && !_busy);
        return b;
    }

    private Button Plain(string text, Action handler, bool needsConnection = false)
    {
        var b = new Button { Content = text };
        b.Click += (_, _) => handler();
        b.IsEnabled = !needsConnection || (Controller.IsConnected && !_busy);
        return b;
    }

    private void Render()
    {
        _steps.Children.Clear();
        _steps.Children.Add(Step1());
        _steps.Children.Add(Step2());
        _steps.Children.Add(Step3());
        if (_transfer.Source != null && !_transfer.Verified)
            _steps.Children.Add(Plain("Start over", StartOver));
    }

    private UIElement Step1()
    {
        var items = new List<UIElement> { Guided.StepHeading(1, "Read the source fob", _transfer.Source != null) };
        if (_transfer.Source is { } source) items.Add(FobPreview(source, "Captured fob"));
        else if (_transfer.Activity is { } activity) items.Add(Guided.ActivityRow(activity));
        else
        {
            items.Add(Ui.Body("Place the 125 kHz door fob you want to clone flat in the center of the reader.", secondary: true));
            if (_transfer.Error is { } error) items.Add(Guided.ErrorRow(error));
            items.Add(Btn("Read source fob", ReadSource, primary: true));
        }
        return Guided.PlainCard(items.ToArray());
    }

    private UIElement Step2()
    {
        var items = new List<UIElement> { Guided.StepHeading(2, "Check the destination", _transfer.DestinationChecked) };
        if (_transfer.DestinationChecked)
        {
            if (_transfer.Destination is { } destination) items.Add(FobPreview(destination, _transfer.Verified ? "ID read back" : "Destination at last check"));
            else items.Add(Ui.Body("No fob responded. The reader could not confirm a destination is present.", secondary: true));
            if (!_transfer.Verified)
                items.Add(Ui.HStack(8, Btn("Check again", CheckDestination), Plain("Change destination", UseAnotherDestination)));
        }
        else if (_transfer.Source != null)
        {
            if (_transfer.Activity is { } activity && _transfer.Destination == null) items.Add(Guided.ActivityRow(activity));
            items.Add(Ui.Body("Remove the source fob. Place a writable T5577 or EM4305 blank on the reader and check it.", secondary: true));
            if (_transfer.Error is { } error) items.Add(Guided.ErrorRow(error));
            items.Add(Btn("Check destination", CheckDestination, primary: true));
        }
        else items.Add(Ui.Body("Swap fobs after reading the source.", secondary: true));
        return Guided.PlainCard(items.ToArray());
    }

    private UIElement Step3()
    {
        var items = new List<UIElement> { Guided.StepHeading(3, "Write and verify the fob ID", _transfer.Verified) };
        if (_transfer.Verified)
        {
            items.Add(new TextBlock { Text = "✓ Fob ID matched", FontWeight = FontWeights.SemiBold, Foreground = Ui.ThemeBrush("SystemFillColorSuccessBrush") });
            items.Add(Ui.HStack(8, Btn("Clone another blank", () => { UseAnotherDestination(); return Task.CompletedTask; }, primary: true), Plain("Start over", StartOver)));
        }
        else if (_transfer.DestinationChecked && _transfer.Source != null)
        {
            if (_transfer.Activity is { } activity) items.Add(Guided.ActivityRow(activity));
            else if (_confirmingWrite)
            {
                items.Add(Ui.Body("Write the source ID to this blank? The write overwrites whatever is on the blank.", secondary: true));
                items.Add(Ui.HStack(8, Btn("Confirm clone", Write, primary: true), Plain("Cancel", () => { _confirmingWrite = false; Render(); })));
            }
            else
            {
                items.Add(Ui.Body("Keep the blank on the reader until the app reads back and verifies its ID.", secondary: true));
                if (_transfer.Error is { } error) items.Add(Guided.ErrorRow(error));
                items.Add(Ui.HStack(8,
                    Btn("Clone and verify", () => { _confirmingWrite = true; Render(); return Task.CompletedTask; }, primary: true),
                    Plain("Change destination", UseAnotherDestination)));
            }
        }
        else items.Add(Ui.Body("Writing becomes available after the destination check.", secondary: true));
        return Guided.PlainCard(items.ToArray());
    }

    private static UIElement FobPreview(DoorFob fob, string title)
    {
        string detail = fob.Kind == DoorFobType.Em4100 ? $"Customer {fob.Customer}" : $"Facility {fob.Customer}";
        return Guided.PlainCard(
            Ui.HStack(8,
                new TextBlock { Text = title, FontWeight = FontWeights.SemiBold },
                new TextBlock { Text = $"{fob.Kind.Label()} · 125 kHz", Foreground = Ui.ThemeBrush("TextFillColorSecondaryBrush"), VerticalAlignment = VerticalAlignment.Center }),
            Ui.Row("Fob ID", Ui.Mono(fob.IdHex)),
            Ui.Body($"{detail} · Card number {fob.Number}", secondary: true),
            Ui.Mono(Hex.Of(fob.Record)));
    }

    protected override void OnConnectionChanged() => Render();
}
