using System.Text;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace CybNfc.App;

internal static class CloneHelpers
{
    /// <summary>Write and read back, mapping transport errors to guided-clone messages. Runs on the gate thread.</summary>
    public static Type2Sticker WriteAndVerifySticker(CybDevice device, byte[] message, Type2Sticker destination)
    {
        try { device.WriteType2Sticker(message, destination); }
        catch (StickerTransportException e) when (e.Kind == StickerTransportKind.DestinationChanged)
        { throw new CloneException("The destination changed. Check it again to review its current content."); }
        catch (Exception e)
        { throw new CloneException("The reader could not confirm the write. Check the destination before retrying. " + e.Message); }

        Type2Sticker readBack;
        try { readBack = device.ReadType2Sticker(); }
        catch (Exception e)
        { throw new CloneException("The write was sent, but read-back failed. Keep the destination on the reader and check it again. " + e.Message); }

        if (!readBack.VerifiesWrite(message, destination))
            throw new CloneException("Verification failed. Check the destination again before retrying.");
        return readBack;
    }

    public static bool SameUid(Type2Sticker a, Type2Sticker b) => a.Uid.AsSpan().SequenceEqual(b.Uid);
}

internal sealed class StickerClonePage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "Clone sticker";
    public override string Glyph => "";

    private sealed class StickerTransfer
    {
        public Type2Sticker? Source;
        public Type2Sticker? Destination;
        public bool Verified;
        public string? Activity;
        public string? Error;
    }

    private StickerTransfer _transfer = new();
    private bool _confirmingReplace;
    private bool _busy;
    private readonly StackPanel _steps = new() { Spacing = 12 };

    protected override FrameworkElement Build()
    {
        var note = Ui.Body("Only clone stickers you own or are authorised to copy. The destination must be a writable NTAG213/215/216.", secondary: true);
        Render();
        return Ui.VStack(16, _steps, note);
    }

    private async Task ReadSource()
    {
        if (!Controller.IsConnected || _busy) return;
        _transfer = new StickerTransfer { Activity = "Reading source sticker…" };
        _busy = true; Render();
        try
        {
            var sticker = await Controller.Perform(d =>
            {
                var s = d.ReadType2Sticker();
                if (s.Message is null) throw new CloneException("No NDEF message was found. Place a sticker containing text or a link on the reader.");
                if (!s.HasCopyableContent) throw new CloneException("This sticker contains network settings. Choose a source with text or a link.");
                return s;
            });
            _transfer = new StickerTransfer { Source = sticker };
        }
        catch (Exception e) { _transfer = new StickerTransfer { Error = e.Message }; }
        _busy = false; Render();
    }

    private async Task CheckDestination()
    {
        if (!(Controller.IsConnected && !_busy && _transfer.Source is { Message: { } message } source)) return;
        _confirmingReplace = false;
        _transfer = new StickerTransfer { Source = source, Activity = "Checking destination sticker…" };
        _busy = true; Render();
        try
        {
            var destination = await Controller.Perform(d =>
            {
                var dest = d.ReadType2Sticker();
                if (CloneHelpers.SameUid(dest, source)) throw new CloneException("The source sticker is still on the reader. Swap it for the destination and check again.");
                _ = dest.PagesForWriting(message);
                return dest;
            });
            _transfer = new StickerTransfer { Source = source, Destination = destination };
        }
        catch (Exception e) { _transfer = new StickerTransfer { Source = source, Error = e.Message }; }
        _busy = false; Render();
    }

    private async Task Write()
    {
        if (!Controller.IsConnected || _busy || _transfer.Verified) return;
        if (!(_transfer.Source is { Message: { } message } source && _transfer.Destination is { } destination)) return;
        if (CloneHelpers.SameUid(destination, source)) return;
        _confirmingReplace = false;
        _transfer.Activity = "Writing and reading back the destination…";
        _transfer.Error = null;
        _busy = true; Render();
        try
        {
            var readBack = await Controller.Perform(d => CloneHelpers.WriteAndVerifySticker(d, message, destination));
            _transfer = new StickerTransfer { Source = source, Destination = readBack, Verified = true };
        }
        catch (Exception e) { _transfer = new StickerTransfer { Source = source, Error = e.Message }; }
        _busy = false; Render();
    }

    private void UseAnotherDestination() { _transfer = new StickerTransfer { Source = _transfer.Source }; _confirmingReplace = false; Render(); }
    private void StartOver() { _transfer = new StickerTransfer(); _confirmingReplace = false; Render(); }

    private Button Btn(string text, Func<Task> handler, bool primary = false, bool needsConnection = true)
    {
        var b = new Button { Content = text };
        if (primary) b.Style = Application.Current.Resources["AccentButtonStyle"] as Style;
        b.Click += async (_, _) => await handler();
        b.IsEnabled = !needsConnection || (Controller.IsConnected && !_busy);
        return b;
    }

    private Button Plain(string text, Action handler)
    {
        var b = new Button { Content = text };
        b.Click += (_, _) => handler();
        return b;
    }

    private void Render()
    {
        if (_transfer.Source is null && Controller.PendingCloneSource is { } pending)
        {
            Controller.PendingCloneSource = null;
            _transfer = new StickerTransfer { Source = pending };
        }
        _steps.Children.Clear();
        _steps.Children.Add(Step1());
        _steps.Children.Add(Step2());
        _steps.Children.Add(Step3());
        if (_transfer.Source != null && !_transfer.Verified) _steps.Children.Add(Plain("Start over", StartOver));
    }

    private UIElement Step1()
    {
        var items = new List<UIElement> { Guided.StepHeading(1, "Read the source sticker", _transfer.Source != null) };
        if (_transfer.Source is { } source) items.Add(Preview(source, "Captured content"));
        else if (_transfer.Activity is { } activity) items.Add(Guided.ActivityRow(activity));
        else
        {
            items.Add(Ui.Body("Place the sticker containing the text or link you want to clone on the reader.", secondary: true));
            if (_transfer.Error is { } error) items.Add(Guided.ErrorRow(error));
            items.Add(Btn("Read source sticker", ReadSource, primary: true));
        }
        return Guided.PlainCard(items.ToArray());
    }

    private UIElement Step2()
    {
        var items = new List<UIElement> { Guided.StepHeading(2, "Check the destination", _transfer.Destination != null) };
        if (_transfer.Destination is { } destination) items.Add(Preview(destination, _transfer.Verified ? "Content read back" : "Current content"));
        else if (_transfer.Source != null)
        {
            if (_transfer.Activity is { } activity) items.Add(Guided.ActivityRow(activity));
            items.Add(Ui.Body("Remove the source and place the destination sticker on the reader.", secondary: true));
            if (_transfer.Error is { } error) items.Add(Guided.ErrorRow(error));
            items.Add(Btn("Check destination", CheckDestination, primary: true));
        }
        else items.Add(Ui.Body("Swap stickers after reading the source.", secondary: true));
        return Guided.PlainCard(items.ToArray());
    }

    private UIElement Step3()
    {
        var items = new List<UIElement> { Guided.StepHeading(3, "Write and verify the clone", _transfer.Verified) };
        if (_transfer.Verified)
        {
            items.Add(new TextBlock { Text = "✓ Clone verified", FontWeight = FontWeights.SemiBold, Foreground = Ui.ThemeBrush("SystemFillColorSuccessBrush") });
            items.Add(Ui.HStack(8, Btn("Clone to another sticker", () => { UseAnotherDestination(); return Task.CompletedTask; }, primary: true), Plain("Start over", StartOver)));
        }
        else if (_transfer.Destination is { } destination && _transfer.Source != null)
        {
            if (_transfer.Activity is { } activity) items.Add(Guided.ActivityRow(activity));
            else if (_confirmingReplace)
            {
                items.Add(Ui.Body($"Replace the current content on {destination.Model}? This erases the existing NDEF message.", secondary: true));
                items.Add(Ui.HStack(8, Btn("Replace and verify", Write, primary: true), Plain("Cancel", () => { _confirmingReplace = false; Render(); })));
            }
            else
            {
                items.Add(Ui.Body("Keep the destination on the reader until the app reads back and verifies its content.", secondary: true));
                if (_transfer.Error is { } error) items.Add(Guided.ErrorRow(error));
                string writeTitle = destination.RequiresReplacement ? "Replace content…" : "Clone and verify";
                items.Add(Ui.HStack(8,
                    Btn(writeTitle, () =>
                    {
                        if (destination.RequiresReplacement) { _confirmingReplace = true; Render(); return Task.CompletedTask; }
                        return Write();
                    }, primary: true),
                    Plain("Change destination", UseAnotherDestination)));
            }
        }
        else items.Add(Ui.Body("Writing becomes available after the destination check.", secondary: true));
        return Guided.PlainCard(items.ToArray());
    }

    private static UIElement Preview(Type2Sticker sticker, string title) => Guided.PlainCard(
        Ui.HStack(8,
            new TextBlock { Text = title, FontWeight = FontWeights.SemiBold },
            new TextBlock { Text = $"{sticker.Model} · {sticker.Message?.Length ?? 0} bytes", Foreground = Ui.ThemeBrush("TextFillColorSecondaryBrush"), VerticalAlignment = VerticalAlignment.Center }),
        Ui.Body(sticker.Preview ?? (sticker.Message == null ? "Empty sticker" : "Existing NDEF message")));

    protected override void OnConnectionChanged() => Render();
}

internal sealed class StickerWritePage(ReaderController controller) : PanelPage(controller)
{
    public override string Title => "Write a sticker";
    public override string Glyph => "";

    private readonly RadioButton _kindUrl = new() { Content = "URL", GroupName = "stickerKind", IsChecked = true };
    private readonly RadioButton _kindText = new() { Content = "Text", GroupName = "stickerKind" };
    private readonly RadioButton _kindWiFi = new() { Content = "Wi-Fi", GroupName = "stickerKind" };
    private readonly TextBox _url = Ui.TextField("https://example.com");
    private readonly TextBox _text = Ui.TextField("Message");
    private readonly TextBox _ssid = Ui.TextField("Network name (SSID)");
    private readonly PasswordBox _pw = new() { PlaceholderText = "WPA2 password" };
    private readonly TextBlock _draftIssue = Ui.Body("", secondary: true);
    private readonly StackPanel _tail = new() { Spacing = 12 };

    private Type2Sticker? _destination;
    private bool _verified;
    private string? _error;
    private bool _confirmingReplace;
    private bool _busy;

    private int CurrentKind => _kindText.IsChecked == true ? 1 : (_kindWiFi.IsChecked == true ? 2 : 0);

    protected override FrameworkElement Build()
    {
        foreach (var r in new[] { _kindUrl, _kindText, _kindWiFi }) r.Checked += (_, _) => UpdateDraft();
        _url.TextChanged += (_, _) => UpdateDraft();
        _text.TextChanged += (_, _) => UpdateDraft();
        _ssid.TextChanged += (_, _) => UpdateDraft();
        _pw.PasswordChanged += (_, _) => UpdateDraft();

        var chooser = Ui.HStack(12, _kindUrl, _kindText, _kindWiFi);
        var fields = Ui.VStack(8, _url, _text, _ssid, _pw);
        var step1 = Ui.Card(null, Guided.StepHeading(1, "Choose what to write", false), chooser, fields, _draftIssue);

        var root = Ui.VStack(16, step1, _tail);
        UpdateDraft();
        return root;
    }

    private (byte[]? Message, string Issue) DraftMessage()
    {
        switch (CurrentKind)
        {
            case 1:
                var text = _text.Text;
                if (string.IsNullOrWhiteSpace(text)) return (null, "");
                if (Encoding.UTF8.GetByteCount(text) > 872) return (null, "This text is too long for an NTAG sticker.");
                return (Ndef.Text(text), "");
            case 2:
                string ssid = _ssid.Text, password = _pw.Password;
                if (ssid.Length == 0 && password.Length == 0) return (null, "");
                if (!Ndef.ValidWiFiCredentials(ssid, password))
                    return (null, "Enter a network name of 1–32 bytes and a WPA2 password of 8–63 bytes or 64 hexadecimal digits.");
                return (Ndef.Wifi(ssid, password), "");
            default:
                string link = _url.Text.Trim();
                if (link.Length == 0) return (null, "");
                if (Encoding.UTF8.GetByteCount(link) > 1024) return (null, "This link is too long for an NTAG sticker.");
                if (!(link.Contains(':') && (link.Contains("://") || link.StartsWith("mailto:") || link.StartsWith("tel:"))))
                    return (null, "Enter a complete URL, such as https://example.com.");
                return (Ndef.Uri(link), "");
        }
    }

    private void UpdateDraft()
    {
        _url.Visibility = CurrentKind == 0 ? Visibility.Visible : Visibility.Collapsed;
        _text.Visibility = CurrentKind == 1 ? Visibility.Visible : Visibility.Collapsed;
        _ssid.Visibility = CurrentKind == 2 ? Visibility.Visible : Visibility.Collapsed;
        _pw.Visibility = CurrentKind == 2 ? Visibility.Visible : Visibility.Collapsed;
        _verified = false;
        _error = null;
        var (_, issue) = DraftMessage();
        _draftIssue.Text = issue;
        _draftIssue.Visibility = issue.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        RenderTail();
    }

    private async Task Inspect()
    {
        if (!Controller.IsConnected || _busy) return;
        _destination = null; _verified = false; _error = null; _confirmingReplace = false;
        _busy = true; RenderTail();
        try { _destination = await Controller.Perform(d => d.ReadType2Sticker()); }
        catch (Exception e) { _error = e.Message; }
        _busy = false; RenderTail();
    }

    private async Task Write()
    {
        if (!(Controller.IsConnected && !_busy && _destination is { } destination)) return;
        var (message, _) = DraftMessage();
        if (message is null) return;
        _confirmingReplace = false;
        _busy = true; RenderTail();
        try
        {
            var readBack = await Controller.Perform(d => CloneHelpers.WriteAndVerifySticker(d, message, destination));
            _destination = readBack; _verified = true; _error = null;
        }
        catch (Exception e) { _error = e.Message; }
        _busy = false; RenderTail();
    }

    private Button Btn(string text, Func<Task> handler, bool primary = false, bool needsConnection = true)
    {
        var b = new Button { Content = text };
        if (primary) b.Style = Application.Current.Resources["AccentButtonStyle"] as Style;
        b.Click += async (_, _) => await handler();
        b.IsEnabled = !needsConnection || (Controller.IsConnected && !_busy);
        return b;
    }

    private Button Plain(string text, Action handler)
    {
        var b = new Button { Content = text };
        b.Click += (_, _) => handler();
        return b;
    }

    private void RenderTail()
    {
        _tail.Children.Clear();
        _tail.Children.Add(InspectStep());
        _tail.Children.Add(WriteStep());
    }

    private UIElement InspectStep()
    {
        var items = new List<UIElement> { Guided.StepHeading(2, "Inspect the destination", _destination != null) };
        if (_destination is { } destination)
        {
            items.Add(DestinationDetails(destination));
            if (destination.HasCopyableContent && destination.Message != null)
                items.Add(Plain("Clone this sticker", () =>
                {
                    Controller.PendingCloneSource = destination;
                    Navigate<StickerClonePage>();
                }));
        }
        else items.Add(Ui.Body("Place one writable NFC sticker on the reader to check its capacity and current content.", secondary: true));
        if (_busy && _destination is null) items.Add(Guided.ActivityRow("Inspecting sticker…"));
        if (_error is { } message) items.Add(Guided.ErrorRow(message));
        items.Add(Btn("Inspect sticker", Inspect));
        return Guided.PlainCard(items.ToArray());
    }

    private UIElement WriteStep()
    {
        var items = new List<UIElement> { Guided.StepHeading(3, "Write and verify", _verified) };
        var (message, _) = DraftMessage();
        bool hasMessage = message != null;
        if (_verified)
        {
            items.Add(new TextBlock { Text = "✓ Write verified. You can remove the sticker.", FontWeight = FontWeights.SemiBold, Foreground = Ui.ThemeBrush("SystemFillColorSuccessBrush") });
            items.Add(Btn("Inspect another sticker", Inspect));
        }
        else if (_destination is { CanWrite: true } destination && hasMessage)
        {
            if (_busy) items.Add(Guided.ActivityRow("Writing and verifying…"));
            else if (_confirmingReplace)
            {
                items.Add(Ui.Body($"Replace the current content on {destination.Model}? This erases the existing NDEF message.", secondary: true));
                items.Add(Ui.HStack(8, Btn("Replace and verify", Write, primary: true), Plain("Cancel", () => { _confirmingReplace = false; RenderTail(); })));
            }
            else
            {
                items.Add(Ui.Body("Keep the sticker on the reader until the app confirms the content.", secondary: true));
                string writeTitle = destination.RequiresReplacement ? "Replace content…" : "Write and verify";
                items.Add(Btn(writeTitle, () =>
                {
                    if (destination.RequiresReplacement) { _confirmingReplace = true; RenderTail(); return Task.CompletedTask; }
                    return Write();
                }, primary: true));
            }
        }
        else
        {
            string hint = _destination is null ? "Inspect the destination before writing."
                : _destination.CanWrite == false ? "Inspect a writable destination to continue."
                : "Enter the content you want to write.";
            items.Add(Ui.Body(hint, secondary: true));
        }
        return Guided.PlainCard(items.ToArray());
    }

    private static UIElement DestinationDetails(Type2Sticker destination)
    {
        var items = new List<UIElement>
        {
            Ui.HStack(8,
                new TextBlock { Text = destination.Model, FontWeight = FontWeights.SemiBold },
                new TextBlock { Text = $"{destination.Capacity} bytes capacity", Foreground = Ui.ThemeBrush("TextFillColorSecondaryBrush"), VerticalAlignment = VerticalAlignment.Center }),
            Ui.Body(destination.Preview ?? "Empty sticker"),
        };
        if (destination.WriteRestriction is { } reason) items.Add(Guided.ErrorRow(reason));
        if (destination.HasCopyableContent && destination.Message is { } bytes) items.Add(Ui.Mono(Hex.Of(bytes)));
        return Guided.PlainCard(items.ToArray());
    }

    protected override void OnConnectionChanged()
    {
        if (!Controller.IsConnected) { _destination = null; _verified = false; }
        RenderTail();
    }
}
