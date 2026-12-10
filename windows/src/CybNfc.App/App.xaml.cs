using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace CybNfc.App;

public partial class App : Application
{
    private Window? _window;

    public App()
    {
        InitializeComponent();
        // WinUI swallows exceptions thrown from event handlers; record them so a failure is diagnosable.
        UnhandledException += (_, e) => CrashLog.Write(e.Exception);
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        try
        {
            _window = new MainWindow();
        }
        catch (Exception e)
        {
            // An exception escaping OnLaunched leaves a process with no window. Show what went wrong instead.
            CrashLog.Write(e);
            _window = new Window
            {
                Title = "CybNFC",
                Content = new ScrollViewer
                {
                    Padding = new Thickness(24),
                    Content = new TextBlock
                    {
                        Text = $"CybNFC could not start.\n\n{e}\n\nDetails were saved to {CrashLog.Path}.",
                        TextWrapping = TextWrapping.Wrap,
                        IsTextSelectionEnabled = true,
                    },
                },
            };
        }
        _window.Activate();
    }
}

/// <summary>Appends unexpected failures to %LOCALAPPDATA%\CybNFC\cybnfc.log.</summary>
internal static class CrashLog
{
    public static string Path { get; } = System.IO.Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CybNFC", "cybnfc.log");

    public static void Write(Exception exception)
    {
        try
        {
            Directory.CreateDirectory(System.IO.Path.GetDirectoryName(Path)!);
            File.AppendAllText(Path, $"{DateTimeOffset.Now:O}  {exception}{Environment.NewLine}");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            // Logging is best effort; never let it mask the original failure.
        }
    }
}
