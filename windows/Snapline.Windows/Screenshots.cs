using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace Snapline.Windows;

// Renders a view to a PNG without showing any window or touching capture history, like the macOS
// --screenshot option. For example:
//   Snapline.exe --screenshot shots\editor.png --view editor [--dark]
//   Snapline.exe --screenshot shots\settings.png --view settings --tab capture
// Views: editor, history, empty, settings, markup, thumbnail, overlay, overlay-drag, overlay-window, icons. The picture is drawn from the element tree,
// so Mica comes out as its solid fallback color.
public partial class MainWindow
{
    internal void Screenshot(string view, string path, string? tab)
    {
        if (view == "icons")
        {
            Render(IconSheet(), new Size(860, 720), path);
            return;
        }
        if (view != "empty") LoadDemo();
        FrameworkElement root = Root;
        var size = new Size(1240, 820);
        switch (view)
        {
            case "editor":
                OpenCapture(captures[0]);
                break;
            case "history":
                ShowLibrary();
                Gallery.SelectedIndex = 0;
                break;
            case "settings":
                root = (FrameworkElement)BuildSettings(tab).Content;
                size = new Size(660, 720);
                break;
            case "markup":
                root = (FrameworkElement)BuildQuickMarkup(captures[0], DemoDesktop(1600, 1000), true, () => { }).Window.Content;
                size = new Size(1600, 1000);
                break;
            case "overlay" or "overlay-drag" or "overlay-window":
                var screen = System.Windows.Forms.Screen.PrimaryScreen!;
                var (w, h) = (screen.Bounds.Width, screen.Bounds.Height);
                System.Drawing.Point At(double x, double y) => new(screen.Bounds.X + (int)(x * w), screen.Bounds.Y + (int)(y * h));
                var target = new TargetWindow(new Int32Rect(At(0.2, 0.18).X, At(0.2, 0.18).Y, (int)(0.6 * w), (int)(0.62 * h)), "Example capture — Snapline");
                var overlay = new SelectionOverlay(view == "overlay-window" ? CaptureMode.Window : CaptureMode.Area, screen,
                    DemoDesktop(w, h), [target], _ => { });
                root = view switch
                {
                    "overlay-drag" => overlay.PreviewSurface(At(0.62, 0.58), new Rect(0.27 * w, 0.3 * h, 0.35 * w, 0.28 * h)),
                    "overlay-window" => overlay.PreviewSurface(At(0.5, 0.45), null),
                    _ => overlay.PreviewSurface(At(0.4, 0.4), null),
                };
                size = new Size(1280, Math.Round(1280d * h / w));
                break;
            case "thumbnail":
                var preview = BuildThumbnail(captures[0], true);
                root = (FrameworkElement)preview.Content;
                root.Measure(new Size(preview.Width, double.PositiveInfinity));
                size = new Size(preview.Width, Math.Ceiling(root.DesiredSize.Height));
                break;
        }
        if (view is not ("markup" or "thumbnail") && !view.StartsWith("overlay")) PaintBackdrop(root);
        Render(root, size, path);
    }

    // The app icon at the sizes Explorer and the taskbar use, and the tray glyph on a dark and a light taskbar.
    private static FrameworkElement IconSheet()
    {
        var sheet = new StackPanel { Background = new SolidColorBrush(Color.FromRgb(243, 243, 243)) };
        static Image Show(BitmapSource source, double size)
        {
            var image = new Image { Source = source, Width = size, Height = size, Margin = new Thickness(12), VerticalAlignment = VerticalAlignment.Center };
            RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.NearestNeighbor);
            return image;
        }
        var tiles = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var pixels in new[] { 128, 48, 32, 24, 16 }) tiles.Children.Add(Show(AppIcon.Render(pixels), pixels == 128 ? 128 : pixels * 2));
        sheet.Children.Add(tiles);
        foreach (var (ink, back) in new[] { (Colors.White, Color.FromRgb(32, 32, 32)), (Color.FromRgb(28, 28, 28), Color.FromRgb(238, 238, 238)) })
        {
            var tray = new StackPanel { Orientation = Orientation.Horizontal, Background = new SolidColorBrush(back) };
            foreach (var pixels in new[] { 64, 32, 24, 20, 16 }) tray.Children.Add(Show(AppIcon.Render(pixels, ink), pixels == 64 ? 64 : pixels * 2));
            sheet.Children.Add(tray);
        }
        // Every in-app icon, at the dock's 18 points and the 16 points used in menus and buttons.
        var all = new WrapPanel { Margin = new Thickness(8), Width = 840 };
        foreach (var name in Icons.Names)
        {
            var cell = new StackPanel { Width = 92, Margin = new Thickness(0, 6, 0, 6) };
            var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
            row.Children.Add(Icons.Make(name, 24));
            var small = Icons.Make(name, 16);
            small.Margin = new Thickness(10, 0, 0, 0);
            row.Children.Add(small);
            cell.Children.Add(row);
            cell.Children.Add(new TextBlock { Text = name, FontSize = 10, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 4, 0, 0) });
            all.Children.Add(cell);
        }
        TextElement.SetForeground(all, new SolidColorBrush(Color.FromRgb(28, 28, 30)));
        sheet.Children.Add(all);
        return sheet;
    }

    private static void PaintBackdrop(FrameworkElement root)
    {
        if (root is Panel panel) panel.SetResourceReference(Panel.BackgroundProperty, "SolidBackgroundFillColorBaseBrush");
    }

    private static void Render(FrameworkElement element, Size size, string path)
    {
        for (var pass = 0; pass < 3; pass++)
        {
            element.Measure(size);
            element.Arrange(new Rect(size));
            element.UpdateLayout();
            Dispatcher.CurrentDispatcher.Invoke(DispatcherPriority.ApplicationIdle, () => { });
        }
        const double scale = 1.5;
        var bitmap = new RenderTargetBitmap((int)Math.Ceiling(size.Width * scale), (int)Math.Ceiling(size.Height * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
        bitmap.Render(element);
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        using var file = File.Create(path);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        encoder.Save(file);
    }

    private void LoadDemo()
    {
        var now = DateTimeOffset.Now;
        Capture Add(string name, BitmapSource image, Mark[] marks, DateTimeOffset date, string? saved = null)
        {
            var item = new Capture(new CaptureRecord(Guid.NewGuid(), name, date, marks, saved), ImageFiles.Thumbnail(new MarkupRenderer(image).Flatten(marks)), image);
            captures.Insert(0, item);
            return item;
        }
        Add("Release checklist", DemoImage("Release checklist", "Build, sign, notarize, publish.", Color.FromRgb(232, 245, 238)), [], now.AddDays(-1).AddHours(-3), @"C:\Users\Public\Pictures\Release checklist.png");
        Add("Pricing page", DemoImage("Simple pricing", "One plan. Everything included.", Color.FromRgb(253, 242, 232)), [], now.AddHours(-2), @"C:\Users\Public\Pictures\Pricing page.png");
        uint red = EditorPane.Swatches[0].Value, blue = EditorPane.Swatches[4].Value;
        Pixel P(double x, double y) => new(x * 1000, y * 620);
        var squiggle = new[] { P(0.62, 0.6), P(0.7, 0.56), P(0.78, 0.6), P(0.8, 0.7), P(0.74, 0.78), P(0.64, 0.78), P(0.59, 0.7), P(0.63, 0.61) };
        Add("Example capture", DemoImage("A clearer way to share an idea.", "Capture. Mark it up. Make your point.", Color.FromRgb(242, 245, 251)),
        [
            new(Guid.NewGuid(), Tool.Rectangle, P(0.07, 0.2), P(0.84, 0.39), [], blue, 4, ""),
            new(Guid.NewGuid(), Tool.Arrow, P(0.5, 0.72), P(0.35, 0.43), [], red, 5, ""),
            new(Guid.NewGuid(), Tool.Counter, P(0.14, 0.62), P(0.14, 0.62), [], red, 4, "Note goes here"),
            new(Guid.NewGuid(), Tool.Counter, P(0.14, 0.74), P(0.14, 0.74), [], red, 4, ""),
            new(Guid.NewGuid(), Tool.Draw, squiggle[0], squiggle[^1], squiggle, red, 4, ""),
        ], now);
        RefreshLibrary();
    }

    private static BitmapSource DemoImage(string title, string subtitle, Color background)
    {
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.DrawRectangle(new SolidColorBrush(background), null, new Rect(0, 0, 1000, 620));
            var face = new Typeface(new FontFamily("Segoe UI Variable Display, Segoe UI"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal);
            var body = new Typeface("Segoe UI");
            dc.DrawText(new FormattedText(title, CultureInfo.CurrentCulture, FlowDirection.LeftToRight, face, 38, new SolidColorBrush(Color.FromRgb(64, 64, 70)), 1), new Point(90, 140));
            dc.DrawText(new FormattedText(subtitle, CultureInfo.CurrentCulture, FlowDirection.LeftToRight, body, 22, Brushes.Gray, 1), new Point(90, 200));
            dc.DrawRoundedRectangle(Brushes.White, null, new Rect(90, 300, 820, 230), 18, 18);
        }
        var bitmap = new RenderTargetBitmap(1000, 620, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        bitmap.Freeze();
        return bitmap;
    }

    private static BitmapSource DemoDesktop(int width, int height)
    {
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.DrawRectangle(new LinearGradientBrush(Color.FromRgb(40, 92, 170), Color.FromRgb(146, 82, 160), 35), null, new Rect(0, 0, width, height));
            dc.DrawRoundedRectangle(Brushes.WhiteSmoke, null, new Rect(140, 120, 760, 520), 8, 8);
            dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromRgb(32, 32, 32)), null, new Rect(820, 300, 640, 460), 8, 8);
            dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(220, 30, 30, 30)), null, new Rect(0, height - 48, width, 48));
        }
        var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        bitmap.Freeze();
        return bitmap;
    }
}
