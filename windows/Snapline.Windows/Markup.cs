using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Snapline.Windows;

internal sealed class MarkupRenderer(BitmapSource image)
{
    private readonly Dictionary<Mark, (BitmapSource Image, Rect Bounds)> effects = new();
    private Rect[] filterRedactions = [];
    public int Width => image.PixelWidth;
    public int Height => image.PixelHeight;

    public Size Measure(IReadOnlyList<Mark> marks)
    {
        var (notes, height) = Notes(marks);
        return new Size(Width + (notes.Count > 0 ? 320 : 0), Math.Max(Height, height));
    }

    public BitmapSource Flatten(Mark[] marks)
    {
        var size = Measure(marks);
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen()) Draw(dc, marks);
        var render = new RenderTargetBitmap((int)size.Width, (int)size.Height, 96, 96, PixelFormats.Pbgra32);
        render.Render(visual);
        render.Freeze();
        return render;
    }

    public void Draw(DrawingContext dc, IReadOnlyList<Mark> marks, Mark? selected = null)
    {
        var area = new Rect(0, 0, Width, Height);
        var redactions = marks.Where(mark => mark.Tool == Tool.Redact).Select(RedactionBounds).ToArray();
        if (!redactions.SequenceEqual(filterRedactions))
        {
            effects.Clear();
            filterRedactions = redactions;
        }
        dc.PushClip(new RectangleGeometry(area));
        dc.DrawImage(image, area);
        foreach (var mark in marks.Where(mark => mark.Tool is Tool.Blur or Tool.Pixelate))
        {
            var key = mark with { Id = Guid.Empty, Tint = 0, Text = "", Points = Array.Empty<Pixel>() };
            if (!effects.TryGetValue(key, out var filtered))
            {
                if (effects.Count >= 8) effects.Clear();
                if (Filter(mark) is not { } result) continue;
                filtered = effects[key] = result;
            }
            dc.DrawImage(filtered.Image, filtered.Bounds);
        }

        var spotlights = marks.Where(mark => mark.Tool == Tool.Spotlight).ToArray();
        if (spotlights.Length > 0)
        {
            Geometry holes = Geometry.Empty;
            foreach (var mark in spotlights)
                holes = Geometry.Combine(holes, new RectangleGeometry(Bounds(mark)), GeometryCombineMode.Union, null);
            var opacity = (byte)Math.Clamp(45 + spotlights[^1].Width * 7, 45, 235);
            dc.DrawGeometry(new SolidColorBrush(Color.FromArgb(opacity, 0, 0, 0)), null,
                new CombinedGeometry(GeometryCombineMode.Exclude, new RectangleGeometry(area), holes));
        }

        foreach (var box in redactions) dc.DrawRectangle(Brushes.Black, null, box);

        var number = 0;
        foreach (var mark in marks)
            DrawMark(dc, mark, mark.Tool == Tool.Counter ? ++number : 0);
        if (selected is not null)
        {
            var box = HitBounds(selected);
            box.Inflate(4, 4);
            dc.DrawRectangle(null, new Pen(Brushes.White, 3), box);
            dc.DrawRectangle(null, new Pen(Accent(), 2) { DashStyle = DashStyles.Dash }, box);
        }
        dc.Pop();

        var (notes, height) = Notes(marks);
        if (notes.Count == 0) return;
        // The notes column: each counter's number in its own color, then its note, as on macOS.
        dc.DrawRectangle(Brushes.White, null, new Rect(Width, 0, 320, Math.Max(Height, height)));
        dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(229, 229, 229)), null, new Rect(Width, 0, 1, Math.Max(Height, height)));
        var y = 16d;
        foreach (var note in notes)
        {
            var row = Math.Max(NoteDisc * 2, note.Text.Height);
            if (selected?.Id == note.Mark.Id)
                dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromRgb(232, 241, 253)), null, new Rect(Width + 8, y - 5, 304, row + 10), 6, 6);
            var tint = Color.FromRgb((byte)(note.Mark.Tint >> 16), (byte)(note.Mark.Tint >> 8), (byte)note.Mark.Tint);
            var center = new Point(Width + 20 + NoteDisc, y + NoteDisc);
            dc.DrawEllipse(new SolidColorBrush(tint), null, center, NoteDisc, NoteDisc);
            var digits = Label(note.Number.ToString(CultureInfo.CurrentUICulture), 13, Light(note.Mark.Tint) ? Brushes.Black : Brushes.White, FontWeights.SemiBold);
            dc.DrawText(digits, center - new Vector(digits.Width / 2, digits.Height / 2));
            dc.DrawText(note.Text, new Point(Width + 20 + NoteDisc * 2 + 10, y + Math.Max(0, (NoteDisc * 2 - note.Lines) / 2)));
            y += row + 14;
        }
    }

    public Mark? Hit(IReadOnlyList<Mark> marks, Point point, double tolerance)
    {
        if (point.X >= Width)
        {
            var (notes, _) = Notes(marks);
            var y = 16d;
            foreach (var note in notes)
            {
                if (point.Y >= y - 4 && point.Y <= y + note.Text.Height + 8) return note.Mark;
                y += note.Text.Height + 12;
            }
            return null;
        }
        for (var index = marks.Count - 1; index >= 0; index--)
        {
            var mark = marks[index];
            var radius = mark.Width / 2 + tolerance;
            if (mark.Tool is Tool.Line or Tool.Arrow or Tool.Draw)
            {
                var points = mark.Tool == Tool.Draw ? mark.Points : new[] { mark.Start, mark.End };
                for (var i = 1; i < points.Length; i++)
                {
                    var start = Position(points[i - 1]);
                    var delta = Position(points[i]) - start;
                    var amount = delta.LengthSquared == 0 ? 0 : Math.Clamp(Vector.Multiply(point - start, delta) / delta.LengthSquared, 0, 1);
                    if ((point - (start + delta * amount)).Length <= radius) return mark;
                }
                continue;
            }
            var bounds = HitBounds(mark);
            bounds.Inflate(radius, radius);
            if (bounds.Contains(point)) return mark;
        }
        return null;
    }

    private static void DrawMark(DrawingContext dc, Mark mark, int number)
    {
        var start = Position(mark.Start);
        var end = Position(mark.End);
        var box = Bounds(mark);
        var tint = Color.FromRgb((byte)(mark.Tint >> 16), (byte)(mark.Tint >> 8), (byte)mark.Tint);
        var brush = new SolidColorBrush(tint);
        var pen = new Pen(brush, mark.Width) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
        switch (mark.Tool)
        {
            case Tool.Arrow:
                dc.DrawLine(pen, start, end);
                var vector = start - end;
                if (vector.Length < 1) break;
                vector.Normalize();
                var side = new Vector(-vector.Y, vector.X);
                var length = Math.Max(12, mark.Width * 4);
                dc.DrawLine(pen, end, end + vector * length + side * (length / 2));
                dc.DrawLine(pen, end, end + vector * length - side * (length / 2));
                break;
            case Tool.Line:
                dc.DrawLine(pen, start, end);
                break;
            case Tool.Rectangle:
                dc.DrawRectangle(null, pen, box);
                break;
            case Tool.Ellipse:
                dc.DrawEllipse(null, pen, new Point(box.Left + box.Width / 2, box.Top + box.Height / 2), box.Width / 2, box.Height / 2);
                break;
            case Tool.Fill:
                dc.DrawRectangle(brush, null, box);
                break;
            case Tool.Highlight:
                tint.A = 105;
                dc.DrawRectangle(new SolidColorBrush(tint), null, box);
                break;
            case Tool.Draw:
                if (mark.Points.Length < 2) break;
                var path = new StreamGeometry();
                using (var writer = path.Open())
                {
                    writer.BeginFigure(Position(mark.Points[0]), false, false);
                    writer.PolyLineTo(mark.Points.Skip(1).Select(Position).ToArray(), true, false);
                }
                dc.DrawGeometry(null, pen, path);
                break;
            case Tool.Text:
                dc.DrawText(Label(mark.Text, TextSize(mark), brush), start);
                break;
            case Tool.Counter:
                var radius = CounterRadius(mark);
                dc.DrawEllipse(brush, new Pen(Brushes.White, 2), start, radius, radius);
                var label = Label(number.ToString(CultureInfo.CurrentUICulture), radius * 1.05, Light(mark.Tint) ? Brushes.Black : Brushes.White, FontWeights.SemiBold);
                dc.DrawText(label, start - new Vector(label.Width / 2, label.Height / 2));
                break;
        }
    }

    private (BitmapSource Image, Rect Bounds)? Filter(Mark mark)
    {
        var bounds = Rect.Intersect(Bounds(mark), new Rect(0, 0, Width, Height));
        if (bounds.IsEmpty || bounds.Width < 1 || bounds.Height < 1) return null;
        var x = (int)Math.Floor(bounds.Left);
        var y = (int)Math.Floor(bounds.Top);
        var w = (int)Math.Ceiling(bounds.Right) - x;
        var h = (int)Math.Ceiling(bounds.Bottom) - y;
        var row = checked(w * 4);
        var pixels = new byte[checked(row * h)];
        var source = new FormatConvertedBitmap(DesktopCapture.Crop(image, new Int32Rect(x, y, w, h)), PixelFormats.Pbgra32, null, 0);
        source.CopyPixels(pixels, row, 0);
        // A blur or pixelation can spread pixels beyond a redaction. Mask the inputs as well.
        foreach (var redaction in filterRedactions)
        {
            var covered = Rect.Intersect(redaction, new Rect(x, y, w, h));
            if (covered.IsEmpty) continue;
            for (var iy = (int)covered.Top - y; iy < (int)covered.Bottom - y; iy++)
                for (var ix = (int)covered.Left - x; ix < (int)covered.Right - x; ix++)
                {
                    var offset = iy * row + ix * 4;
                    pixels[offset] = pixels[offset + 1] = pixels[offset + 2] = 0;
                    pixels[offset + 3] = 255;
                }
        }
        var strength = Math.Clamp((int)Math.Round(mark.Width * 2), 2, 64);
        if (mark.Tool == Tool.Pixelate)
        {
            for (var top = 0; top < h; top += strength)
                for (var left = 0; left < w; left += strength)
                {
                    var bottom = Math.Min(top + strength, h);
                    var right = Math.Min(left + strength, w);
                    for (var channel = 0; channel < 4; channel++)
                    {
                        var sum = 0;
                        for (var iy = top; iy < bottom; iy++)
                            for (var ix = left; ix < right; ix++)
                                sum += pixels[iy * row + ix * 4 + channel];
                        var average = (byte)(sum / ((bottom - top) * (right - left)));
                        for (var iy = top; iy < bottom; iy++)
                            for (var ix = left; ix < right; ix++)
                                pixels[iy * row + ix * 4 + channel] = average;
                    }
                }
        }
        else
        {
            var buffer = new byte[pixels.Length];
            BoxPass(pixels, buffer, h, w, row, 4, strength);
            BoxPass(buffer, pixels, w, h, 4, row, strength);
        }
        var filtered = BitmapSource.Create(w, h, 96, 96, PixelFormats.Pbgra32, null, pixels, row);
        filtered.Freeze();
        return (filtered, new Rect(x, y, w, h));
    }

    private static void BoxPass(byte[] input, byte[] output, int lines, int length, int lineStep, int step, int radius)
    {
        var span = radius * 2 + 1;
        for (var line = 0; line < lines; line++)
            for (var channel = 0; channel < 4; channel++)
            {
                var offset = line * lineStep + channel;
                var sum = 0;
                for (var i = -radius; i <= radius; i++) sum += input[offset + Math.Clamp(i, 0, length - 1) * step];
                for (var i = 0; i < length; i++)
                {
                    output[offset + i * step] = (byte)(sum / span);
                    sum -= input[offset + Math.Max(0, i - radius) * step];
                    sum += input[offset + Math.Min(length - 1, i + radius + 1) * step];
                }
            }
    }

    private const double NoteDisc = 12;

    private static (List<(Mark Mark, int Number, FormattedText Text, double Lines)> Notes, int Height) Notes(IReadOnlyList<Mark> marks)
    {
        var notes = new List<(Mark, int, FormattedText, double)>();
        var number = 0;
        var height = 16d;
        foreach (var mark in marks)
        {
            if (mark.Tool != Tool.Counter) continue;
            number++;
            if (string.IsNullOrWhiteSpace(mark.Text)) continue;
            var label = Label(mark.Text, 16, new SolidColorBrush(Color.FromRgb(20, 20, 20)));
            var line = label.Height;
            label.MaxTextWidth = 320 - 20 - NoteDisc * 2 - 10 - 16;
            height += Math.Max(NoteDisc * 2, label.Height) + 14;
            notes.Add((mark, number, label, line));
        }
        return (notes, (int)Math.Ceiling(height + 4));
    }

    private static bool Light(uint tint) =>
        0.299 * (byte)(tint >> 16) + 0.587 * (byte)(tint >> 8) + 0.114 * (byte)tint > 186;

    private static Brush Accent() =>
        Application.Current?.TryFindResource("AccentFillColorDefaultBrush") as Brush ?? SystemParameters.WindowGlassBrush;

    public static Rect Bounds(Mark mark) => new(Position(mark.Start), Position(mark.End));
    private static Rect RedactionBounds(Mark mark)
    {
        var box = Bounds(mark);
        return new Rect(new Point(Math.Floor(box.Left), Math.Floor(box.Top)), new Point(Math.Ceiling(box.Right), Math.Ceiling(box.Bottom)));
    }
    public static Point Position(Pixel point) => new(point.X, point.Y);
    public static Pixel Coordinate(Point point) => new(point.X, point.Y);
    private static double TextSize(Mark mark) => Math.Max(16, 10 + mark.Width * 4);
    private static double CounterRadius(Mark mark) => Math.Max(13, 10 + mark.Width);
    private static FormattedText Label(string text, double size, Brush brush, FontWeight? weight = null) =>
        new(text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight,
            new Typeface(new FontFamily("Segoe UI"), FontStyles.Normal, weight ?? FontWeights.Normal, FontStretches.Normal), size, brush, 1);

    private static Rect HitBounds(Mark mark)
    {
        var start = Position(mark.Start);
        if (mark.Tool == Tool.Text)
        {
            var label = Label(mark.Text, TextSize(mark), Brushes.Black);
            return new Rect(start, new Size(label.Width, label.Height));
        }
        if (mark.Tool == Tool.Counter)
        {
            var radius = CounterRadius(mark);
            return new Rect(start.X - radius, start.Y - radius, radius * 2, radius * 2);
        }
        var rect = Bounds(mark);
        foreach (var point in mark.Points) rect.Union(Position(point));
        return rect;
    }
}
