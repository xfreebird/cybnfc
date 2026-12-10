using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace CybNfc.App;

/// <summary>Small builders so the panels can be assembled in code, mirroring the Linux GTK helpers.</summary>
internal static class Ui
{
    public static Brush ThemeBrush(string key, string fallback = "TextFillColorPrimaryBrush")
    {
        var res = Application.Current.Resources;
        if (res.TryGetValue(key, out var b) && b is Brush brush) return brush;
        return res.TryGetValue(fallback, out var f) && f is Brush fb ? fb : new SolidColorBrush(Microsoft.UI.Colors.Gray);
    }

    public static StackPanel VStack(double spacing = 12, params UIElement[] children)
    {
        var s = new StackPanel { Spacing = spacing };
        foreach (var c in children) s.Children.Add(c);
        return s;
    }

    public static StackPanel HStack(double spacing = 8, params UIElement[] children)
    {
        var s = new StackPanel { Orientation = Orientation.Horizontal, Spacing = spacing, VerticalAlignment = VerticalAlignment.Center };
        foreach (var c in children) s.Children.Add(c);
        return s;
    }

    public static Border Card(string? title, params UIElement[] children)
    {
        var stack = new StackPanel { Spacing = 10 };
        if (title is not null) stack.Children.Add(SectionTitle(title));
        foreach (var c in children) stack.Children.Add(c);
        return new Border
        {
            Background = ThemeBrush("CardBackgroundFillColorDefaultBrush"),
            BorderBrush = ThemeBrush("CardStrokeColorDefaultBrush"),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(16),
            Child = stack,
        };
    }

    public static TextBlock SectionTitle(string text) => new()
    {
        Text = text,
        FontSize = 16,
        FontWeight = FontWeights.SemiBold,
    };

    public static TextBlock Body(string text, bool secondary = false) => new()
    {
        Text = text,
        TextWrapping = TextWrapping.Wrap,
        Foreground = ThemeBrush(secondary ? "TextFillColorSecondaryBrush" : "TextFillColorPrimaryBrush"),
    };

    public static TextBlock Mono(string text) => new()
    {
        Text = text,
        FontFamily = new FontFamily("Consolas"),
        TextWrapping = TextWrapping.Wrap,
        IsTextSelectionEnabled = true,
        FontSize = 13,
    };

    public static Button Action(string text, RoutedEventHandler click, bool primary = false)
    {
        var b = new Button { Content = text };
        if (primary) b.Style = Application.Current.Resources["AccentButtonStyle"] as Style;
        b.Click += click;
        return b;
    }

    public static Grid Row(string label, FrameworkElement value)
    {
        var g = new Grid { ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(160) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var l = new TextBlock { Text = label, Foreground = ThemeBrush("TextFillColorSecondaryBrush"), TextWrapping = TextWrapping.Wrap };
        Grid.SetColumn(l, 0);
        Grid.SetColumn(value, 1);
        g.Children.Add(l);
        g.Children.Add(value);
        return g;
    }

    public static Grid Row(string label, string value) => Row(label, Body(value));

    public static InfoBar Status() => new()
    {
        IsOpen = false,
        IsClosable = false,
        Severity = InfoBarSeverity.Informational,
    };

    public static TextBox TextField(string placeholder, string text = "") => new()
    {
        PlaceholderText = placeholder,
        Text = text,
        AcceptsReturn = false,
    };
}

/// <summary>A sidebar panel. Builds its UI lazily and tracks controls that need an open connection.</summary>
internal abstract class PanelPage
{
    protected readonly ReaderController Controller;
    private readonly List<Control> _gated = new();
    protected ProgressRing? Busy;

    protected PanelPage(ReaderController controller) { Controller = controller; }

    public abstract string Title { get; }
    public abstract string Glyph { get; }

    /// <summary>Set by the window so a panel can send the user to another panel.</summary>
    public Action<Type>? RequestNavigate;
    protected void Navigate<T>() where T : PanelPage => RequestNavigate?.Invoke(typeof(T));

    private FrameworkElement? _root;
    public FrameworkElement Root => _root ??= Compose();
    protected abstract FrameworkElement Build();

    private FrameworkElement Compose()
    {
        var built = Build();
        var scroll = new ScrollViewer
        {
            Content = new Grid
            {
                Padding = new Thickness(24),
                Children = { new Border { MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Stretch, Child = built } },
            },
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        };
        OnConnectionChanged();
        return scroll;
    }

    /// <summary>Register a control to be enabled only while the reader is connected.</summary>
    protected T Gated<T>(T control) where T : Control
    {
        _gated.Add(control);
        return control;
    }

    /// <summary>
    /// Re-evaluate the panel against the controller state. Panels are built on first display, so
    /// this is a no-op until then (their controls do not exist yet).
    /// </summary>
    public void Refresh()
    {
        if (_root is not null) OnConnectionChanged();
    }

    /// <summary>Called once the panel is built and whenever the connection state changes afterwards.</summary>
    protected virtual void OnConnectionChanged()
    {
        foreach (var c in _gated) c.IsEnabled = Controller.IsConnected && (Busy is null || Busy.IsActive == false);
    }

    protected void SetBusy(bool busy)
    {
        if (Busy is not null) Busy.IsActive = busy;
        foreach (var c in _gated) c.IsEnabled = !busy && Controller.IsConnected;
    }

    protected static void Report(InfoBar bar, InfoBarSeverity severity, string message)
    {
        bar.Severity = severity;
        bar.Message = message;
        bar.IsOpen = true;
    }

    /// <summary>Run a reader operation under the serial gate with standard busy/error handling.</summary>
    protected async Task<bool> Run<T>(InfoBar bar, string busyMessage, Func<CybDevice, T> work, Action<T> onSuccess)
    {
        Report(bar, InfoBarSeverity.Informational, busyMessage);
        SetBusy(true);
        try { var result = await Controller.Perform(work); onSuccess(result); return true; }
        catch (Exception e) { Report(bar, InfoBarSeverity.Error, e.Message); return false; }
        finally { SetBusy(false); }
    }

    protected Task<bool> Run(InfoBar bar, string busyMessage, Action<CybDevice> work, Action onSuccess) =>
        Run(bar, busyMessage, d => { work(d); return true; }, _ => onSuccess());
}
