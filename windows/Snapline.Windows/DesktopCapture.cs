using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

namespace Snapline.Windows;

internal sealed record TargetWindow(Int32Rect Bounds, string Title);

internal static class DesktopCapture
{
    public static BitmapSource Read(Drawing.Rectangle bounds, bool includePointer)
    {
        using var bitmap = new Drawing.Bitmap(bounds.Width, bounds.Height, Drawing.Imaging.PixelFormat.Format32bppRgb);
        using (var graphics = Drawing.Graphics.FromImage(bitmap))
        {
            graphics.CopyFromScreen(bounds.Location, Drawing.Point.Empty, bounds.Size, Drawing.CopyPixelOperation.SourceCopy);
            if (includePointer) DrawPointer(graphics, bounds);
        }

        var handle = bitmap.GetHbitmap();
        try
        {
            var source = Imaging.CreateBitmapSourceFromHBitmap(handle, IntPtr.Zero, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            source.Freeze();
            return source;
        }
        finally { DeleteObject(handle); }
    }

    public static BitmapSource Crop(BitmapSource image, Int32Rect area)
    {
        var crop = new CroppedBitmap(image, area);
        crop.Freeze();
        return crop;
    }

    public static BitmapSource? Select(CaptureMode mode, bool pointer)
    {
        var desktop = Forms.SystemInformation.VirtualScreen;
        var snapshot = Read(desktop, pointer);
        var windows = VisibleWindows();
        var overlays = new List<SelectionOverlay>();
        Int32Rect selection = Int32Rect.Empty;
        var session = new System.Windows.Threading.DispatcherFrame();
        foreach (var screen in Forms.Screen.AllScreens)
        {
            var bounds = screen.Bounds;
            var monitorImage = Crop(snapshot, new Int32Rect(bounds.X - desktop.X, bounds.Y - desktop.Y, bounds.Width, bounds.Height));
            overlays.Add(new SelectionOverlay(mode, screen, monitorImage, windows, area =>
            {
                selection = area;
                session.Continue = false;
            }));
        }

        try
        {
            var active = overlays.FirstOrDefault(overlay => overlay.Bounds.Contains(Forms.Cursor.Position)) ?? overlays[0];
            foreach (var overlay in overlays)
            {
                overlay.ShowActivated = overlay == active;
                overlay.Show();
                overlay.Place();
            }
            active.Activate();
            System.Windows.Threading.Dispatcher.PushFrame(session);
        }
        finally
        {
            foreach (var overlay in overlays) overlay.Close();
        }

        var clipped = Drawing.Rectangle.Intersect(desktop, new Drawing.Rectangle(selection.X, selection.Y, selection.Width, selection.Height));
        if (clipped.Width == 0 || clipped.Height == 0) return null;
        var cropped = Crop(snapshot, new Int32Rect(clipped.X - desktop.X, clipped.Y - desktop.Y, clipped.Width, clipped.Height));
        // Detach the selected pixels so neither history nor quick markup holds the full desktop.
        var converted = new FormatConvertedBitmap(cropped, PixelFormats.Bgr32, null, 0);
        var stride = checked(clipped.Width * 4);
        var pixels = new byte[checked(stride * clipped.Height)];
        converted.CopyPixels(pixels, stride, 0);
        var result = BitmapSource.Create(clipped.Width, clipped.Height, 96, 96, PixelFormats.Bgr32, null, pixels, stride);
        result.Freeze();
        return result;
    }

    private static List<TargetWindow> VisibleWindows()
    {
        var result = new List<TargetWindow>();
        EnumWindows((handle, _) =>
        {
            if (!IsWindowVisible(handle) || IsIconic(handle) || handle == GetShellWindow() ||
                (DwmGetWindowAttribute(handle, 14, out int cloaked, sizeof(int)) == 0 && cloaked != 0))
                return true;
            var title = new System.Text.StringBuilder(256);
            if (GetWindowText(handle, title, title.Capacity) == 0) return true;
            if (DwmGetWindowAttribute(handle, 9, out NativeRect bounds, Marshal.SizeOf<NativeRect>()) != 0 &&
                !GetWindowRect(handle, out bounds))
                return true;
            if (bounds.Right > bounds.Left && bounds.Bottom > bounds.Top)
                result.Add(new(new Int32Rect(bounds.Left, bounds.Top, bounds.Right - bounds.Left, bounds.Bottom - bounds.Top), title.ToString()));
            return true;
        }, IntPtr.Zero);
        return result;
    }

    private static void DrawPointer(Drawing.Graphics graphics, Drawing.Rectangle bounds)
    {
        var cursor = new CursorInfo { Size = Marshal.SizeOf<CursorInfo>() };
        if (!GetCursorInfo(ref cursor) || (cursor.Flags & 1) == 0 || !GetIconInfo(cursor.Cursor, out var icon)) return;
        try
        {
            var dc = graphics.GetHdc();
            try
            {
                DrawIconEx(dc, cursor.Position.X - bounds.X - (int)icon.HotX,
                    cursor.Position.Y - bounds.Y - (int)icon.HotY, cursor.Cursor, 0, 0, 0, IntPtr.Zero, 3);
            }
            finally { graphics.ReleaseHdc(dc); }
        }
        finally
        {
            if (icon.Mask != IntPtr.Zero) DeleteObject(icon.Mask);
            if (icon.Color != IntPtr.Zero) DeleteObject(icon.Color);
        }
    }

    [StructLayout(LayoutKind.Sequential)] private struct NativePoint { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] private struct NativeRect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct CursorInfo { public int Size, Flags; public IntPtr Cursor; public NativePoint Position; }
    [StructLayout(LayoutKind.Sequential)] private struct IconInfo { public int IsIcon; public uint HotX, HotY; public IntPtr Mask, Color; }
    private delegate bool WindowCallback(IntPtr window, IntPtr parameter);

    [DllImport("user32.dll")] private static extern bool EnumWindows(WindowCallback callback, IntPtr parameter);
    [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out NativeRect rect);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, System.Text.StringBuilder text, int length);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out NativeRect value, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);
    [DllImport("user32.dll")] private static extern bool GetCursorInfo(ref CursorInfo info);
    [DllImport("user32.dll")] private static extern bool GetIconInfo(IntPtr cursor, out IconInfo info);
    [DllImport("user32.dll")] private static extern bool DrawIconEx(IntPtr dc, int x, int y, IntPtr cursor, int w, int h, int step, IntPtr brush, int flags);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr handle);
    [DllImport("user32.dll", SetLastError = true)] internal static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
    [DllImport("dwmapi.dll")] internal static extern int DwmFlush();
}

internal sealed class SelectionOverlay : Window
{
    private readonly CaptureMode mode;
    private readonly BitmapSource snapshot;
    private readonly List<TargetWindow> windows;
    private readonly Drawing.Rectangle workArea;
    private readonly Action<Int32Rect> finish;
    private readonly Surface surface;
    private Point? anchor;
    private Point? lastDragPointer;
    private bool movingSelection;
    private Vector dragOffset;
    private Point pointer;
    private Rect selection = Rect.Empty;
    private bool snapped;
    private readonly DateTime openedAt = DateTime.UtcNow;
    private readonly System.Windows.Threading.DispatcherTimer hintTimer;

    public Drawing.Rectangle Bounds { get; }

    public SelectionOverlay(CaptureMode mode, Forms.Screen screen, BitmapSource snapshot, List<TargetWindow> windows, Action<Int32Rect> finish)
    {
        this.mode = mode;
        this.snapshot = snapshot;
        this.windows = windows;
        this.finish = finish;
        Bounds = screen.Bounds;
        workArea = screen.WorkingArea;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        Topmost = true;
        Background = Brushes.Black;
        Cursor = Cursors.Cross;
        surface = new Surface(this);
        Content = surface;
        Loaded += (_, _) => UpdatePointer();
        // The key hints show for three seconds after the overlay opens, then get out of the way.
        hintTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(3.05) };
        hintTimer.Tick += (_, _) => { hintTimer.Stop(); surface.InvalidateVisual(); };
        hintTimer.Start();
        Closed += (_, _) => hintTimer.Stop();
        MouseMove += (_, _) => UpdatePointer();
        MouseLeave += (_, _) => { if (anchor is null) surface.InvalidateVisual(); };
        MouseLeftButtonDown += (_, _) =>
        {
            UpdatePointer();
            if (mode == CaptureMode.Window)
            {
                if (HoveredWindow() is { } window) finish(window.Bounds);
                return;
            }
            anchor = pointer;
            lastDragPointer = RawPointer();
            Mouse.Capture(surface);
        };
        MouseLeftButtonUp += (_, _) =>
        {
            if (anchor is null) return;
            UpdatePointer();
            Mouse.Capture(null);
            if (selection.Width >= 2 && selection.Height >= 2)
                finish(new Int32Rect(Bounds.Left + (int)selection.Left, Bounds.Top + (int)selection.Top,
                    (int)selection.Width, (int)selection.Height));
            anchor = null;
            lastDragPointer = null;
            movingSelection = false;
            dragOffset = default;
            selection = Rect.Empty;
            surface.InvalidateVisual();
        };
        MouseRightButtonDown += (_, _) => finish(Int32Rect.Empty);
        PreviewKeyDown += (_, args) =>
        {
            if (args.Key == Key.Escape) finish(Int32Rect.Empty);
            var distance = Keyboard.Modifiers.HasFlag(ModifierKeys.Shift) ? 10 : 1;
            var location = Forms.Cursor.Position;
            switch (args.Key)
            {
                case Key.Left: location.X -= distance; break;
                case Key.Right: location.X += distance; break;
                case Key.Up: location.Y -= distance; break;
                case Key.Down: location.Y += distance; break;
            }
            Forms.Cursor.Position = location;
            UpdatePointer();
            args.Handled = true;
        };
        PreviewKeyUp += (_, _) => UpdatePointer();
        Closed += (_, _) => { if (Mouse.Captured == surface) Mouse.Capture(null); };
    }

    public void Place()
    {
        if (!DesktopCapture.SetWindowPos(new WindowInteropHelper(this).Handle, new IntPtr(-1), Bounds.X, Bounds.Y,
                Bounds.Width, Bounds.Height, 0x0010))
            throw new Win32Exception(Marshal.GetLastWin32Error());
    }

    // Offscreen screenshots place the pointer here instead of reading the real cursor.
    private Drawing.Point? previewCursor;
    private Drawing.Point CursorPosition => previewCursor ?? Forms.Cursor.Position;

    internal FrameworkElement PreviewSurface(Drawing.Point cursor, Rect? drag)
    {
        previewCursor = cursor;
        UpdatePointer();
        if (drag is { } area) { selection = area; anchor = area.TopLeft; }
        Content = null;
        return surface;
    }

    private TargetWindow? HoveredWindow()
    {
        var position = CursorPosition;
        return windows.FirstOrDefault(window => position.X >= window.Bounds.X && position.X < window.Bounds.X + window.Bounds.Width &&
            position.Y >= window.Bounds.Y && position.Y < window.Bounds.Y + window.Bounds.Height);
    }

    private Point RawPointer()
    {
        var cursor = CursorPosition;
        return new Point(Math.Clamp(cursor.X - Bounds.X, 0, Bounds.Width), Math.Clamp(cursor.Y - Bounds.Y, 0, Bounds.Height));
    }

    private void UpdatePointer()
    {
        var raw = RawPointer();
        var placement = new Point(Math.Clamp(raw.X + dragOffset.X, 0, Bounds.Width), Math.Clamp(raw.Y + dragOffset.Y, 0, Bounds.Height));
        pointer = placement;
        snapped = false;
        if (mode == CaptureMode.Area && !Keyboard.Modifiers.HasFlag(ModifierKeys.Control))
        {
            var x = 7d;
            var y = 7d;
            void Snap(Int32Rect target)
            {
                if (placement.Y + Bounds.Top >= target.Y - 6 && placement.Y + Bounds.Top <= target.Y + target.Height + 6)
                    foreach (var edge in new[] { target.X - Bounds.Left, target.X + target.Width - Bounds.Left })
                        if (edge >= 0 && edge <= Bounds.Width && Math.Abs(placement.X - edge) < x)
                        {
                            x = Math.Abs(placement.X - edge);
                            pointer.X = edge;
                        }
                if (placement.X + Bounds.Left >= target.X - 6 && placement.X + Bounds.Left <= target.X + target.Width + 6)
                    foreach (var edge in new[] { target.Y - Bounds.Top, target.Y + target.Height - Bounds.Top })
                        if (edge >= 0 && edge <= Bounds.Height && Math.Abs(placement.Y - edge) < y)
                        {
                            y = Math.Abs(placement.Y - edge);
                            pointer.Y = edge;
                        }
            }
            foreach (var window in windows) Snap(window.Bounds);
            Snap(new Int32Rect(workArea.X, workArea.Y, workArea.Width, workArea.Height));
            snapped = x < 7 || y < 7;
        }

        if (anchor is { } start)
        {
            if (Keyboard.IsKeyDown(Key.Space) && !selection.IsEmpty)
            {
                var previous = lastDragPointer ?? raw;
                var left = Math.Clamp(selection.Left + raw.X - previous.X, 0, Bounds.Width - selection.Width);
                var top = Math.Clamp(selection.Top + raw.Y - previous.Y, 0, Bounds.Height - selection.Height);
                anchor = start + new Vector(left - selection.Left, top - selection.Top);
                selection.Location = new Point(left, top);
                movingSelection = true;
            }
            else if (!movingSelection || lastDragPointer != raw)
            {
                if (movingSelection && lastDragPointer is { } previous)
                {
                    // Keep the dragged corner at its shifted position when Space is released.
                    var end = new Point(pointer.X >= start.X ? selection.Right : selection.Left,
                        pointer.Y >= start.Y ? selection.Bottom : selection.Top);
                    pointer = end + (raw - previous);
                    dragOffset = pointer - raw;
                }
                var delta = pointer - start;
                var centered = Keyboard.Modifiers.HasFlag(ModifierKeys.Alt);
                var square = Keyboard.Modifiers.HasFlag(ModifierKeys.Shift);
                var limitX = centered ? Math.Min(start.X, Bounds.Width - start.X) : delta.X < 0 ? start.X : Bounds.Width - start.X;
                var limitY = centered ? Math.Min(start.Y, Bounds.Height - start.Y) : delta.Y < 0 ? start.Y : Bounds.Height - start.Y;
                var x = square ? Math.Min(Math.Max(Math.Abs(delta.X), Math.Abs(delta.Y)), Math.Min(limitX, limitY)) : Math.Min(Math.Abs(delta.X), limitX);
                var y = square ? x : Math.Min(Math.Abs(delta.Y), limitY);
                var endPoint = new Point(start.X + (delta.X < 0 ? -x : x), start.Y + (delta.Y < 0 ? -y : y));
                selection = centered ? new Rect(new Point(start.X - x, start.Y - y), new Point(start.X + x, start.Y + y)) :
                    new Rect(start, endPoint);
                movingSelection = false;
            }
            lastDragPointer = raw;
        }
        surface.InvalidateVisual();
    }

    private sealed class Surface : FrameworkElement
    {
        private readonly SelectionOverlay overlay;
        public Surface(SelectionOverlay overlay)
        {
            this.overlay = overlay;
            RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.NearestNeighbor);
        }

        private static readonly Brush Panel = Frozen(new SolidColorBrush(Color.FromArgb(235, 32, 32, 34)));
        private static readonly Brush Edge = Frozen(new SolidColorBrush(Color.FromArgb(90, 0, 0, 0)));

        private static Brush Frozen(Brush brush) { brush.Freeze(); return brush; }

        private static Brush Accent() =>
            Application.Current?.TryFindResource("AccentFillColorDefaultBrush") as Brush ?? SystemParameters.WindowGlassBrush;

        protected override void OnRender(DrawingContext dc)
        {
            var (width, height) = (overlay.Bounds.Width, overlay.Bounds.Height);
            if (ActualWidth <= 0 || ActualHeight <= 0) return;
            var cover = new Rect(0, 0, width, height);
            var scale = new ScaleTransform(ActualWidth / width, ActualHeight / height);
            dc.PushTransform(scale);
            dc.DrawImage(overlay.snapshot, cover);
            var accent = Accent();
            var cursor = overlay.CursorPosition;
            var active = overlay.Bounds.Contains(cursor) || overlay.anchor is not null;
            var area = overlay.selection;
            var hovered = overlay.mode == CaptureMode.Window ? overlay.HoveredWindow() : null;
            if (hovered is not null)
            {
                var bounds = hovered.Bounds;
                area = Rect.Intersect(cover, new Rect(bounds.X - overlay.Bounds.Left, bounds.Y - overlay.Bounds.Top, bounds.Width, bounds.Height));
            }
            var unit = 1 / scale.ScaleX;

            // The frozen screen is lightly shaded; once there is a selection, everything outside it goes darker.
            var outside = new RectangleGeometry(cover);
            var shade = new SolidColorBrush(Color.FromArgb(area.IsEmpty ? (byte)56 : (byte)120, 0, 0, 0));
            dc.DrawGeometry(shade, null, area.IsEmpty ? outside :
                new CombinedGeometry(GeometryCombineMode.Exclude, outside, new RectangleGeometry(area)));
            if (!area.IsEmpty && hovered is not null)
            {
                var tint = accent.Clone();
                tint.Opacity = 0.2;
                dc.DrawRectangle(tint, new Pen(accent, 3 * unit), area);
            }
            else if (!area.IsEmpty)
            {
                dc.DrawRectangle(null, new Pen(Brushes.White, unit), area);
                DrawBrackets(dc, area, unit);
            }

            if (active && overlay.mode == CaptureMode.Area)
            {
                var p = overlay.pointer;
                var line = overlay.snapped ? accent : Brushes.White;
                var x = Math.Round(p.X) + .5 * unit;
                var y = Math.Round(p.Y) + .5 * unit;
                // A soft dark edge keeps the hairlines visible over light and dark content alike.
                dc.DrawLine(new Pen(Edge, 3 * unit), new Point(x, 0), new Point(x, height));
                dc.DrawLine(new Pen(Edge, 3 * unit), new Point(0, y), new Point(width, y));
                dc.DrawLine(new Pen(line, unit), new Point(x, 0), new Point(x, height));
                dc.DrawLine(new Pen(line, unit), new Point(0, y), new Point(width, y));
                DrawLoupe(dc, p, area, unit, accent);
            }
            else if (active && hovered is not null && hovered.Title.Length > 0)
            {
                DrawLabel(dc, hovered.Title, new Point(Math.Max(10 * unit, area.Left + 10 * unit), Math.Min(height - 70 * unit, area.Top + 10 * unit)), unit);
            }
            if (active && DateTime.UtcNow - overlay.openedAt < TimeSpan.FromSeconds(3))
                DrawHints(dc, width, height, unit, overlay.mode == CaptureMode.Area
                    ? [("Drag", "Select"), ("Space", "Move"), ("Shift", "Square"), ("Alt", "From center"), ("Ctrl", "No snapping"), ("Arrows", "Nudge"), ("Esc", "Cancel")]
                    : [("Click", "Capture window"), ("Esc", "Cancel")]);
            dc.Pop();
        }

        // Viewfinder corners just outside the selection.
        private static void DrawBrackets(DrawingContext dc, Rect area, double unit)
        {
            var arm = Math.Min(18 * unit, Math.Min(area.Width, area.Height) / 2 + 4 * unit);
            var gap = 3 * unit;
            var box = Rect.Inflate(area, gap, gap);
            var shadow = new Pen(Edge, 5 * unit) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
            var pen = new Pen(Brushes.White, 3 * unit) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
            foreach (var (corner, dx, dy) in new[] { (box.TopLeft, 1, 1), (box.TopRight, -1, 1), (box.BottomLeft, 1, -1), (box.BottomRight, -1, -1) })
            {
                var figure = new PathFigure { StartPoint = corner + new Vector(0, dy * arm) };
                figure.Segments.Add(new PolyLineSegment([corner, corner + new Vector(dx * arm, 0)], true));
                var geometry = new PathGeometry([figure]);
                dc.DrawGeometry(null, shadow, geometry);
                dc.DrawGeometry(null, pen, geometry);
            }
        }

        private void DrawLoupe(DrawingContext dc, Point p, Rect area, double unit, Brush accent)
        {
            var image = overlay.snapshot;
            var size = Math.Min(15, Math.Min(image.PixelWidth, image.PixelHeight));
            var x = Math.Clamp((int)p.X, 0, image.PixelWidth - 1);
            var y = Math.Clamp((int)p.Y, 0, image.PixelHeight - 1);
            var left = Math.Clamp(x - size / 2, 0, image.PixelWidth - size);
            var top = Math.Clamp(y - size / 2, 0, image.PixelHeight - size);
            var loupe = DesktopCapture.Crop(image, new Int32Rect(left, top, size, size));
            var detail = new FormatConvertedBitmap(DesktopCapture.Crop(image, new Int32Rect(x, y, 1, 1)), PixelFormats.Bgra32, null, 0);
            var color = new byte[4];
            detail.CopyPixels(color, 4, 0);
            var magnification = 9 * unit;
            var side = size * magnification;
            // The loupe sits beside the pointer, on the side away from the selection.
            var position = new Point(p.X + 26 * unit, p.Y + 26 * unit);
            if (position.X + side + 12 * unit > image.PixelWidth)
                position.X = Math.Max(0, p.X - side - 26 * unit);
            if (position.Y + side + 64 * unit > image.PixelHeight) position.Y = Math.Max(0, p.Y - side - 70 * unit);
            var target = new Rect(position, new Size(side, side));
            var radius = 10 * unit;
            dc.DrawRoundedRectangle(Edge, null, Rect.Inflate(target, 3 * unit, 3 * unit), radius + 3 * unit, radius + 3 * unit);
            dc.PushClip(new RectangleGeometry(target, radius, radius));
            dc.DrawImage(loupe, target);
            var grid = new Pen(new SolidColorBrush(Color.FromArgb(34, 255, 255, 255)), unit);
            for (var i = 1; i < size; i++)
            {
                dc.DrawLine(grid, new Point(target.Left + i * magnification, target.Top), new Point(target.Left + i * magnification, target.Bottom));
                dc.DrawLine(grid, new Point(target.Left, target.Top + i * magnification), new Point(target.Right, target.Top + i * magnification));
            }
            var cell = new Rect(position.X + (x - left) * magnification, position.Y + (y - top) * magnification, magnification, magnification);
            dc.DrawRectangle(null, new Pen(Brushes.Black, 3 * unit), cell);
            dc.DrawRectangle(null, new Pen(Brushes.White, 1.5 * unit), cell);
            dc.Pop();
            dc.DrawRoundedRectangle(null, new Pen(Brushes.White, 2 * unit), target, radius, radius);

            var dimensions = area.IsEmpty ? $"{overlay.Bounds.X + x}, {overlay.Bounds.Y + y}" : $"{area.Width:0} × {area.Height:0}";
            var hex = $"#{color[2]:X2}{color[1]:X2}{color[0]:X2}";
            var font = new Typeface(new FontFamily("Segoe UI Variable Text, Segoe UI"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal);
            var dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
            var text = new FormattedText(dimensions, System.Globalization.CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, font, 12 * unit, Brushes.White, dpi);
            text.SetNumberSubstitution(new NumberSubstitution());
            var code = new FormattedText(hex, System.Globalization.CultureInfo.InvariantCulture, FlowDirection.LeftToRight, new Typeface("Consolas"), 12 * unit,
                new SolidColorBrush(Color.FromArgb(210, 255, 255, 255)), dpi);
            var swatch = 12 * unit;
            var panel = new Rect(target.Left, target.Bottom + 8 * unit, Math.Max(side, text.Width + code.Width + swatch + 40 * unit), Math.Max(text.Height, swatch) + 12 * unit);
            if (panel.Right > image.PixelWidth) panel.X = target.Right - panel.Width;
            dc.DrawRoundedRectangle(Panel, null, panel, 7 * unit, 7 * unit);
            var middle = panel.Top + panel.Height / 2;
            dc.DrawText(text, new Point(panel.Left + 9 * unit, middle - text.Height / 2));
            var swatchBox = new Rect(panel.Right - 9 * unit - swatch, middle - swatch / 2, swatch, swatch);
            dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromRgb(color[2], color[1], color[0])), new Pen(new SolidColorBrush(Color.FromArgb(120, 255, 255, 255)), unit), swatchBox, 3 * unit, 3 * unit);
            dc.DrawText(code, new Point(swatchBox.Left - 6 * unit - code.Width, middle - code.Height / 2));
        }

        private void DrawHints(DrawingContext dc, double width, double height, double unit, (string Key, string Action)[] hints)
        {
            var dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
            var culture = System.Globalization.CultureInfo.CurrentUICulture;
            var keyFace = new Typeface(new FontFamily("Segoe UI Variable Text, Segoe UI"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal);
            var bodyFace = new Typeface("Segoe UI Variable Text, Segoe UI");
            var items = hints.Select(hint => (
                Key: new FormattedText(hint.Key, culture, FlowDirection.LeftToRight, keyFace, 12 * unit, Brushes.White, dpi),
                Action: new FormattedText(hint.Action, culture, FlowDirection.LeftToRight, bodyFace, 12 * unit, new SolidColorBrush(Color.FromArgb(200, 255, 255, 255)), dpi))).ToArray();
            var pad = 7 * unit;
            var total = items.Sum(item => item.Key.Width + 2 * pad + 7 * unit + item.Action.Width) + (items.Length - 1) * 18 * unit + 28 * unit;
            var strip = new Rect((width - total) / 2, height - 72 * unit, total, 36 * unit);
            dc.DrawRoundedRectangle(Panel, new Pen(new SolidColorBrush(Color.FromArgb(40, 255, 255, 255)), unit), strip, 18 * unit, 18 * unit);
            var x = strip.Left + 14 * unit;
            var middle = strip.Top + strip.Height / 2;
            var cap = new SolidColorBrush(Color.FromArgb(46, 255, 255, 255));
            foreach (var (key, action) in items)
            {
                var box = new Rect(x, middle - 11 * unit, key.Width + 2 * pad, 22 * unit);
                dc.DrawRoundedRectangle(cap, null, box, 5 * unit, 5 * unit);
                dc.DrawText(key, new Point(x + pad, middle - key.Height / 2));
                x = box.Right + 7 * unit;
                dc.DrawText(action, new Point(x, middle - action.Height / 2));
                x += action.Width + 18 * unit;
            }
        }

        private void DrawLabel(DrawingContext dc, string value, Point origin, double unit)
        {
            var label = new FormattedText(value, System.Globalization.CultureInfo.CurrentUICulture, FlowDirection.LeftToRight,
                new Typeface("Segoe UI Variable Text, Segoe UI"), 13 * unit, Brushes.White, VisualTreeHelper.GetDpi(this).PixelsPerDip);
            label.MaxTextWidth = 480 * unit;
            label.MaxLineCount = 1;
            label.Trimming = TextTrimming.CharacterEllipsis;
            dc.DrawRoundedRectangle(Panel, null, new Rect(origin, new Size(label.Width + 20 * unit, label.Height + 12 * unit)), 7 * unit, 7 * unit);
            dc.DrawText(label, origin + new Vector(10 * unit, 6 * unit));
        }
    }
}
