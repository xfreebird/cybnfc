using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace CybNfc.App;

public sealed class MainWindow : Window
{
    private readonly ReaderController _controller;
    private readonly List<PanelPage> _pages;
    private readonly NavigationView _nav = new();
    private readonly Grid _host = new();
    private readonly TextBlock _status = new() { VerticalAlignment = VerticalAlignment.Center, FontWeight = FontWeights.SemiBold };
    private readonly TextBlock _detail = new() { VerticalAlignment = VerticalAlignment.Center, Foreground = Ui.ThemeBrush("TextFillColorSecondaryBrush") };
    private readonly Button _connect = new() { Content = "Connect" };
    private readonly Ellipse _dot = new() { Width = 10, Height = 10 };

    /// <summary>Native handle, needed to anchor file pickers in an unpackaged app.</summary>
    public static nint Hwnd { get; private set; }

    public MainWindow()
    {
        Title = "CybNFC";
        Hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        ApplyInitialSize(1120, 780);
        _controller = new ReaderController(DispatcherQueue);
        // Same order as the macOS and Linux apps: guided workflows first, tools after.
        _pages = new()
        {
            new TagDetectionPage(_controller),
            new DoorFobPage(_controller),
            new StickerClonePage(_controller),
            new StickerWritePage(_controller),
            new DevicePage(_controller),
            new MifarePage(_controller),
            new LFPage(_controller),
            new KeyRecoveryPage(_controller),
            new RawConsolePage(_controller),
        };

        BuildNavigation();
        _controller.Changed += OnControllerChanged;
        _connect.Click += async (_, _) =>
        {
            if (_controller.IsConnected) await _controller.Disconnect();
            else await _controller.Connect();
        };

        Content = BuildRoot();
        OnControllerChanged();
        _ = _controller.ConnectOnLaunch();
    }

    /// <summary>Size the window in effective pixels, clamped to the display's work area.</summary>
    private void ApplyInitialSize(int width, int height)
    {
        double scale = GetDpiForWindow(Hwnd) / 96.0;
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Primary).WorkArea;
        int w = Math.Min((int)(width * scale), area.Width);
        int h = Math.Min((int)(height * scale), area.Height);
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h));
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(nint hwnd);

    private void BuildNavigation()
    {
        _nav.PaneDisplayMode = NavigationViewPaneDisplayMode.Left;
        _nav.IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed;
        _nav.IsSettingsVisible = false;
        _nav.PaneTitle = "CybNFC";
        _nav.OpenPaneLength = 240;

        foreach (var page in _pages)
        {
            page.RequestNavigate = NavigateTo;
            _nav.MenuItems.Add(new NavigationViewItem
            {
                Content = page.Title,
                Icon = new FontIcon { Glyph = page.Glyph },
                Tag = page,
            });
        }

        _nav.Content = _host;
        _nav.SelectionChanged += (_, args) =>
        {
            if (args.SelectedItem is NavigationViewItem { Tag: PanelPage page })
                ShowPage(page);
        };
        _nav.SelectedItem = _nav.MenuItems[0];
        ShowPage(_pages[0]);
    }

    private void NavigateTo(Type pageType)
    {
        foreach (var item in _nav.MenuItems.OfType<NavigationViewItem>())
            if (item.Tag is PanelPage p && p.GetType() == pageType) { _nav.SelectedItem = item; break; }
    }

    private void ShowPage(PanelPage page)
    {
        _host.Children.Clear();
        var root = page.Root;
        if (root.Parent is Panel parent) parent.Children.Remove(root);
        _host.Children.Add(root);
        page.Refresh();
    }

    private FrameworkElement BuildRoot()
    {
        var bar = new Border
        {
            Background = Ui.ThemeBrush("LayerFillColorDefaultBrush", "CardBackgroundFillColorDefaultBrush"),
            BorderBrush = Ui.ThemeBrush("CardStrokeColorDefaultBrush"),
            BorderThickness = new Thickness(0, 0, 0, 1),
            Padding = new Thickness(16, 10, 16, 10),
        };
        var left = Ui.HStack(10, _dot, Ui.VStack(0, _status, _detail));
        var layout = new Grid();
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(left, 0);
        Grid.SetColumn(_connect, 1);
        layout.Children.Add(left);
        layout.Children.Add(_connect);
        bar.Child = layout;

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(bar, 0);
        Grid.SetRow(_nav, 1);
        root.Children.Add(bar);
        root.Children.Add(_nav);
        return root;
    }

    private void OnControllerChanged()
    {
        bool connected = _controller.IsConnected;
        _status.Text = connected ? "Reader connected" : "Reader disconnected";
        _detail.Text = connected
            ? (_controller.Version is { } v ? $"{v.Model} · {v.Family}" : "")
            : (_controller.LastConnectError ?? "Plug in the NFC-X reader and press Connect.");
        _connect.Content = connected ? "Disconnect" : "Connect";
        _dot.Fill = new SolidColorBrush(connected ? Microsoft.UI.Colors.SeaGreen : Microsoft.UI.Colors.Gray);
        foreach (var page in _pages) page.Refresh();
    }
}
