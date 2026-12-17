using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace Snapline.Windows;

#pragma warning disable WPF0001 // Window.ThemeMode keeps these panels dark, like the system's own screenshot controls.

public partial class MainWindow
{
    // Shown right after an area or window capture: the capture in front of the blurred, dimmed screen,
    // with the tool dock and the ways out beneath it.
    private void ShowQuickMarkup(Capture item, Forms.Screen screen, bool autoCopy, bool restoreEditor, bool restoreSettings)
    {
        BitmapSource? backdrop = null;
        try { backdrop = DesktopCapture.Read(screen.Bounds, false); } catch (Exception) { }
        var openingMarks = item.Record.Marks;
        var copied = false;
        var (window, pane) = BuildQuickMarkup(item, backdrop, autoCopy, () => copied = true);
        window.Closed += (_, _) =>
        {
            quickMarkup = null;
            if (quitting) return;
            if (!copied && autoCopy && captures.Contains(item) && !ReferenceEquals(openingMarks, item.Record.Marks)) Copy(item);
            if (restoreEditor) ShowEditor();
            if (restoreSettings) settings?.Show();
        };
        quickMarkup = window;
        window.Show();
        var bounds = screen.Bounds;
        DesktopCapture.SetWindowPos(new WindowInteropHelper(window).Handle, new IntPtr(-1), bounds.X, bounds.Y,
            bounds.Width, bounds.Height, 0x0010);
        window.Activate();
        pane.FocusCanvas();
    }

    private (Window Window, EditorPane Pane) BuildQuickMarkup(Capture item, BitmapSource? backdrop, bool autoCopy, Action copiedAndClosing)
    {
        var window = new Window
        {
            Title = "Markup", Tag = item, WindowStyle = WindowStyle.None, ShowInTaskbar = false, Topmost = true,
            ResizeMode = ResizeMode.NoResize, Background = Brushes.Black, FontFamily = FontFamily, ThemeMode = ThemeMode.Dark
        };
        var pane = new EditorPane(item, quickMarkup: true);
        pane.Changed += () => Persist(item);
        pane.ThumbnailUpdated += () => Persist(item);

        var root = new Grid();
        root.SetResourceReference(TextElement.ForegroundProperty, "TextFillColorPrimaryBrush");
        if (backdrop is not null)
        {
            var blurred = new Image { Source = backdrop, Stretch = Stretch.Fill, Margin = new Thickness(-60),
                Effect = new BlurEffect { Radius = 48, RenderingBias = RenderingBias.Performance }, CacheMode = new BitmapCache() };
            root.Children.Add(blurred);
        }
        root.Children.Add(new Rectangle { Fill = new SolidColorBrush(Color.FromArgb(118, 0, 0, 0)) });

        var layout = new Grid { Margin = new Thickness(48, 36, 48, 32) };
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new RowDefinition());
        var hint = new TextBlock { Opacity = 0.7, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 640 };
        var header = new StackPanel { Orientation = Orientation.Horizontal };
        header.Children.Add(new TextBlock { Text = "Markup", FontWeight = FontWeights.SemiBold });
        header.Children.Add(new TextBlock { Text = $"{item.PixelWidth} × {item.PixelHeight}", Opacity = 0.7, Margin = new Thickness(10, 0, 10, 0) });
        header.Children.Add(hint);
        var capsule = new Border { Child = header, CornerRadius = new CornerRadius(15), Height = 30, Padding = new Thickness(16, 0, 16, 0),
            HorizontalAlignment = HorizontalAlignment.Center };
        capsule.SetValue(TextElement.FontSizeProperty, 12.0);
        capsule.SetResourceReference(StyleProperty, "FloatingPanel");
        capsule.CornerRadius = new CornerRadius(15);
        header.VerticalAlignment = VerticalAlignment.Center;
        void SyncHint() => hint.Text = pane.CurrentToolInfo.Hint;
        pane.StateChanged += SyncHint;
        SyncHint();
        layout.Children.Add(capsule);
        Grid.SetRow(pane, 1);
        pane.Margin = new Thickness(0, 16, 0, 0);
        layout.Children.Add(pane);
        root.Children.Add(layout);
        window.Content = root;

        void CopyAndClose()
        {
            if (!Copy(item, window)) return;
            copiedAndClosing();
            window.Close();
        }

        // Color and width live in a popover, so the dock stays one row.
        var style = new StylePanel(includeCustom: false, titles: false);
        style.Attach(pane);
        var popoverBody = new Border { Child = style, Padding = new Thickness(14, 14, 8, 12), Width = 232, Margin = new Thickness(14, 14, 14, 20) };
        popoverBody.SetResourceReference(StyleProperty, "FloatingPanel");
        var swatch = new Ellipse { Width = 18, Height = 18, StrokeThickness = 1, Stroke = new SolidColorBrush(Color.FromArgb(90, 255, 255, 255)) };
        void SyncSwatch() => swatch.Fill = StylePanel.Brush(pane.Tint);
        pane.StateChanged += SyncSwatch;
        SyncSwatch();
        var colorButton = new ToggleButton { Content = swatch, ToolTip = "Color and line width" };
        colorButton.SetResourceReference(StyleProperty, "DockButton");
        System.Windows.Automation.AutomationProperties.SetName(colorButton, "Color and line width");
        var popover = new Popup { Child = popoverBody, PlacementTarget = colorButton, Placement = PlacementMode.Top, StaysOpen = false,
            AllowsTransparency = true, HorizontalOffset = -98 };
        colorButton.Checked += (_, _) => popover.IsOpen = true;
        popover.Closed += (_, _) => colorButton.IsChecked = false;

        var dock = pane.DockTrailing;
        dock.Children.Add(EditorPane.DockDivider());
        dock.Children.Add(colorButton);
        // Parented in the dock so the popover resolves the window's dark theme.
        dock.Children.Add(popover);
        dock.Children.Add(EditorPane.DockDivider());
        dock.Children.Add(EditorPane.DockAction("save", "Save PNG (Ctrl+S)", () => _ = SaveAsync(item, window)));
        dock.Children.Add(EditorPane.DockAction("editor", "Open in editor", () =>
        {
            window.Close();
            OpenCapture(item);
            ShowEditor();
        }));
        // The default action sits rightmost, as in any dialog: Enter copies, Escape is Done.
        var done = new Button { Content = "Done", Margin = new Thickness(10, 0, 4, 0), Padding = new Thickness(16, 6, 16, 7), VerticalAlignment = VerticalAlignment.Center,
            ToolTip = autoCopy ? "Close; annotations are copied to the clipboard (Esc)" : "Close and keep the capture in history (Esc)" };
        done.Click += (_, _) => window.Close();
        var copy = new Button { Content = "Copy", Margin = new Thickness(4, 0, 2, 0), Padding = new Thickness(16, 6, 16, 7), VerticalAlignment = VerticalAlignment.Center,
            ToolTip = "Copy with annotations and close (Enter)" };
        copy.SetResourceReference(StyleProperty, "AccentButtonStyle");
        copy.Click += (_, _) => CopyAndClose();
        dock.Children.Add(done);
        dock.Children.Add(copy);

        window.PreviewKeyDown += (_, args) =>
        {
            if (args.OriginalSource is TextBox) return;
            var ctrl = Keyboard.Modifiers.HasFlag(ModifierKeys.Control);
            if ((ctrl && args.Key == Key.C) || (Keyboard.Modifiers == ModifierKeys.None && args.Key == Key.Enter && args.OriginalSource is not ButtonBase))
                CopyAndClose();
            else if (ctrl && args.Key == Key.S) _ = SaveAsync(item, window);
            else if (args.Key == Key.Escape) { if (popover.IsOpen) popover.IsOpen = false; else window.Close(); }
            else { args.Handled = pane.HandleKey(args); return; }
            args.Handled = true;
        };
        return (window, pane);
    }

    // The floating thumbnail: a small dark panel in the corner chosen in Settings.
    private void ShowThumbnail(Capture item, Forms.Screen screen, bool copied)
    {
        var window = BuildThumbnail(item, copied);
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(Math.Max(1, preferences.ThumbnailSeconds)) };
        timer.Tick += (_, _) =>
        {
            if (!window.IsMouseOver && !window.IsActive) window.Close();
        };
        window.Closed += (_, _) => { timer.Stop(); thumbnail = null; };
        thumbnail = window;
        window.Show();
        var work = screen.WorkingArea;
        var corner = preferences.ThumbnailCorner;
        var handle = new WindowInteropHelper(window).Handle;
        DesktopCapture.SetWindowPos(handle, new IntPtr(-1), work.X, work.Y, 0, 0, 0x0011);
        window.UpdateLayout();
        var scale = VisualTreeHelper.GetDpi(window);
        var width = (int)Math.Ceiling(window.ActualWidth * scale.DpiScaleX);
        var height = (int)Math.Ceiling(window.ActualHeight * scale.DpiScaleY);
        DesktopCapture.SetWindowPos(handle, new IntPtr(-1),
            corner.EndsWith("left", StringComparison.Ordinal) ? work.Left + 4 : work.Right - width - 4,
            corner.StartsWith("Top", StringComparison.Ordinal) ? work.Top + 4 : work.Bottom - height - 4,
            0, 0, 0x0011);
        if (preferences.ThumbnailSeconds > 0) timer.Start();
    }

    private Window BuildThumbnail(Capture item, bool copied)
    {
        var panelWidth = Math.Clamp(preferences.ThumbnailWidth, 224, 400);
        var window = new Window
        {
            Title = "Capture preview", Tag = item, ShowInTaskbar = false, ShowActivated = false, Topmost = true,
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, AllowsTransparency = true, Background = Brushes.Transparent,
            Width = panelWidth + 28, SizeToContent = SizeToContent.Height, FontFamily = FontFamily, ThemeMode = ThemeMode.Dark
        };
        var status = new TextBlock { FontSize = 12, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(7, 0, 0, 0),
            Foreground = Brushes.White };
        var badge = new ContentControl { Focusable = false, VerticalAlignment = VerticalAlignment.Center };
        void SetCopied(bool value)
        {
            status.Text = value ? "Copied to clipboard" : "Capture ready";
            var symbol = Icons.Make(value ? "check" : "photo", 14);
            symbol.SetValue(TextElement.ForegroundProperty, value ? new SolidColorBrush(Color.FromRgb(108, 203, 95)) : new SolidColorBrush(Color.FromArgb(170, 255, 255, 255)));
            badge.Content = symbol;
        }
        SetCopied(copied);
        var close = new Button { Content = Icons.Make("close", 10), ToolTip = "Dismiss (Esc)", MinWidth = 26, Height = 26, Padding = new Thickness(0),
            Foreground = new SolidColorBrush(Color.FromArgb(190, 255, 255, 255)) };
        close.SetResourceReference(StyleProperty, "SubtleButton");
        System.Windows.Automation.AutomationProperties.SetName(close, "Dismiss thumbnail");
        close.Click += (_, _) => window.Close();
        var header = new DockPanel { Margin = new Thickness(2, 0, 0, 8) };
        DockPanel.SetDock(close, Dock.Right);
        header.Children.Add(close);
        header.Children.Add(badge);
        header.Children.Add(status);

        var picture = new Border
        {
            Height = Math.Round(panelWidth / 2.1), CornerRadius = new CornerRadius(7), Background = new SolidColorBrush(Color.FromArgb(90, 0, 0, 0)),
            Child = new Image { Source = item.Thumbnail, Stretch = Stretch.Uniform, Margin = new Thickness(6) }, ClipToBounds = true
        };
        RenderOptions.SetBitmapScalingMode(picture.Child, BitmapScalingMode.HighQuality);
        var imageButton = new Button { Content = picture, Cursor = Cursors.Hand, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, ToolTip = "Open capture to annotate, or drag it into another app", Padding = new Thickness(0),
            Template = PlainButton() };
        System.Windows.Automation.AutomationProperties.SetName(imageButton, "Open capture");
        void Edit()
        {
            window.Close();
            OpenCapture(item);
            ShowEditor();
        }
        imageButton.Click += (_, _) => Edit();
        Point? start = null;
        imageButton.PreviewMouseLeftButtonDown += (_, args) => start = args.GetPosition(imageButton);
        imageButton.PreviewMouseMove += (_, args) =>
        {
            if (start is not { } origin || args.LeftButton != MouseButtonState.Pressed || draggingOut) return;
            var distance = args.GetPosition(imageButton) - origin;
            if (Math.Abs(distance.X) < SystemParameters.MinimumHorizontalDragDistance &&
                Math.Abs(distance.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            start = null;
            imageButton.ReleaseMouseCapture();
            if (DragCaptures(imageButton, [item])) window.Close();
            args.Handled = true;
        };

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
        Button Small(string label, Action click)
        {
            var button = new Button { Content = label, FontSize = 12, Padding = new Thickness(12, 3, 12, 4), Margin = new Thickness(0, 0, 6, 0) };
            button.Click += (_, _) => click();
            buttons.Children.Add(button);
            return button;
        }
        Small("Edit", Edit);
        Small("Copy", () => { if (Copy(item, window)) SetCopied(true); });
        Small("Save…", () => _ = SaveAsync(item, window));

        var body = new StackPanel();
        body.Children.Add(header);
        body.Children.Add(imageButton);
        body.Children.Add(buttons);
        window.Content = new Border
        {
            Child = body, Margin = new Thickness(14), Padding = new Thickness(12, 10, 12, 12), CornerRadius = new CornerRadius(12),
            Background = new SolidColorBrush(Color.FromArgb(244, 36, 36, 38)), BorderBrush = new SolidColorBrush(Color.FromArgb(46, 255, 255, 255)),
            BorderThickness = new Thickness(1), Effect = new DropShadowEffect { BlurRadius = 20, ShadowDepth = 4, Direction = 270, Opacity = 0.4 }
        };
        window.PreviewKeyDown += (_, args) => { if (args.Key == Key.Escape) window.Close(); };
        return window;
    }

    private static ControlTemplate PlainButton()
    {
        var template = new ControlTemplate(typeof(Button));
        var presenter = new FrameworkElementFactory(typeof(ContentPresenter));
        presenter.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Stretch);
        template.VisualTree = presenter;
        return template;
    }
}
