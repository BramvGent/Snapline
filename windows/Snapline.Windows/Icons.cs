using System;
using System.Collections.Generic;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Shapes;

namespace Snapline.Windows;

// Line icons drawn on a 16 point grid, so tools and actions read as one family at any size.
// They take the foreground of whatever control hosts them, so they follow hover, selection and theme.
internal static class Icons
{
    // Filled parts are painted and stroked so their corners round like the outlines; Solid parts are painted only.
    private sealed record Part(string Data, bool Filled = false, bool Dashed = false, bool Solid = false);

    private const string Corners = "M2,5.5 V3.5 Q2,2 3.5,2 H5.5 M10.5,2 H12.5 Q14,2 14,3.5 V5.5 M14,10.5 V12.5 Q14,14 12.5,14 H10.5 M5.5,14 H3.5 Q2,14 2,12.5 V10.5";
    private const string Window = "M3.5,2.5 H12.5 Q14,2.5 14,4 V12 Q14,13.5 12.5,13.5 H3.5 Q2,13.5 2,12 V4 Q2,2.5 3.5,2.5 Z M2,5.6 H14";
    private const string WindowDots = "M3.75,4.05 A0.55,0.55 0 1 1 3.76,4.05 Z M5.45,4.05 A0.55,0.55 0 1 1 5.46,4.05 Z M7.15,4.05 A0.55,0.55 0 1 1 7.16,4.05 Z";

    // Each drawing follows the SF Symbol the macOS version uses for the same command (named in the comment),
    // so a tool or action looks the same on both platforms.
    private static readonly Dictionary<string, Part[]> Shapes = new()
    {
        // Tools
        ["select"] = [new("M4.2,1.9 V12.9 L6.9,10.4 L8.8,14.3 L10.6,13.5 L8.8,9.7 L12.4,9.6 Z")], // cursorarrow
        ["arrow"] = [new("M3.8,12.2 L12,4 M5.6,4 H12 V10.4")], // arrow.up.right
        ["rectangle"] = [new("M3.6,3.6 H12.4 Q14.2,3.6 14.2,5.4 V10.6 Q14.2,12.4 12.4,12.4 H3.6 Q1.8,12.4 1.8,10.6 V5.4 Q1.8,3.6 3.6,3.6 Z")], // rectangle
        ["ellipse"] = [new("M2,8 A6,6 0 1 1 14,8 A6,6 0 1 1 2,8 Z")], // circle
        ["line"] = [new("M3,13 L13,3")], // line.diagonal
        ["fill"] = [new("M3.6,3.6 H12.4 Q14.2,3.6 14.2,5.4 V10.6 Q14.2,12.4 12.4,12.4 H3.6 Q1.8,12.4 1.8,10.6 V5.4 Q1.8,3.6 3.6,3.6 Z", Filled: true)], // rectangle.fill
        ["highlight"] = [new("M10.2,1.8 L14.2,5.8 L8.6,11.4 L4.6,7.4 Z M6.2,9 L10.2,5"), new("M4.6,7.4 L3.4,10.9 L5.1,12.6 L8.6,11.4 M3.4,10.9 L1.9,14.1 L5.1,12.6")], // highlighter
        ["spotlight"] = [new("M8,1.2 V2.7 M4.3,2.2 L5.1,3.4 M11.7,2.2 L10.9,3.4"), // flashlight.on.fill
            new("F0 M4.3,4.9 H11.7 Q12.2,4.9 12,5.4 L10.4,8.4 V13.8 Q10.4,14.9 9.3,14.9 H6.7 Q5.6,14.9 5.6,13.8 V8.4 L4,5.4 Q3.8,4.9 4.3,4.9 Z M7.25,10.6 A0.75,0.75 0 1 0 8.75,10.6 A0.75,0.75 0 1 0 7.25,10.6 Z", Solid: true)],
        ["counter"] = [new("M2,8 A6,6 0 1 1 14,8 A6,6 0 1 1 2,8 Z"), new("M6.9,4.9 L6.2,11.1 M9.8,4.9 L9.1,11.1 M5,6.8 H11.1 M4.8,9.2 H10.9")], // number.circle
        ["draw"] = [new("M1.8,10.6 C3.2,6.2 5.6,2.6 6.8,3.6 C8.1,4.7 3.9,11.4 5.4,12.3 C6.8,13.2 9,6.1 10.6,6.4 C12,6.7 9.6,11.6 11,12 C12,12.3 13.2,10.6 14.2,9.4")], // scribble
        ["text"] = [new("M1.6,12.8 L5.2,3.4 L8.8,12.8 M2.9,9.6 H7.5"), new("M10.2,10.4 A1.85,2.15 0 1 0 13.9,10.4 A1.85,2.15 0 1 0 10.2,10.4 Z M13.9,8 V12.8")], // textformat
        ["blur"] = [new(Dots(), Solid: true)], // aqi.medium
        ["pixelate"] = [new(Squares(), Solid: true)], // squareshape.split.3x3
        ["redact"] = [new("M8,1.8 C8,1.8 3.2,7.2 3.2,10.2 A4.8,4.8 0 0 0 12.8,10.2 C12.8,7.2 8,1.8 8,1.8 Z"), // drop.halffull
            new("M3.3,10.4 H12.7 A4.7,4.7 0 0 1 3.3,10.4 Z", Filled: true)],

        // Capture and file commands
        ["captureArea"] = [new("M3.5,3 H12.5 Q14,3 14,4.5 V11.5 Q14,13 12.5,13 H3.5 Q2,13 2,11.5 V4.5 Q2,3 3.5,3 Z", Dashed: true)], // rectangle.dashed
        ["captureWindow"] = [new(Window), new(WindowDots, Solid: true)], // macwindow
        ["editor"] = [new(Window), new(WindowDots, Solid: true)], // macwindow (Open in Editor)
        ["captureScreen"] = [new("M2.8,2.4 H13.2 Q14.4,2.4 14.4,3.6 V9.8 Q14.4,11 13.2,11 H2.8 Q1.6,11 1.6,9.8 V3.6 Q1.6,2.4 2.8,2.4 Z M8,11 V13.6 M5,13.6 H11")], // display
        ["openImage"] = [new("M8,12 H3 Q1.8,12 1.8,10.8 V3.6 Q1.8,2.4 3,2.4 H11.4 Q12.6,2.4 12.6,3.6 V7.6"), new("M1.9,10.2 L5,7.2 L7.6,9.6"), // photo.badge.plus
            new("M9.6,5.2 A0.9,0.9 0 1 1 9.61,5.2 Z", Filled: true), new("M12.3,9.6 V14.6 M9.8,12.1 H14.8")],
        ["copy"] = [new("M3.5,4.6 H9.9 Q11.4,4.6 11.4,6.1 V13 Q11.4,14.5 9.9,14.5 H3.5 Q2,14.5 2,13 V6.1 Q2,4.6 3.5,4.6 Z"), // doc.on.doc
            new("M4.8,4.6 V3 Q4.8,1.5 6.3,1.5 H12.5 Q14,1.5 14,3 V9.9 Q14,11.4 12.5,11.4 H11.4")],
        ["save"] = [new("M5.4,5.6 H4 Q2.5,5.6 2.5,7.1 V12.9 Q2.5,14.4 4,14.4 H12 Q13.5,14.4 13.5,12.9 V7.1 Q13.5,5.6 12,5.6 H10.6"), new("M8,1.4 V10.2 M5.3,7.6 L8,10.3 L10.7,7.6")], // square.and.arrow.down
        ["inspector"] = [new("M3.5,2.5 H12.5 Q14,2.5 14,4 V12 Q14,13.5 12.5,13.5 H3.5 Q2,13.5 2,12 V4 Q2,2.5 3.5,2.5 Z M10,2.5 V13.5"), new("M11.4,5 H12.5 M11.4,7 H12.5 M11.4,9 H12.5")], // sidebar.trailing
        ["folder"] = [new("M2,4.2 Q2,3 3.2,3 H6.1 L7.5,4.6 H12.8 Q14,4.6 14,5.8 V11.8 Q14,13 12.8,13 H3.2 Q2,13 2,11.8 Z M2,6.6 H14")], // folder

        // Library, settings and editing
        ["grid"] = [new("M3.5,2.2 H5.7 Q6.9,2.2 6.9,3.4 V5.7 Q6.9,6.9 5.7,6.9 H3.4 Q2.2,6.9 2.2,5.7 V3.4 Q2.2,2.2 3.4,2.2 Z M10.3,2.2 H12.6 Q13.8,2.2 13.8,3.4 V5.7 Q13.8,6.9 12.6,6.9 H10.3 Q9.1,6.9 9.1,5.7 V3.4 Q9.1,2.2 10.3,2.2 Z M3.4,9.1 H5.7 Q6.9,9.1 6.9,10.3 V12.6 Q6.9,13.8 5.7,13.8 H3.4 Q2.2,13.8 2.2,12.6 V10.3 Q2.2,9.1 3.4,9.1 Z M10.3,9.1 H12.6 Q13.8,9.1 13.8,10.3 V12.6 Q13.8,13.8 12.6,13.8 H10.3 Q9.1,13.8 9.1,12.6 V10.3 Q9.1,9.1 10.3,9.1 Z")], // square.grid.2x2
        ["settings"] = [new(Gear())], // gearshape
        ["search"] = [new("M2.4,6.8 A4.4,4.4 0 1 1 11.2,6.8 A4.4,4.4 0 1 1 2.4,6.8 Z M10,10 L13.9,13.9")], // magnifyingglass
        ["copyText"] = [new(Corners), new("M5,6 H11 M5,8 H11 M5,10 H9")], // text.viewfinder
        ["viewfinder"] = [new(Corners), new(CameraBody), new(Lens)], // camera.viewfinder
        ["camera"] = [new(Corners), new(CameraBody), new(Lens)], // camera.viewfinder (Capture settings)
        ["photo"] = [new("M3.2,2.8 H12.8 Q14,2.8 14,4 V12 Q14,13.2 12.8,13.2 H3.2 Q2,13.2 2,12 V4 Q2,2.8 3.2,2.8 Z"), new("M2,11 L5.6,7.4 L8.4,10 L10.2,8.4 L14,11.6"), // photo
            new("M10.3,5.8 A1,1 0 1 1 10.31,5.8 Z", Filled: true)],
        ["keyboard"] = [new("M2.8,3.8 H13.2 Q14.5,3.8 14.5,5.1 V10.9 Q14.5,12.2 13.2,12.2 H2.8 Q1.5,12.2 1.5,10.9 V5.1 Q1.5,3.8 2.8,3.8 Z"), // keyboard
            new("M4.1,6.4 H4.3 M6.1,6.4 H6.3 M8.1,6.4 H8.3 M10.1,6.4 H10.3 M12,6.4 H12.2 M4.1,8.2 H4.3 M12,8.2 H12.2 M5.3,10.1 H10.7")],
        ["trash"] = [new("M2.4,4.1 H13.6 M6,4.1 V2.9 Q6,2 6.9,2 H9.1 Q10,2 10,2.9 V4.1 M3.8,4.1 L4.6,12.9 Q4.7,14.2 6,14.2 H10 Q11.3,14.2 11.4,12.9 L12.2,4.1")], // trash
        ["pin"] = [new("M5.3,1.9 H10.7 M6.6,1.9 V6.1 L4.4,9 H11.6 L9.4,6.1 V1.9 M8,9 V14.6")], // pin
        ["undo"] = [new("M5.4,3.4 L2.4,6.4 L5.4,9.4 M2.4,6.4 H9.9 A3.6,3.6 0 0 1 9.9,13.6 H6.6")], // arrow.uturn.backward
        ["redo"] = [new("M10.6,3.4 L13.6,6.4 L10.6,9.4 M13.6,6.4 H6.1 A3.6,3.6 0 0 0 6.1,13.6 H9.4")], // arrow.uturn.forward
        ["close"] = [new("M4.2,4.2 L11.8,11.8 M11.8,4.2 L4.2,11.8")], // xmark
        ["check"] = [new("M3,8.6 L6.4,12 L13,4.4")], // checkmark
        ["add"] = [new("M8,2.8 V13.2 M2.8,8 H13.2")], // plus
    };

    private const string CameraBody = "M5.2,6.5 H6.3 L6.9,5.5 H9.1 L9.7,6.5 H10.8 Q11.4,6.5 11.4,7.1 V10.4 Q11.4,11 10.8,11 H5.2 Q4.6,11 4.6,10.4 V7.1 Q4.6,6.5 5.2,6.5 Z";
    private const string Lens = "M6.8,8.7 A1.2,1.2 0 1 1 9.2,8.7 A1.2,1.2 0 1 1 6.8,8.7 Z";

    internal static IEnumerable<string> Names => Shapes.Keys;

    public static FrameworkElement Make(string name, double size = 16, double weight = 1.3)
    {
        var canvas = new Grid { Width = 16, Height = 16 };
        foreach (var part in Shapes[name])
        {
            var path = new Path
            {
                Data = Geometry.Parse(part.Data), StrokeThickness = weight, StrokeLineJoin = PenLineJoin.Round,
                StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, SnapsToDevicePixels = false
            };
            var ink = new Binding { Path = new PropertyPath(TextElement.ForegroundProperty), RelativeSource = RelativeSource.Self };
            if (!part.Solid) path.SetBinding(Shape.StrokeProperty, ink);
            if (part.Filled || part.Solid) path.SetBinding(Shape.FillProperty, ink);
            if (part.Dashed) { path.StrokeDashArray = [1.4, 1.3]; path.StrokeDashCap = PenLineCap.Round; }
            canvas.Children.Add(path);
        }
        return new Viewbox { Child = canvas, Width = size, Height = size, IsHitTestVisible = false };
    }

    // Icon then label, for buttons that need words as well as a symbol.
    public static FrameworkElement Labeled(string icon, string label, double size = 16, double gap = 8)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        row.Children.Add(Make(icon, size));
        row.Children.Add(new TextBlock { Text = label, Margin = new Thickness(gap, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center });
        return row;
    }

    // Nine small squares with gaps, rounded where they meet the outside edge.
    private static string Squares()
    {
        var data = new StringBuilder();
        const double size = 3.6, step = 4.2, start = 1.8, r = 0.9;
        for (var row = 0; row < 3; row++)
            for (var column = 0; column < 3; column++)
            {
                double x = start + column * step, y = start + row * step;
                FormattableString square = $"M{x + r},{y} H{x + size - r} Q{x + size},{y} {x + size},{y + r} V{y + size - r} Q{x + size},{y + size} {x + size - r},{y + size} H{x + r} Q{x},{y + size} {x},{y + size - r} V{y + r} Q{x},{y} {x + r},{y} Z ";
                data.Append(FormattableString.Invariant(square));
            }
        return data.ToString();
    }

    // Eight rounded teeth around a ring, with the center hole.
    private static string Gear()
    {
        var data = new StringBuilder();
        const int teeth = 8;
        const double outer = 6.5, inner = 5.0, hole = 2.1;
        for (var i = 0; i < teeth; i++)
        {
            var a = i * 2 * Math.PI / teeth;
            var points = new[] { (a - 0.30, inner), (a - 0.17, outer), (a + 0.17, outer), (a + 0.30, inner), (a + 2 * Math.PI / teeth - 0.30, inner) };
            foreach (var (angle, radius) in points)
            {
                var (x, y) = (8 + radius * Math.Sin(angle), 8 - radius * Math.Cos(angle));
                FormattableString point = $"{(data.Length == 0 ? "M" : "L")}{x:0.###},{y:0.###} ";
                data.Append(FormattableString.Invariant(point));
            }
        }
        data.Append("Z ");
        FormattableString center = $"M{8 - hole},8 A{hole},{hole} 0 1 1 {8 + hole},8 A{hole},{hole} 0 1 1 {8 - hole},8 Z";
        data.Append(FormattableString.Invariant(center));
        return data.ToString();
    }

    // Halftone dots, larger toward the middle, like the air-quality symbol macOS uses for Blur.
    private static string Dots()
    {
        var data = new StringBuilder();
        foreach (var (x, y) in new[] { (3.5, 3.5), (8, 3.5), (12.5, 3.5), (3.5, 8), (8, 8), (12.5, 8), (3.5, 12.5), (8, 12.5), (12.5, 12.5) })
        {
            var corner = x != 8 && y != 8;
            var radius = x == 8 && y == 8 ? 2.1 : corner ? 0.75 : 1.35;
            FormattableString circle = $"M{x - radius},{y} A{radius},{radius} 0 1 1 {x + radius},{y} A{radius},{radius} 0 1 1 {x - radius},{y} Z ";
            data.Append(FormattableString.Invariant(circle));
        }
        return data.ToString();
    }
}
