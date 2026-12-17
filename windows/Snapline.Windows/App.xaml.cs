using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;

namespace Snapline.Windows;

public partial class App : Application
{
    private Mutex? instance;
    private bool ownsInstance;
    private EventWaitHandle? showRequest;
    private RegisteredWaitHandle? showWait;
    private MainWindow? editor;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        Resources.MergedDictionaries.Add(new ResourceDictionary { Source = new Uri("/Snapline;component/Theme.xaml", UriKind.Relative) });

        if (Value(e.Args, "--make-icon") is { } iconPath)
        {
            AppIcon.WriteIco(iconPath);
            Shutdown();
            return;
        }
        if (Value(e.Args, "--screenshot") is { } shotPath)
        {
            try
            {
                Library.Ephemeral = true;
#pragma warning disable WPF0001
                if (Array.IndexOf(e.Args, "--dark") >= 0) ThemeMode = ThemeMode.Dark;
                else if (Array.IndexOf(e.Args, "--light") >= 0) ThemeMode = ThemeMode.Light;
#pragma warning restore WPF0001
                new MainWindow(headless: true).Screenshot(Value(e.Args, "--view") ?? "editor", shotPath, Value(e.Args, "--tab"));
            }
            catch (Exception error) { File.WriteAllText(shotPath + ".error.txt", error.ToString()); }
            Shutdown();
            return;
        }

        // Opening Snapline again brings the running copy forward, like reopening the app on macOS.
        showRequest = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\Snapline.Windows.Show");
        instance = new Mutex(true, @"Local\Snapline.Windows", out ownsInstance);
        if (!ownsInstance)
        {
            if (Array.IndexOf(e.Args, "--tray") < 0)
            {
                // This launch has the foreground; let the running copy take it.
                AllowSetForegroundWindow(-1);
                showRequest.Set();
            }
            Shutdown();
            return;
        }

        LoginItem.Repair();
        editor = new MainWindow();
        MainWindow = editor;
        showWait = ThreadPool.RegisterWaitForSingleObject(showRequest,
            (_, _) => Dispatcher.BeginInvoke(() => editor?.ShowEditor()), null, Timeout.Infinite, false);
        if (Array.IndexOf(e.Args, "--tray") < 0)
            editor.ShowEditor();
    }

    [DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(int processId);

    private static string? Value(string[] args, string name)
    {
        var index = Array.IndexOf(args, name);
        return index >= 0 && index + 1 < args.Length ? args[index + 1] : null;
    }

    protected override void OnExit(ExitEventArgs e)
    {
        showWait?.Unregister(null);
        showRequest?.Dispose();
        editor?.Dispose();
        if (ownsInstance)
            instance?.ReleaseMutex();
        instance?.Dispose();
        base.OnExit(e);
    }
}
