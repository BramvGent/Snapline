using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using Microsoft.Win32;

namespace Snapline.Windows;

// Settings: a window of its own with the categories across the top. Each category is a grouped form, as in Windows Settings.
public partial class MainWindow
{
    private static readonly string[] DestinationLabels = ["Quick markup", "Thumbnail", "Open editor", "Keep working"];
    private static readonly string[] DelayLabels = ["Off", "3 seconds", "5 seconds", "10 seconds"];

    private void ShowSettings() => ShowSettings(null);

    private void ShowSettings(string? tab)
    {
        if (settings is { } existing) { existing.Show(); existing.Activate(); return; }
        var window = BuildSettings(tab);
        window.Closed += (_, _) => { settings = null; RegisterShortcuts(); };
        settings = window;
        window.Show();
    }

    private Window BuildSettings(string? initialTab)
    {
        var window = new Window
        {
            Title = "Snapline Settings", Width = 660, Height = 720, MinWidth = 560, MinHeight = 420, FontFamily = FontFamily,
            ShowInTaskbar = !IsVisible, WindowStartupLocation = IsVisible ? WindowStartupLocation.CenterOwner : WindowStartupLocation.CenterScreen
        };
        if (IsVisible) window.Owner = this;
        var root = new DockPanel();
        root.SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty, "TextFillColorPrimaryBrush");
        window.Content = root;

        var tabs = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 10, 0, 6) };
        DockPanel.SetDock(tabs, Dock.Top);
        root.Children.Add(tabs);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        var actionBar = new Border { Child = actions, Padding = new Thickness(24, 14, 24, 14), BorderThickness = new Thickness(0, 1, 0, 0) };
        actionBar.SetResourceReference(Border.BorderBrushProperty, "DividerStrokeColorDefaultBrush");
        DockPanel.SetDock(actionBar, Dock.Bottom);
        root.Children.Add(actionBar);
        var body = new ContentControl { Focusable = false };
        root.Children.Add(new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });

        var pages = new Dictionary<string, StackPanel>();
        StackPanel Page(string name, string icon)
        {
            var page = new StackPanel { Margin = new Thickness(28, 0, 28, 28), MaxWidth = 720 };
            pages[name] = page;
            var label = new StackPanel();
            var symbol = Icons.Make(icon, 20);
            symbol.Margin = new Thickness(0, 0, 0, 5);
            label.Children.Add(symbol);
            label.Children.Add(new TextBlock { Text = name, FontSize = 12, HorizontalAlignment = HorizontalAlignment.Center });
            var tab = new RadioButton { Content = label, GroupName = "settings-tab" };
            tab.SetResourceReference(StyleProperty, "SettingsTab");
            System.Windows.Automation.AutomationProperties.SetName(tab, name);
            tab.Checked += (_, _) => { body.Content = page; window.Title = $"{name} – Snapline Settings"; };
            tabs.Children.Add(tab);
            return page;
        }

        // General
        var general = Page("General", "settings");
        var historyCard = Group(general, "History");
        var retention = Choices(["Until quit", "7 days", "30 days", "Forever"], (int)preferences.Retention);
        Row(historyCard, "Keep captures", retention);
        Row(historyCard, "Delete every capture in history", EditorPane.MakeButton("Clear history…", () => ClearHistory(window)));
        Footnote(general, @"History is stored in %LOCALAPPDATA%\Snapline\History and stays on this PC.");
        var startupCard = Group(general, "Startup");
        var login = Switch(LoginItem.Enabled);
        Row(startupCard, "Open Snapline at sign-in", login, "Starts in the notification area, ready for the capture shortcuts.");
        var ocrCard = Group(general, "Text recognition");
        var ocrPath = preferences.OcrExecutable;
        var executable = new TextBlock { TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 200,
            VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0), FontSize = 12 };
        executable.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
        var ocrButtons = new StackPanel { Orientation = Orientation.Horizontal };
        ocrButtons.Children.Add(executable);
        Button? remove = null;
        void ShowExecutable()
        {
            executable.Text = ocrPath.Length == 0 ? "Not chosen" : Path.GetFileName(Path.GetDirectoryName(ocrPath)) is { Length: > 0 } folder ? Path.Combine(folder, Path.GetFileName(ocrPath)) : ocrPath;
            executable.ToolTip = ocrPath.Length == 0 ? null : ocrPath;
            if (remove is not null) remove.IsEnabled = ocrPath.Length > 0;
        }
        ocrButtons.Children.Add(EditorPane.MakeButton("Choose…", () =>
        {
            var dialog = new OpenFileDialog { Filter = "Tesseract|tesseract.exe", CheckFileExists = true, Title = "Choose tesseract.exe" };
            if (dialog.ShowDialog(window) == true) { ocrPath = dialog.FileName; ShowExecutable(); }
        }));
        remove = EditorPane.MakeButton("Remove", () => { ocrPath = ""; ShowExecutable(); });
        ocrButtons.Children.Add(remove);
        ShowExecutable();
        Row(ocrCard, "Tesseract", ocrButtons, "Used by Copy Text in the inspector.");
        var language = new TextBox { Text = preferences.OcrLanguage, MaxLength = 100, Width = 160 };
        Row(ocrCard, "Languages", language, "Installed language codes, such as eng or eng+nld.");
        Footnote(general, "Tesseract is installed separately. Snapline sends it the flattened image through a local process pipe; nothing leaves this PC.");

        // Capture
        var captureTab = Page("Capture", "camera");
        var drafts = Enum.GetValues<CaptureMode>().ToDictionary(mode => mode, mode => preferences.Capture[mode]);
        var modeCard = Group(captureTab, "Capture mode");
        var editing = CaptureMode.Area;
        var syncing = false;
        var destination = Choices(DestinationLabels, 0);
        var delay = Choices(DelayLabels, 0);
        var copy = Switch(false);
        var pointer = Switch(false);
        var modeNote = Footnote(captureTab, "");
        void LoadMode()
        {
            syncing = true;
            var option = drafts[editing];
            destination.SelectedIndex = (int)option.Destination;
            delay.SelectedIndex = Math.Max(0, Array.IndexOf(Delays, option.DelaySeconds));
            copy.IsChecked = option.Copy;
            pointer.IsChecked = option.Pointer;
            modeNote.Text = editing switch
            {
                CaptureMode.Area => "Drag to select an area. Escape cancels without changing the clipboard. The original is copied; copy again after marking it up to include annotations.",
                CaptureMode.Window => "Click a window to capture it. Snapline captures the window's visible pixels, including anything that overlaps it.",
                _ => "Captures the primary display."
            };
            syncing = false;
        }
        void StoreMode()
        {
            if (syncing) return;
            drafts[editing] = new CaptureOptions((Destination)destination.SelectedIndex, copy.IsChecked == true, pointer.IsChecked == true,
                Delays[Math.Max(0, delay.SelectedIndex)]);
        }
        destination.SelectionChanged += (_, _) => StoreMode();
        delay.SelectionChanged += (_, _) => StoreMode();
        copy.Click += (_, _) => StoreMode();
        pointer.Click += (_, _) => StoreMode();
        var modes = new UniformGrid { Rows = 1 };
        foreach (var mode in Enum.GetValues<CaptureMode>())
        {
            var segment = new RadioButton { Content = mode.ToString(), GroupName = "settings-mode", IsChecked = mode == editing };
            segment.SetResourceReference(StyleProperty, "Segment");
            segment.Checked += (_, _) => { editing = mode; LoadMode(); };
            modes.Children.Add(segment);
        }
        var segments = new Border { Child = modes, Margin = new Thickness(16, 14, 16, 8) };
        segments.SetResourceReference(StyleProperty, "SegmentGroup");
        modeCard.Children.Add(segments);
        Row(modeCard, "After capture", destination);
        Row(modeCard, "Timer", delay);
        Row(modeCard, "Copy to clipboard", copy);
        Row(modeCard, "Include pointer", pointer);
        LoadMode();

        string[] corners = ["Bottom right", "Bottom left", "Top right", "Top left"];
        int[] widths = [224, 280, 360];
        int[] durations = [4, 8, 15, 0];
        var thumbCard = Group(captureTab, "Floating thumbnail");
        var corner = Choices(corners, Math.Max(0, Array.IndexOf(corners, preferences.ThumbnailCorner)));
        var duration = Choices(["4 seconds", "8 seconds", "15 seconds", "Until dismissed"], Math.Max(0, Array.IndexOf(durations, preferences.ThumbnailSeconds)));
        var size = Choices(["Small", "Medium", "Large"], Math.Max(0, Array.IndexOf(widths, preferences.ThumbnailWidth)));
        var sound = Switch(preferences.CaptureSound);
        Row(thumbCard, "Position", corner);
        Row(thumbCard, "Dismiss after", duration);
        Row(thumbCard, "Size", size);
        Row(thumbCard, "Play capture sound", sound);
        Footnote(captureTab, "Applies to every capture mode.");
        var resetCard = Group(captureTab, null);
        Row(resetCard, "Restore the default capture settings", EditorPane.MakeButton("Reset capture settings", () =>
        {
            foreach (var (mode, defaults) in Preferences.DefaultCapture()) drafts[mode] = defaults;
            LoadMode();
            var fresh = new Preferences();
            corner.SelectedIndex = Array.IndexOf(corners, fresh.ThumbnailCorner);
            duration.SelectedIndex = Array.IndexOf(durations, fresh.ThumbnailSeconds);
            size.SelectedIndex = Array.IndexOf(widths, fresh.ThumbnailWidth);
            sound.IsChecked = fresh.CaptureSound;
        }));

        // Shortcuts
        var shortcuts = Page("Shortcuts", "keyboard");
        var shortcutCard = Group(shortcuts, "Global shortcuts");
        var draftShortcuts = new Dictionary<CaptureMode, Shortcut?>(preferences.Shortcuts);
        var fields = new Dictionary<CaptureMode, TextBox>();
        CaptureMode? recording = null;
        void SuspendShortcuts()
        {
            if (source is { IsDisposed: false })
                foreach (var id in registered) UnregisterHotKey(source.Handle, id);
            registered.Clear();
        }
        foreach (var mode in Enum.GetValues<CaptureMode>())
        {
            var input = new TextBox { Text = shortcutStatus[mode] };
            input.SetResourceReference(StyleProperty, "ShortcutField");
            System.Windows.Automation.AutomationProperties.SetName(input, $"Capture {mode.ToString().ToLowerInvariant()} shortcut");
            fields.Add(mode, input);
            var saved = input.Text;
            input.GotKeyboardFocus += (_, _) => { recording = mode; saved = input.Text; input.Text = "Type a shortcut"; SuspendShortcuts(); };
            input.LostKeyboardFocus += (_, _) =>
            {
                if (input.Text == "Type a shortcut") input.Text = saved;
                if (recording != mode) return;
                recording = null;
                RegisterShortcuts();
            };
            input.PreviewKeyDown += (_, args) =>
            {
                var key = args.Key == Key.System ? args.SystemKey : args.Key;
                var modifiers = Keyboard.Modifiers;
                if (key == Key.Tab || (key == Key.F4 && modifiers.HasFlag(ModifierKeys.Alt))) return;
                args.Handled = true;
                if (key == Key.Escape) { input.Text = saved; Keyboard.ClearFocus(); return; }
                if (key is Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or
                    Key.LeftShift or Key.RightShift or Key.LWin or Key.RWin) return;
                if ((key is Key.Delete or Key.Back) && modifiers == ModifierKeys.None)
                {
                    draftShortcuts[mode] = null;
                    input.Text = saved = "No shortcut";
                    return;
                }
                if ((modifiers & (ModifierKeys.Control | ModifierKeys.Alt | ModifierKeys.Windows)) == 0) return;
                var candidate = new Shortcut((uint)modifiers, (uint)KeyInterop.VirtualKeyFromKey(key));
                if (candidate.Key == 0) return;
                if (draftShortcuts.Any(value => value.Key != mode && value.Value == candidate))
                {
                    input.Text = $"{candidate} is in use";
                    return;
                }
                var id = 200 + (int)mode;
                if (source is { IsDisposed: false } && !RegisterHotKey(source.Handle, id, candidate.Modifiers | 0x4000, candidate.Key))
                {
                    input.Text = $"{candidate} is unavailable";
                    return;
                }
                if (source is { IsDisposed: false }) UnregisterHotKey(source.Handle, id);
                draftShortcuts[mode] = candidate;
                input.Text = saved = candidate.ToString();
            };
            Row(shortcutCard, $"Capture {mode.ToString().ToLowerInvariant()}", input);
        }
        Footnote(shortcuts, "Click a shortcut and press a new key combination that includes Ctrl, Alt or Win. Delete or Backspace clears it. Shortcuts work while Snapline is in the notification area.");
        var restoreCard = Group(shortcuts, null);
        Row(restoreCard, "Use Ctrl+Shift+4, 5 and 3 again", EditorPane.MakeButton("Restore defaults", () =>
        {
            foreach (var (mode, shortcut) in Preferences.DefaultShortcuts())
            {
                draftShortcuts[mode] = shortcut;
                fields[mode].Text = shortcut?.ToString() ?? "No shortcut";
            }
        }));

        var cancel = new Button { Content = "Cancel", IsCancel = true, MinWidth = 110, Margin = new Thickness(0, 0, 8, 0) };
        cancel.Click += (_, _) => window.Close();
        actions.Children.Add(cancel);
        var apply = new Button { Content = "Save", IsDefault = true, MinWidth = 110 };
        apply.SetResourceReference(StyleProperty, "AccentButtonStyle");
        apply.Click += (_, _) =>
        {
            var nextRetention = (Retention)retention.SelectedIndex;
            var clear = nextRetention == Retention.UntilQuit && preferences.Retention != Retention.UntilQuit;
            if (clear && MessageBox.Show(window, "Switching to Until quit clears capture history. Continue?", "Snapline",
                MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK) return;
            Try(() =>
            {
                if (clear) ClearHistoryData();
                if (LoginItem.Enabled != (login.IsChecked == true)) LoginItem.Enabled = login.IsChecked == true;
                var updated = new Preferences
                {
                    Retention = nextRetention, CaptureSound = sound.IsChecked == true,
                    ThumbnailCorner = corners[corner.SelectedIndex], ThumbnailWidth = widths[size.SelectedIndex],
                    ThumbnailSeconds = durations[duration.SelectedIndex], OcrExecutable = ocrPath,
                    OcrLanguage = string.IsNullOrWhiteSpace(language.Text) ? "eng" : language.Text.Trim(),
                    Shortcuts = draftShortcuts, Capture = new Dictionary<CaptureMode, CaptureOptions>(drafts)
                };
                Library.SaveSettings(updated);
                var previousRetention = preferences.Retention;
                preferences.Retention = updated.Retention;
                preferences.CaptureSound = updated.CaptureSound;
                preferences.ThumbnailCorner = updated.ThumbnailCorner;
                preferences.ThumbnailWidth = updated.ThumbnailWidth;
                preferences.ThumbnailSeconds = updated.ThumbnailSeconds;
                preferences.OcrExecutable = updated.OcrExecutable;
                preferences.OcrLanguage = updated.OcrLanguage;
                preferences.Capture = updated.Capture;
                preferences.Shortcuts = updated.Shortcuts;
                PruneHistory();
                if (previousRetention == Retention.UntilQuit && updated.Retention != Retention.UntilQuit)
                    foreach (var item in captures) Persist(item);
                SyncTimer();
                RefreshLibrary();
                Report("Settings saved");
                window.Close();
            }, "Could not save settings", window);
        };
        actions.Children.Add(apply);

        var start = tabs.Children.OfType<RadioButton>().FirstOrDefault(tab =>
            string.Equals(System.Windows.Automation.AutomationProperties.GetName(tab), initialTab, StringComparison.OrdinalIgnoreCase));
        (start ?? (RadioButton)tabs.Children[0]).IsChecked = true;
        return window;
    }

    private void ClearHistory(Window owner)
    {
        if (MessageBox.Show(owner, "Delete every capture in history? This can’t be undone.", "Clear history",
                MessageBoxButton.OKCancel, MessageBoxImage.Warning) == MessageBoxResult.OK)
            Try(ClearHistoryData, "Could not clear history", owner);
    }

    private void ClearHistoryData()
    {
        Library.Clear();
        captures.Clear();
        quickMarkup?.Close();
        thumbnail?.Close();
        foreach (var pin in pins.ToArray()) pin.Close();
        ShowLibrary();
        RefreshLibrary();
    }

    private static ComboBox Choices(string[] labels, int selected) =>
        new() { ItemsSource = labels, SelectedIndex = Math.Clamp(selected, 0, labels.Length - 1), MinWidth = 180 };

    private static CheckBox Switch(bool on)
    {
        var toggle = new CheckBox { IsChecked = on, VerticalAlignment = VerticalAlignment.Center };
        toggle.SetResourceReference(StyleProperty, "Switch");
        return toggle;
    }

    // A titled card; rows go inside it, separated by hairlines.
    private static StackPanel Group(Panel page, string? title)
    {
        if (title is not null)
        {
            var heading = new TextBlock { Text = title };
            heading.SetResourceReference(StyleProperty, "GroupTitle");
            page.Children.Add(heading);
        }
        var rows = new StackPanel();
        var card = new Border { Child = rows, Margin = new Thickness(0, title is null ? 18 : 0, 0, 0) };
        card.SetResourceReference(StyleProperty, "Card");
        page.Children.Add(card);
        return rows;
    }

    private static void Row(Panel card, string text, FrameworkElement control, string? description = null)
    {
        var row = new Grid { MinHeight = 54 };
        row.ColumnDefinitions.Add(new ColumnDefinition());
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var labels = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(16, 10, 16, 10) };
        labels.Children.Add(new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap });
        if (description is not null)
        {
            var detail = new TextBlock { Text = description, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 2, 0, 0) };
            detail.SetResourceReference(StyleProperty, "CaptionText");
            detail.TextWrapping = TextWrapping.Wrap;
            labels.Children.Add(detail);
        }
        row.Children.Add(labels);
        control.VerticalAlignment = VerticalAlignment.Center;
        control.Margin = new Thickness(0, 8, 16, 8);
        Grid.SetColumn(control, 1);
        row.Children.Add(control);
        System.Windows.Automation.AutomationProperties.SetName(control, System.Windows.Automation.AutomationProperties.GetName(control) is { Length: > 0 } name ? name : text);
        if (card.Children.Count > 0 && card.Children[^1] is not Border { Child: UniformGrid })
        {
            var line = new Border { Height = 1 };
            line.SetResourceReference(Border.BackgroundProperty, "DividerStrokeColorDefaultBrush");
            card.Children.Add(line);
        }
        card.Children.Add(row);
    }

    private static TextBlock Footnote(Panel page, string text)
    {
        var note = new TextBlock { Text = text };
        note.SetResourceReference(StyleProperty, "Footnote");
        page.Children.Add(note);
        return note;
    }
}
