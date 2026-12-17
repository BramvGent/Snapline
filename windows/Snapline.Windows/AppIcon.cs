using System;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using Drawing = System.Drawing;

namespace Snapline.Windows;

// The same artwork as the macOS icon (scripts/make-icon.swift): viewfinder corners and an arrow on a blue tile.
// The notification area matches the macOS menu bar item, the SF Symbol "viewfinder", drawn in the taskbar's own ink.
internal static class AppIcon
{
    private static readonly int[] IcoSizes = [16, 20, 24, 32, 40, 48, 64, 128, 256];

    public static BitmapSource Render(int pixels, Color? glyphInk = null)
    {
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.PushTransform(new ScaleTransform(pixels / 1024d, pixels / 1024d));
            if (glyphInk is { } ink) DrawGlyph(dc, new SolidColorBrush(ink));
            else DrawTile(dc);
            dc.Pop();
        }
        var bitmap = new RenderTargetBitmap(pixels, pixels, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        bitmap.Freeze();
        return bitmap;
    }

    private static void DrawTile(DrawingContext dc)
    {
        // NSGradient at -60 degrees: the axis runs down and to the right and spans the tile corner to corner.
        var axis = new Vector(Math.Cos(Math.PI / 3), Math.Sin(Math.PI / 3));
        var reach = (Math.Abs(axis.X) + Math.Abs(axis.Y)) / 2;
        var gradient = new LinearGradientBrush(Color.FromRgb(38, 128, 250), Color.FromRgb(31, 56, 166),
            new Point(0.5, 0.5) - axis * reach, new Point(0.5, 0.5) + axis * reach);
        dc.DrawRoundedRectangle(gradient, null, new Rect(64, 64, 896, 896), 200, 200);
        var frame = Pen(Brushes.White, 48);
        foreach (var (x, y, dx, dy) in new[] { (280d, 280d, 1d, 1d), (744d, 280d, -1d, 1d), (280d, 744d, 1d, -1d), (744d, 744d, -1d, -1d) })
            dc.DrawGeometry(null, frame, Polyline(new Point(x, y + dy * 130), new Point(x, y), new Point(x + dx * 130, y)));
        var arrow = Pen(Brushes.White, 44);
        dc.DrawGeometry(null, arrow, Polyline(new Point(410, 614), new Point(610, 414)));
        dc.DrawGeometry(null, arrow, Polyline(new Point(470, 414), new Point(610, 414), new Point(610, 554)));
    }

    // Four rounded corner brackets, like the SF Symbol, with strokes heavy enough to read at 16 pixels.
    private static void DrawGlyph(DrawingContext dc, Brush ink)
    {
        const double near = 136, far = 888, arm = 240, radius = 116;
        var pen = Pen(ink, 100);
        foreach (var (x, y, dx, dy) in new[] { (near, near, 1d, 1d), (far, near, -1d, 1d), (near, far, 1d, -1d), (far, far, -1d, -1d) })
        {
            var geometry = new StreamGeometry();
            using (var context = geometry.Open())
            {
                context.BeginFigure(new Point(x, y + dy * arm), false, false);
                context.LineTo(new Point(x, y + dy * radius), true, true);
                context.ArcTo(new Point(x + dx * radius, y), new Size(radius, radius), 0, false,
                    dx * dy > 0 ? SweepDirection.Clockwise : SweepDirection.Counterclockwise, true, true);
                context.LineTo(new Point(x + dx * arm, y), true, true);
            }
            geometry.Freeze();
            dc.DrawGeometry(null, pen, geometry);
        }
    }

    private static Pen Pen(Brush brush, double width) =>
        new(brush, width) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };

    private static Geometry Polyline(params Point[] points)
    {
        var geometry = new StreamGeometry();
        using (var context = geometry.Open())
        {
            context.BeginFigure(points[0], false, false);
            for (var i = 1; i < points.Length; i++) context.LineTo(points[i], true, true);
        }
        geometry.Freeze();
        return geometry;
    }

    public static Drawing.Icon Create()
    {
        var size = Math.Max(16, System.Windows.Forms.SystemInformation.SmallIconSize.Width);
        var ink = LightTaskbar() ? Color.FromRgb(28, 28, 28) : Colors.White;
        using var png = new MemoryStream();
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(Render(size, ink)));
        encoder.Save(png);
        png.Position = 0;
        using var bitmap = new Drawing.Bitmap(png);
        var handle = bitmap.GetHicon();
        try { using var borrowed = Drawing.Icon.FromHandle(handle); return (Drawing.Icon)borrowed.Clone(); }
        finally { DestroyIcon(handle); }
    }

    private static bool LightTaskbar()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return key?.GetValue("SystemUsesLightTheme") is int value && value != 0;
        }
        catch (Exception error) when (error is UnauthorizedAccessException or IOException or System.Security.SecurityException) { return false; }
    }

    // Writes a Windows icon file with a PNG image at each standard size, for the executable and shortcuts.
    public static void WriteIco(string path)
    {
        var images = new byte[IcoSizes.Length][];
        for (var i = 0; i < IcoSizes.Length; i++)
        {
            using var stream = new MemoryStream();
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(Render(IcoSizes[i])));
            encoder.Save(stream);
            images[i] = stream.ToArray();
        }
        using var file = File.Create(path);
        using var writer = new BinaryWriter(file);
        writer.Write((ushort)0);
        writer.Write((ushort)1);
        writer.Write((ushort)IcoSizes.Length);
        var offset = 6 + 16 * IcoSizes.Length;
        for (var i = 0; i < IcoSizes.Length; i++)
        {
            var side = IcoSizes[i] >= 256 ? (byte)0 : (byte)IcoSizes[i];
            writer.Write(side);
            writer.Write(side);
            writer.Write((byte)0);
            writer.Write((byte)0);
            writer.Write((ushort)1);
            writer.Write((ushort)32);
            writer.Write(images[i].Length);
            writer.Write(offset);
            offset += images[i].Length;
        }
        foreach (var image in images) writer.Write(image);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool DestroyIcon(IntPtr handle);
}
