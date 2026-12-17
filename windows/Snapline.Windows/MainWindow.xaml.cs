using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

namespace Snapline.Windows;

public partial class MainWindow : Window, IDisposable
{
    private readonly Preferences preferences = Library.LoadSettings();
    private readonly List<Capture> captures = new();
    private readonly Dictionary<CaptureMode, Button> captureButtons = new();
    private readonly Dictionary<CaptureMode, string> shortcutStatus = new();
    private readonly bool headless;
    private readonly Forms.NotifyIcon? tray;
    private readonly Drawing.Icon? icon;
    private readonly HwndSource? source;
    private readonly HashSet<int> registered = new();
    private readonly List<Window> pins = new();
    private readonly DispatcherTimer? historyExpiry;
    private TextBox Search = null!;
    private Button copyButton = null!;
    private Button saveButton = null!;
    private Button saveSelected = null!;
    private ToggleButton inspectorToggle = null!;
    private Capture? current;
    private EditorPane? editor;
    private Window? settings;
    private Window? thumbnail;
    private Window? quickMarkup;
    private bool switching;
    private bool capturing;
    private bool exporting;
    private bool quitting;
    private int clipboardRequest;

    public MainWindow() : this(false) { }

    internal MainWindow(bool headless)
    {
        this.headless = headless;
        InitializeComponent();
        AllCapturesIcon.Content = Icons.Make("grid");
        SettingsNav.Content = Icons.Labeled("settings", "Settings", gap: 12);
        BuildHeader();
        BuildInspector();
        saveSelected = EditorPane.MakeButton("Save selected…", () => _ = SaveCurrentViewAsync(), "Save the selected captures as PNGs (Ctrl+S)");
        GalleryActions.Children.Add(saveSelected);
        ConfigureLibraryList(Sidebar);
        ConfigureLibraryList(Gallery);
        PreviewKeyDown += EditorKeyDown;
        DragOver += (_, args) =>
        {
            args.Effects = args.Data.GetDataPresent(DataFormats.FileDrop) && !draggingOut ? DragDropEffects.Copy : DragDropEffects.None;
            args.Handled = true;
        };
        Drop += (_, args) =>
        {
            if (!draggingOut && args.Data.GetData(DataFormats.FileDrop) is string[] paths) Import(paths);
        };
        Closing += (_, args) =>
        {
            if (quitting) return;
            args.Cancel = true;
            Hide();
        };

        if (!headless)
        {
            Try(() => captures.AddRange(Library.Load(preferences.Retention)));
            Try(Library.ExpireDrags);
            icon = AppIcon.Create();
            var menu = new Forms.ContextMenuStrip();
            foreach (var mode in Enum.GetValues<CaptureMode>())
                menu.Items.Add("Capture " + mode.ToString().ToLowerInvariant(), null, (_, _) => _ = CaptureAsync(mode));
            menu.Items.Add(new Forms.ToolStripSeparator());
            menu.Items.Add("Open Snapline", null, (_, _) => ShowEditor());
            menu.Items.Add("Open image…", null, (_, _) => { ShowEditor(); OpenImages(); });
            menu.Items.Add("Settings…", null, (_, _) => ShowSettings());
            menu.Items.Add(new Forms.ToolStripSeparator());
            menu.Items.Add("Quit Snapline", null, (_, _) => Quit());
            tray = new Forms.NotifyIcon { Icon = icon, Text = "Snapline", ContextMenuStrip = menu, Visible = true };
            tray.MouseClick += (_, args) => { if (args.Button == Forms.MouseButtons.Left) ShowEditor(); };
            source = HwndSource.FromHwnd(new WindowInteropHelper(this).EnsureHandle())!;
            source.AddHook(ReceiveHotkey);
            historyExpiry = new DispatcherTimer { Interval = TimeSpan.FromMinutes(1) };
            historyExpiry.Tick += (_, _) => PruneHistory();
            historyExpiry.Start();
        }
        RegisterShortcuts();
        RefreshLibrary();
        UpdateChrome();
    }

    private void BuildHeader()
    {
        var names = new Dictionary<CaptureMode, string> { [CaptureMode.Area] = "captureArea", [CaptureMode.Window] = "captureWindow", [CaptureMode.Screen] = "captureScreen" };
        foreach (var mode in Enum.GetValues<CaptureMode>())
        {
            var button = HeaderButton(names[mode], $"Capture {mode.ToString().ToLowerInvariant()}", () => _ = CaptureAsync(mode));
            captureButtons.Add(mode, button);
        }
        HeaderActions.Children.Add(new Border { Width = 14 });
        HeaderButton("openImage", "Open image (Ctrl+O)", OpenImages);
        copyButton = HeaderButton("copy", "Copy (Ctrl+C)", () => { if (current is { } item) Copy(item); });
        saveButton = HeaderButton("save", "Save PNG (Ctrl+S)", () => _ = SaveCurrentViewAsync());
        HeaderActions.Children.Add(new Border { Width = 14 });

        Search = new TextBox { Width = 216, Padding = new Thickness(34, 6, 8, 6), VerticalContentAlignment = VerticalAlignment.Center, ToolTip = "Search captures (Ctrl+F)" };
        System.Windows.Automation.AutomationProperties.SetName(Search, "Search captures");
        var magnifier = Icons.Make("search", 14);
        magnifier.HorizontalAlignment = HorizontalAlignment.Left;
        magnifier.Margin = new Thickness(12, 0, 0, 0);
        magnifier.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
        var placeholder = new TextBlock { Text = "Search", Margin = new Thickness(35, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
        placeholder.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorTertiaryBrush");
        Search.TextChanged += (_, _) =>
        {
            placeholder.Visibility = Search.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            if (Gallery is null) return;
            if (current is not null) ShowLibrary();
            RefreshLibrary();
        };
        Search.PreviewKeyDown += (_, args) =>
        {
            if (args.Key != Key.Escape || Search.Text.Length == 0) return;
            Search.Clear();
            args.Handled = true;
        };
        var field = new Grid { VerticalAlignment = VerticalAlignment.Center };
        field.Children.Add(Search);
        field.Children.Add(magnifier);
        field.Children.Add(placeholder);
        HeaderActions.Children.Add(field);
        HeaderActions.Children.Add(new Border { Width = 8 });

        inspectorToggle = new ToggleButton { Content = Icons.Make("inspector"), IsChecked = true, ToolTip = "Show or hide the inspector" };
        inspectorToggle.SetResourceReference(StyleProperty, "ToolbarToggle");
        System.Windows.Automation.AutomationProperties.SetName(inspectorToggle, "Inspector");
        inspectorToggle.Click += (_, _) => UpdateChrome();
        HeaderActions.Children.Add(inspectorToggle);
    }

    private Button HeaderButton(string icon, string tooltip, Action click)
    {
        var button = new Button { Content = Icons.Make(icon), ToolTip = tooltip, Margin = new Thickness(1, 0, 1, 0) };
        button.SetResourceReference(StyleProperty, "ToolbarButton");
        System.Windows.Automation.AutomationProperties.SetName(button, tooltip);
        button.Click += (_, _) => click();
        HeaderActions.Children.Add(button);
        return button;
    }

    public void ShowEditor()
    {
        if (quitting) return;
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    private async Task CaptureAsync(CaptureMode mode)
    {
        if (capturing || quitting || quickMarkup is not null || headless) return;
        capturing = true;
        var options = preferences.Capture[mode];
        var restoreEditor = IsVisible && WindowState != WindowState.Minimized;
        var restoreSettings = settings?.IsVisible == true;
        var target = Forms.Screen.FromPoint(Forms.Cursor.Position);
        try
        {
            thumbnail?.Close();
            settings?.Hide();
            if (IsVisible) Hide();
            await Task.Delay(TimeSpan.FromMilliseconds(Math.Max(180, options.DelaySeconds * 1000)));
            if (quitting) return;
            DesktopCapture.DwmFlush();
            var bitmap = mode == CaptureMode.Screen
                ? DesktopCapture.Read((Forms.Screen.PrimaryScreen ?? target).Bounds, options.Pointer)
                : DesktopCapture.Select(mode, options.Pointer);
            if (bitmap is null) { Report("Capture canceled"); return; }
            if (preferences.CaptureSound) System.Media.SystemSounds.Asterisk.Play();
            var item = AddCapture(bitmap, $"Capture {DateTime.Now:yyyy-MM-dd HH.mm.ss}");
            var copied = options.Copy && Copy(item);
            switch (options.Destination)
            {
                case Destination.QuickMarkup:
                    ShowQuickMarkup(item, Forms.Screen.FromPoint(Forms.Cursor.Position), options.Copy, restoreEditor, restoreSettings);
                    restoreEditor = false;
                    break;
                case Destination.Thumbnail:
                    ShowThumbnail(item, Forms.Screen.FromPoint(Forms.Cursor.Position), copied);
                    break;
                case Destination.Editor:
                    OpenCapture(item);
                    ShowEditor();
                    break;
                default:
                    if (current is null && restoreEditor) OpenCapture(item);
                    break;
            }
        }
        catch (Exception error) { Report("Capture failed: " + error.Message, true); }
        finally
        {
            capturing = false;
            if (!quitting && restoreEditor) ShowEditor();
            if (!quitting && restoreSettings && quickMarkup is null) settings?.Show();
        }
    }

    private Capture AddCapture(BitmapSource image, string name)
    {
        var item = new Capture(new CaptureRecord(Guid.NewGuid(), name, DateTimeOffset.Now, [], null), ImageFiles.Thumbnail(image), image);
        captures.Insert(0, item);
        RefreshLibrary();
        Persist(item);
        Report(preferences.Retention == Retention.UntilQuit ? "Capture ready. Kept until you quit." : "Capture ready.");
        return item;
    }

    private void Persist(Capture item)
    {
        if (preferences.Retention != Retention.UntilQuit && captures.Contains(item))
            Try(() => Library.Save(item), "Could not save capture history");
    }

    private void OpenCapture(Capture item)
    {
        Try(() =>
        {
            if (current != item || editor is null)
            {
                var pane = new EditorPane(item);
                pane.Changed += () => Persist(item);
                pane.ThumbnailUpdated += () => Persist(item);
                pane.StateChanged += UpdateChrome;
                current = item;
                editor = pane;
                EditorHost.Content = pane;
                stylePanel?.Attach(pane);
            }
            switching = true;
            Sidebar.SelectedItem = item;
            Sidebar.ScrollIntoView(item);
            switching = false;
            LibraryView.Visibility = Visibility.Collapsed;
            EditorHost.Visibility = Visibility.Visible;
            UpdateChrome();
            editor?.FocusCanvas();
        }, "Could not open capture");
    }

    // Header, inspector, status hint and button states follow the open view.
    private void UpdateChrome()
    {
        var editing = current is not null && editor is not null;
        AllCapturesNav.IsChecked = !editing;
        CaptureCount.Text = captures.Count.ToString();
        inspectorToggle.IsEnabled = editing;
        InspectorColumn.Visibility = editing && inspectorToggle.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        copyButton.IsEnabled = editing;
        var selection = Gallery.SelectedItems.Count;
        saveButton.IsEnabled = editing || selection > 0;
        saveSelected.IsEnabled = selection > 0 && !exporting;
        if (editing && current is { } item && editor is not null)
        {
            Title = $"{item.DisplayName} – Snapline";
            HeaderTitle.Text = item.DisplayName;
            var canvas = editor.CanvasSize;
            var size = $"{editor.ImageWidth} × {editor.ImageHeight}";
            if ((int)canvas.Width != editor.ImageWidth || (int)canvas.Height != editor.ImageHeight)
                size += $" ({canvas.Width:0} × {canvas.Height:0} with notes)";
            HeaderSubtitle.Text = size + (item.Record.ExportedPath is null ? "  ·  Not saved" : "  ·  Saved");
            ToolHint.Text = editor.CurrentToolInfo.StatusHint;
            saveButton.ToolTip = "Save PNG (Ctrl+S)";
        }
        else
        {
            Title = "Snapline";
            HeaderTitle.Text = "All captures";
            var shown = Gallery.Items.Count;
            var count = captures.Count == 1 ? "1 capture" : $"{captures.Count} captures";
            HeaderSubtitle.Text = (Search.Text.Length > 0 ? $"{shown} of {count}" : count) + (selection > 0 ? $"  ·  {selection} selected" : "");
            ToolHint.Text = "";
            saveButton.ToolTip = "Save selected captures (Ctrl+S)";
        }
        SyncInspector();
    }

    private void OpenGallery(object sender, RoutedEventArgs args) => ShowLibrary();
    private void ShowLibrary()
    {
        current = null;
        editor = null;
        EditorHost.Content = null;
        stylePanel?.Attach(null);
        switching = true;
        Sidebar.SelectedItem = null;
        switching = false;
        LibraryView.Visibility = Visibility.Visible;
        EditorHost.Visibility = Visibility.Collapsed;
        UpdateChrome();
    }

    private void RefreshLibrary()
    {
        switching = true;
        Sidebar.ItemsSource = captures.ToArray();
        Sidebar.SelectedItem = current;
        SidebarEmpty.Visibility = captures.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        var query = Search.Text.Trim();
        var filtered = captures.Where(item => item.Record.Name.Contains(query, StringComparison.CurrentCultureIgnoreCase)).ToArray();
        Gallery.ItemsSource = filtered;
        EmptyLibrary.Visibility = filtered.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        EmptyLibrary.Content = filtered.Length != 0 ? null : query.Length == 0 ? FirstRun() :
            Placeholder("search", "No results", $"No captures match “{query}”.");
        RetentionNote.Text = preferences.Retention switch
        {
            Retention.UntilQuit => "Captures are cleared when you quit Snapline. Save one to keep it.",
            Retention.SevenDays => "Captures are kept for 7 days. Change this in Settings › General.",
            Retention.ThirtyDays => "Captures are kept for 30 days. Change this in Settings › General.",
            _ => "Captures are kept until you delete them."
        };
        switching = false;
        UpdateChrome();
    }

    private FrameworkElement FirstRun()
    {
        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 22, 0, 0) };
        var area = EditorPane.MakeButton("Capture area", () => _ = CaptureAsync(CaptureMode.Area));
        area.SetResourceReference(StyleProperty, "AccentButtonStyle");
        area.Padding = new Thickness(16, 6, 16, 7);
        area.Margin = new Thickness(0, 0, 8, 0);
        var open = EditorPane.MakeButton("Open image…", OpenImages);
        open.Padding = new Thickness(16, 6, 16, 7);
        actions.Children.Add(area);
        actions.Children.Add(open);
        var shortcuts = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 26, 0, 0) };
        foreach (var mode in Enum.GetValues<CaptureMode>())
        {
            if (preferences.Shortcuts[mode] is not { } shortcut) continue;
            var label = new TextBlock { Text = mode.ToString(), Margin = new Thickness(14, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
            label.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
            shortcuts.Children.Add(label);
            foreach (var key in shortcut.ToString().Split('+'))
            {
                var cap = new Border { Child = new TextBlock { Text = key, FontSize = 12 }, Margin = new Thickness(0, 0, 3, 0) };
                cap.SetResourceReference(StyleProperty, "KeyCap");
                shortcuts.Children.Add(cap);
            }
        }
        return Placeholder("viewfinder", "No captures yet", "Capture part of your screen, paste an image,\nor drop a file here.", actions, shortcuts);
    }

    // The standard empty state: a large symbol, a title, a line of explanation, then whatever actions make sense.
    private static FrameworkElement Placeholder(string symbol, string title, string message, params UIElement[] extras)
    {
        var body = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(40) };
        var image = Icons.Make(symbol, 56, 0.75);
        image.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorTertiaryBrush");
        image.Margin = new Thickness(0, 0, 0, 16);
        body.Children.Add(image);
        body.Children.Add(new TextBlock { Text = title, FontSize = 20, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center,
            FontFamily = new FontFamily("Segoe UI Variable Display, Segoe UI") });
        var line = new TextBlock { Text = message, TextAlignment = TextAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 6, 0, 0), TextWrapping = TextWrapping.Wrap };
        line.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
        body.Children.Add(line);
        foreach (var extra in extras) body.Children.Add(extra);
        return body;
    }

    private void SidebarChanged(object sender, SelectionChangedEventArgs args)
    {
        if (!switching && Sidebar.SelectedItem is Capture item) OpenCapture(item);
    }

    private void GallerySelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        if (!switching) UpdateChrome();
    }

    private void GalleryOpened(object sender, MouseButtonEventArgs args)
    {
        if (ItemsControl.ContainerFromElement(Gallery, args.OriginalSource as DependencyObject) is ListBoxItem { DataContext: Capture item })
            OpenCapture(item);
    }

    private void GalleryKeyDown(object sender, KeyEventArgs args)
    {
        if (args.Key == Key.Enter && Gallery.SelectedItems.Count == 1 && Gallery.SelectedItem is Capture item)
        {
            OpenCapture(item);
            args.Handled = true;
        }
    }

    private bool draggingOut;
    private void ConfigureLibraryList(ListBox list)
    {
        Capture? origin = null;
        Point start = default;
        list.PreviewMouseLeftButtonDown += (_, args) =>
        {
            origin = (ItemsControl.ContainerFromElement(list, args.OriginalSource as DependencyObject) as ListBoxItem)?.DataContext as Capture;
            start = args.GetPosition(list);
        };
        list.PreviewMouseMove += (_, args) =>
        {
            if (args.LeftButton != MouseButtonState.Pressed || origin is null || draggingOut) return;
            var distance = args.GetPosition(list) - start;
            if (Math.Abs(distance.X) < SystemParameters.MinimumHorizontalDragDistance &&
                Math.Abs(distance.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            var selection = list.SelectedItems.Contains(origin) ? list.SelectedItems.Cast<Capture>().ToArray() : new[] { origin };
            origin = null;
            DragCaptures(list, selection);
        };
        list.PreviewKeyDown += (_, args) =>
        {
            if (args.Key == Key.F2 && list.SelectedItem is Capture item) { Rename(item); args.Handled = true; }
            else if (args.Key == Key.Delete && list.SelectedItems.Count > 0) { DeleteCaptures(list.SelectedItems.Cast<Capture>().ToArray()); args.Handled = true; }
        };
        list.ContextMenuOpening += (_, args) =>
        {
            var originItem = ItemsControl.ContainerFromElement(list, args.OriginalSource as DependencyObject) as ListBoxItem;
            if (originItem is null) { args.Handled = true; return; }
            if (!originItem.IsSelected) list.SelectedItem = originItem.DataContext;
        };
        var menu = new ContextMenu();
        void Add(string icon, string label, Action itemAction, string? gesture = null)
        {
            var row = new MenuItem { Header = label, Icon = Icons.Make(icon, 14), InputGestureText = gesture ?? "" };
            row.Click += (_, _) => itemAction();
            menu.Items.Add(row);
        }
        Add("editor", "Open", () => { if (list.SelectedItem is Capture item) OpenCapture(item); }, "Enter");
        Add("copy", "Copy", () => { if (list.SelectedItem is Capture item) Copy(item); });
        Add("save", "Save selected PNGs…", () => _ = SaveSelectedAsync(list.SelectedItems.Cast<Capture>().ToArray()));
        Add("pin", "Pin above windows", () => { if (list.SelectedItem is Capture item) Pin(item); });
        menu.Items.Add(new Separator());
        Add("text", "Rename…", () => { if (list.SelectedItem is Capture item) Rename(item); }, "F2");
        Add("trash", "Delete…", () => DeleteCaptures(list.SelectedItems.Cast<Capture>().ToArray()), "Del");
        list.ContextMenu = menu;
    }

    private void Rename(Capture item)
    {
        var dialog = new Window { Title = "Rename capture", Owner = IsVisible ? this : null, ShowInTaskbar = false, SizeToContent = SizeToContent.Height,
            Width = 400, ResizeMode = ResizeMode.NoResize, WindowStartupLocation = IsVisible ? WindowStartupLocation.CenterOwner : WindowStartupLocation.CenterScreen,
            FontFamily = FontFamily };
        var body = new StackPanel { Margin = new Thickness(24, 20, 24, 24) };
        body.Children.Add(new TextBlock { Text = "Rename capture", FontSize = 20, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 14),
            FontFamily = new FontFamily("Segoe UI Variable Display, Segoe UI") });
        var input = new TextBox { Text = item.Record.Name, MaxLength = 100 };
        System.Windows.Automation.AutomationProperties.SetName(input, "Name");
        body.Children.Add(input);
        var actions = new UniformGrid { Rows = 1, Margin = new Thickness(0, 22, 0, 0) };
        var confirm = new Button { Content = "Rename", IsDefault = true, Margin = new Thickness(0, 0, 4, 0), HorizontalAlignment = HorizontalAlignment.Stretch };
        confirm.SetResourceReference(StyleProperty, "AccentButtonStyle");
        confirm.Click += (_, _) =>
        {
            var name = input.Text.Trim();
            if (name.Length == 0) return;
            item.Rename(name);
            Persist(item);
            dialog.DialogResult = true;
        };
        var cancel = new Button { Content = "Cancel", IsCancel = true, Margin = new Thickness(4, 0, 0, 0), HorizontalAlignment = HorizontalAlignment.Stretch };
        input.TextChanged += (_, _) => confirm.IsEnabled = input.Text.Trim().Length > 0;
        actions.Children.Add(confirm);
        actions.Children.Add(cancel);
        body.Children.Add(actions);
        dialog.Content = body;
        dialog.Loaded += (_, _) => { input.Focus(); input.SelectAll(); };
        dialog.ShowDialog();
        RefreshLibrary();
    }

    private void DeleteCaptures(Capture[] items)
    {
        var what = items.Length == 1 ? $"“{items[0].DisplayName}”" : $"{items.Length} captures";
        if (items.Length == 0 || MessageBox.Show(this, $"Delete {what} from history? This can’t be undone.", "Delete from history",
                MessageBoxButton.OKCancel, MessageBoxImage.Warning) != MessageBoxResult.OK) return;
        foreach (var item in items)
            Try(() => RemoveCapture(item), "Could not delete capture");
        RefreshLibrary();
    }

    private void RemoveCapture(Capture item)
    {
        Library.Remove(item.Record.Id);
        captures.Remove(item);
        if (current == item) ShowLibrary();
        if (quickMarkup is { } markup && markup.Tag == item) markup.Close();
        if (thumbnail is { } preview && preview.Tag == item) preview.Close();
        foreach (var pin in pins.Where(pin => pin.Tag == item).ToArray()) pin.Close();
    }

    private void PruneHistory()
    {
        if (quitting || preferences.Retention == Retention.UntilQuit) return;
        var cutoff = Library.Cutoff(preferences.Retention);
        var expired = captures.Where(item => item.Record.Date < cutoff).ToArray();
        foreach (var item in expired)
            Try(() => RemoveCapture(item), "Could not expire capture history");
        if (expired.Length != 0) RefreshLibrary();
    }

    private void OpenImages()
    {
        var dialog = new OpenFileDialog { Filter = "Images|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff;*.ico|All files|*.*", Multiselect = true };
        if (dialog.ShowDialog(this) == true) Import(dialog.FileNames);
    }

    private void Import(string[] paths)
    {
        Capture? last = null;
        foreach (var path in paths)
            Try(() => last = AddCapture(ImageFiles.Load(path), Path.GetFileNameWithoutExtension(path)), $"Could not open {Path.GetFileName(path)}");
        if (last is not null) OpenCapture(last);
    }

    private BitmapSource Flatten(Capture item) => item == current && editor is not null
        ? editor.Flatten() : new MarkupRenderer(item.Original).Flatten(item.Record.Marks);

    private bool Copy(Capture item, Window? target = null)
    {
        clipboardRequest++;
        var copied = false;
        Try(() =>
        {
            var image = Flatten(item);
            using var png = new MemoryStream();
            ImageFiles.WritePng(image, png);
            png.Position = 0;
            var data = new DataObject(DataFormats.Bitmap, image);
            data.SetData("PNG", png, false);
            Clipboard.SetDataObject(data, true);
            copied = true;
            Report("Copied to clipboard as PNG", window: target);
        }, "Could not copy image", target);
        return copied;
    }

    private async Task SaveAsync(Capture item, Window? owner = null)
    {
        try
        {
            var dialog = new SaveFileDialog { Filter = "PNG image|*.png", FileName = ImageFiles.FileStem(item.Record.Name) + ".png",
                DefaultExt = ".png", AddExtension = true };
            if (dialog.ShowDialog(owner ?? this) != true) return;
            var revision = item.Record.Marks;
            var image = Flatten(item);
            Report("Saving PNG…", window: owner);
            await Task.Run(() => ImageFiles.SavePng(image, dialog.FileName));
            if (captures.Contains(item) && ReferenceEquals(revision, item.Record.Marks))
            {
                item.Exported(dialog.FileName);
                Persist(item);
                UpdateChrome();
            }
            Report($"Saved to {dialog.FileName}", window: owner);
        }
        catch (Exception error) { Report("Could not save PNG: " + error.Message, true, owner); }
    }

    private Task SaveCurrentViewAsync() => current is { } item
        ? SaveAsync(item) : SaveSelectedAsync(Gallery.SelectedItems.Cast<Capture>().ToArray());

    private async Task SaveSelectedAsync(Capture[] items)
    {
        if (exporting) return;
        if (items.Length == 0) { Report("Select one or more captures to save"); return; }
        exporting = true;
        UpdateChrome();
        var saved = 0;
        var failed = new List<string>();
        try
        {
            var dialog = new OpenFolderDialog { Title = "Choose a folder for the selected captures" };
            if (dialog.ShowDialog(this) != true) return;
            Report(items.Length == 1 ? "Saving 1 PNG…" : $"Saving {items.Length} PNGs…");
            var names = Directory.EnumerateFileSystemEntries(dialog.FolderName)
                .Select(path => Path.GetFileName(path)).ToHashSet(StringComparer.OrdinalIgnoreCase);
            foreach (var item in items)
            {
                if (quitting) return;
                try
                {
                    var revision = item.Record.Marks;
                    var name = UniqueName(ImageFiles.FileStem(item.Record.Name), names);
                    var path = Path.Combine(dialog.FolderName, name);
                    var image = Flatten(item);
                    await Task.Run(() => ImageFiles.SavePng(image, path, overwrite: false));
                    saved++;
                    if (captures.Contains(item) && ReferenceEquals(revision, item.Record.Marks))
                    {
                        item.Exported(path);
                        Persist(item);
                    }
                }
                catch (Exception error) { failed.Add($"{item.Record.Name}: {error.Message}"); }
            }
            Report(failed.Count == 0 ? (saved == 1 ? $"Saved 1 capture to {dialog.FolderName}" : $"Saved {saved} captures to {dialog.FolderName}") :
                $"Saved {saved} of {items.Length} captures. {failed[0]}", failed.Count != 0);
        }
        catch (Exception error) { Report("Could not save PNGs: " + error.Message, true); }
        finally { exporting = false; UpdateChrome(); }
    }

    private static string UniqueName(string stem, HashSet<string> names)
    {
        var name = stem + ".png";
        for (var suffix = 2; !names.Add(name); suffix++) name = $"{stem} ({suffix}).png";
        return name;
    }

    private bool DragCaptures(DependencyObject sourceElement, Capture[] items)
    {
        var directory = Path.Combine(Library.DragRoot, Guid.NewGuid().ToString());
        try
        {
            draggingOut = true;
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var files = new List<string>();
            foreach (var item in items)
            {
                var path = Path.Combine(directory, UniqueName(ImageFiles.FileStem(item.Record.Name), names));
                ImageFiles.SavePng(Flatten(item), path);
                files.Add(path);
            }
            if (DragDrop.DoDragDrop(sourceElement, new DataObject(DataFormats.FileDrop, files.ToArray()), DragDropEffects.Copy) != DragDropEffects.None)
                return true;
        }
        catch (Exception error) { Report("Could not drag capture: " + error.Message, true); }
        finally { draggingOut = false; }
        Try(() => { if (Directory.Exists(directory)) Directory.Delete(directory, true); });
        return false;
    }

    private async Task CopyTextAsync(Capture item)
    {
        var request = ++clipboardRequest;
        try
        {
            var executable = preferences.OcrExecutable;
            if (!File.Exists(executable)) { Report("To copy text, choose a Tesseract executable in Settings › General"); return; }
            Report("Recognizing text…");
            var image = Flatten(item);
            var text = await LocalOcr.ReadAsync(image, executable, preferences.OcrLanguage);
            if (request != clipboardRequest || quitting) return;
            if (string.IsNullOrWhiteSpace(text)) { Report("No text found"); return; }
            Clipboard.SetText(text.Trim());
            Report("Recognized text copied");
        }
        catch (Exception error) { if (request == clipboardRequest) Report("Could not copy text: " + error.Message, true); }
    }

    private void RevealExport()
    {
        if (current?.Record.ExportedPath is not { } path || !File.Exists(path)) { Report("Save a PNG to show it in File Explorer"); return; }
        Try(() => Process.Start(new ProcessStartInfo("explorer.exe") { ArgumentList = { "/select," + path } }));
    }

    private void Pin(Capture item)
    {
        Try(() =>
        {
            var pixels = Flatten(item);
            var dpi = VisualTreeHelper.GetDpi(this);
            var width = pixels.PixelWidth / dpi.DpiScaleX;
            var height = pixels.PixelHeight / dpi.DpiScaleY;
            var fit = Math.Min(1, Math.Min(720 / width, 560 / height));
            var image = new Image { Source = pixels, Stretch = Stretch.Uniform };
            RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
            var window = new Window { Title = $"{item.DisplayName} – Pinned", Tag = item, Topmost = true, ShowInTaskbar = false, Content = image,
                SizeToContent = SizeToContent.WidthAndHeight, MinWidth = 120, MinHeight = 80, WindowStartupLocation = WindowStartupLocation.CenterScreen,
                Icon = Icon, FontFamily = FontFamily };
            image.Width = width * fit;
            image.Height = height * fit;
            window.ContentRendered += (_, _) =>
            {
                // Let the pin resize freely once it has opened at the capture's own size.
                window.SizeToContent = SizeToContent.Manual;
                image.Width = double.NaN;
                image.Height = double.NaN;
            };
            window.PreviewKeyDown += (_, args) => { if (args.Key == Key.Escape) window.Close(); };
            window.Closed += (_, _) => pins.Remove(window);
            window.Show();
            pins.Add(window);
            Report("Pinned above other windows");
        }, "Could not pin capture");
    }

    private void EditorKeyDown(object sender, KeyEventArgs args)
    {
        if (Keyboard.Modifiers.HasFlag(ModifierKeys.Control))
        {
            if (args.Key == Key.O) { OpenImages(); args.Handled = true; return; }
            if (args.Key == Key.F) { Search.Focus(); Search.SelectAll(); args.Handled = true; return; }
            if (args.Key == Key.OemComma) { ShowSettings(); args.Handled = true; return; }
            if (args.OriginalSource is TextBox) return;
            if (args.Key == Key.V)
            {
                Try(() =>
                {
                    if (Clipboard.GetImage() is not { } image) { Report("The clipboard has no image"); return; }
                    if (image.CanFreeze) image.Freeze();
                    OpenCapture(AddCapture(image, $"Capture {DateTime.Now:yyyy-MM-dd HH.mm.ss}"));
                }, "Could not paste image");
                args.Handled = true;
                return;
            }
            if (args.Key == Key.C && current is { } copy) { Copy(copy); args.Handled = true; return; }
            if (args.Key == Key.S) { _ = SaveCurrentViewAsync(); args.Handled = true; return; }
            if (args.Key == Key.A && current is null && args.OriginalSource is not TextBox) { Gallery.SelectAll(); Gallery.Focus(); args.Handled = true; return; }
        }
        if (editor?.HandleKey(args) == true) args.Handled = true;
    }

    private void OpenSettings(object sender, RoutedEventArgs args) => ShowSettings();
    private void Quit()
    {
        quitting = true;
        Application.Current.Shutdown();
    }

    public void Dispose()
    {
        historyExpiry?.Stop();
        if (source is { IsDisposed: false })
            foreach (var id in registered) UnregisterHotKey(source.Handle, id);
        registered.Clear();
        if (tray is not null)
        {
            tray.Visible = false;
            tray.ContextMenuStrip?.Dispose();
            tray.Dispose();
        }
        icon?.Dispose();
    }

    private void RegisterShortcuts()
    {
        if (quitting) return;
        if (source is { IsDisposed: false })
            foreach (var id in registered) UnregisterHotKey(source.Handle, id);
        registered.Clear();
        foreach (var mode in Enum.GetValues<CaptureMode>())
        {
            var id = 100 + (int)mode;
            var shortcut = preferences.Shortcuts[mode];
            var status = "No shortcut";
            if (shortcut is not null)
            {
                if (source is null) status = shortcut.ToString();
                else if (!source.IsDisposed && RegisterHotKey(source.Handle, id, shortcut.Modifiers | 0x4000, shortcut.Key))
                {
                    registered.Add(id);
                    status = shortcut.ToString();
                }
                else status = $"{shortcut} is unavailable";
            }
            shortcutStatus[mode] = status;
            captureButtons[mode].ToolTip = $"Capture {mode.ToString().ToLowerInvariant()} ({status})";
        }
    }

    private IntPtr ReceiveHotkey(IntPtr hwnd, int message, IntPtr wparam, IntPtr lparam, ref bool handled)
    {
        if (message == 0x0312 && registered.Contains(wparam.ToInt32()))
        {
            _ = CaptureAsync((CaptureMode)(wparam.ToInt32() - 100));
            handled = true;
        }
        return IntPtr.Zero;
    }

    private void Try(Action action, string? operation = null, Window? window = null)
    {
        try { action(); }
        catch (Exception error) { Report(operation is null ? error.Message : $"{operation}: {error.Message}", true, window); }
    }

    private void Report(string message, bool error = false, Window? window = null)
    {
        Status.Text = message;
        if (window?.IsVisible == true && error) MessageBox.Show(window, message, "Snapline", MessageBoxButton.OK, MessageBoxImage.Warning);
        else if (!IsVisible && error && !quitting && tray is not null)
            tray.ShowBalloonTip(4500, "Snapline", message, Forms.ToolTipIcon.Error);
    }

    [DllImport("user32.dll")] private static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr hwnd, int id);
}
