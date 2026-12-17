using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;

namespace Snapline.Windows;

internal sealed record ToolInfo(Tool Tool, string Icon, string Label, Key Key, string Hint)
{
    public string Tip => $"{Label} ({Key})";
    public string StatusHint => $"{Label} ({Key}): {char.ToLowerInvariant(Hint[0])}{Hint[1..]}";
}

// The capture on its stage with the tool dock floating over it. The editor window adds an inspector beside it;
// quick markup puts the dock under the capture and adds its own controls to the end of the dock.
internal sealed class EditorPane : Grid
{
    public static readonly ToolInfo[] Tools =
    [
        new(Tool.Select, "select", "Select", Key.V, "Click a mark to select it, drag to move it"),
        new(Tool.Arrow, "arrow", "Arrow", Key.A, "Drag from the tail to the point"),
        new(Tool.Rectangle, "rectangle", "Rectangle", Key.R, "Drag to outline an area"),
        new(Tool.Ellipse, "ellipse", "Ellipse", Key.O, "Drag to circle an area"),
        new(Tool.Line, "line", "Line", Key.L, "Drag to draw a straight line"),
        new(Tool.Fill, "fill", "Fill", Key.F, "Drag to cover an area with color"),
        new(Tool.Highlight, "highlight", "Highlight", Key.H, "Drag over what you want to stand out"),
        new(Tool.Spotlight, "spotlight", "Spotlight", Key.S, "Drag around what matters to dim everything else. Line width sets how dark"),
        new(Tool.Counter, "counter", "Counter", Key.N, "Click to place the next number and type its note"),
        new(Tool.Draw, "draw", "Draw", Key.D, "Drag to draw freehand"),
        new(Tool.Text, "text", "Text", Key.T, "Click where the text should start, then type. Double-click text with Select to change it"),
        new(Tool.Blur, "blur", "Blur", Key.B, "Drag to blur an area. Line width sets the strength"),
        new(Tool.Pixelate, "pixelate", "Pixelate", Key.P, "Drag to pixelate an area. Line width sets the block size"),
        new(Tool.Redact, "redact", "Redact", Key.X, "Drag to black out an area for good"),
    ];

    // Annotation colors are fixed values, so an exported image looks the same in light and dark mode.
    public static readonly (string Name, uint Value)[] Swatches =
    [
        ("Red", 0xffff3b30), ("Orange", 0xffff9500), ("Yellow", 0xffffcc00), ("Green", 0xff34c759), ("Blue", 0xff007aff),
        ("Purple", 0xffaf52de), ("Pink", 0xffff2d55), ("Black", 0xff1c1c1e), ("White", 0xffffffff)
    ];

    private readonly Dictionary<Tool, ToggleButton> buttons = new();
    private readonly DrawingSurface surface;
    private readonly ScaleTransform pixelScale = new(1, 1);
    private readonly MarkupRenderer renderer;
    private readonly Capture capture;
    private readonly List<Pixel> stroke = new();
    private readonly Button undoButton;
    private readonly Button redoButton;
    private readonly Popup textEditor;
    private readonly TextBox textInput;
    private readonly Button textDelete;
    private Mark? textTarget;
    private bool textCanceled;
    private Tool tool;
    private uint tint = Swatches[0].Value;
    private double weight = 4;
    private Guid? selected;
    private Mark? draft;
    private Point? start;

    public event Action? Changed;
    public event Action? StateChanged;
    public int ImageWidth => renderer.Width;
    public int ImageHeight => renderer.Height;
    public Size CanvasSize => renderer.Measure(capture.Record.Marks);
    public Tool CurrentTool => tool;
    public ToolInfo CurrentToolInfo => Tools.First(item => item.Tool == tool);
    public bool HasSelection => Selected is not null;
    public bool CanUndo => capture.CanUndo;
    public bool CanRedo => capture.CanRedo;
    public StackPanel DockTrailing { get; } = new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
    public System.Windows.Media.Imaging.BitmapSource Flatten() { FinishText(); return renderer.Flatten(capture.Record.Marks); }
    public System.Windows.Media.Imaging.BitmapSource Snapshot() => renderer.Flatten(capture.Record.Marks);

    public uint Tint
    {
        get => tint;
        set { if (tint == value) return; tint = value; ApplyStyle(); StateChanged?.Invoke(); }
    }

    public double Weight
    {
        get => weight;
        set { if (weight == value) return; weight = value; ApplyStyle(); StateChanged?.Invoke(); }
    }

    public EditorPane(Capture capture, bool quickMarkup = false)
    {
        this.capture = capture;
        renderer = new MarkupRenderer(capture.Original);
        surface = new DrawingSurface(this) { Focusable = true, Cursor = Cursors.Arrow, LayoutTransform = pixelScale, FocusVisualStyle = null };
        RenderOptions.SetBitmapScalingMode(surface, BitmapScalingMode.HighQuality);

        // The shadow is drawn by a sibling rather than an effect on the capture, so the pixels stay sharp.
        var viewport = new Viewbox { Child = surface, StretchDirection = StretchDirection.DownOnly };
        var shadow = new Border { Background = Brushes.White, Effect = new DropShadowEffect { BlurRadius = 28, ShadowDepth = 5, Direction = 270, Opacity = 0.26 } };
        var frame = new Grid { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        frame.Children.Add(shadow);
        frame.Children.Add(viewport);
        frame.Children.Add(new Border { BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(Color.FromArgb(36, 0, 0, 0)), IsHitTestVisible = false });

        var tools = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var item in Tools)
        {
            var button = new ToggleButton { Content = Icons.Make(item.Icon), ToolTip = item.Tip };
            button.SetResourceReference(StyleProperty, "DockButton");
            System.Windows.Automation.AutomationProperties.SetName(button, item.Label);
            button.Click += (_, _) => { SetTool(item.Tool); surface.Focus(); };
            buttons.Add(item.Tool, button);
            tools.Children.Add(button);
        }
        tools.Children.Add(DockDivider());
        undoButton = DockAction("undo", "Undo (Ctrl+Z)", () => Undo());
        redoButton = DockAction("redo", "Redo (Ctrl+Shift+Z)", () => Undo(true));
        tools.Children.Add(undoButton);
        tools.Children.Add(redoButton);
        tools.Children.Add(DockTrailing);
        var dock = new Border { Child = tools, Padding = new Thickness(5) };
        dock.SetResourceReference(StyleProperty, "FloatingPanel");
        var dockFit = new Viewbox { Child = dock, StretchDirection = StretchDirection.DownOnly, Margin = new Thickness(12, 0, 12, 18),
            VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Center };

        if (quickMarkup)
        {
            RowDefinitions.Add(new RowDefinition());
            RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            dockFit.Margin = new Thickness(0, 18, 0, 0);
            SetRow(dockFit, 1);
        }
        else
        {
            SetResourceReference(BackgroundProperty, "SolidBackgroundFillColorSecondaryBrush");
            frame.Margin = new Thickness(36, 32, 36, 86);
            ClipToBounds = true;
        }
        Children.Add(frame);
        Children.Add(dockFit);

        textInput = new TextBox { MinWidth = 220, MaxWidth = 380, MaxLength = 2000, TextWrapping = TextWrapping.Wrap, BorderThickness = new Thickness(0),
            Background = Brushes.Transparent, VerticalContentAlignment = VerticalAlignment.Center, AcceptsReturn = false };
        textDelete = new Button { Content = Icons.Make("trash", 14), ToolTip = "Delete", Foreground = new SolidColorBrush(Color.FromRgb(0xe8, 0x3b, 0x30)) };
        textDelete.SetResourceReference(StyleProperty, "SubtleButton");
        textDelete.Click += (_, _) => { textCanceled = true; var target = textTarget; textEditor!.IsOpen = false; if (target is not null) Remove(target.Id); };
        var textRow = new DockPanel { LastChildFill = true };
        DockPanel.SetDock(textDelete, Dock.Right);
        textRow.Children.Add(textDelete);
        textRow.Children.Add(textInput);
        var textBox = new Border { Child = textRow, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(2), Padding = new Thickness(2), Margin = new Thickness(8, 4, 8, 12),
            Effect = new DropShadowEffect { BlurRadius = 14, ShadowDepth = 3, Direction = 270, Opacity = 0.25 } };
        textBox.SetResourceReference(Border.BackgroundProperty, "SolidBackgroundFillColorQuarternaryBrush");
        textBox.SetResourceReference(Border.BorderBrushProperty, "AccentFillColorDefaultBrush");
        textEditor = new Popup { Child = textBox, StaysOpen = false, AllowsTransparency = true, Placement = PlacementMode.Relative };
        Children.Add(textEditor);
        textEditor.Opened += (_, _) => { textInput.Focus(); textInput.SelectAll(); };
        textEditor.Closed += (_, _) =>
        {
            if (!textCanceled) CommitText();
            textTarget = null;
            textCanceled = false;
            surface.Focus();
        };
        textInput.PreviewKeyDown += (_, args) =>
        {
            if (args.Key == Key.Enter) { textEditor.IsOpen = false; args.Handled = true; }
            if (args.Key == Key.Escape) { textCanceled = true; textEditor.IsOpen = false; args.Handled = true; }
        };

        surface.MouseLeftButtonDown += StartMark;
        surface.MouseMove += MoveMark;
        surface.MouseLeftButtonUp += EndMark;
        surface.LostMouseCapture += (_, _) =>
        {
            if (start is null) return;
            start = null;
            draft = null;
            Refresh();
        };
        Loaded += (_, _) => UpdatePixelScale();
        SetTool(Tool.Select);
        Refresh();
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        UpdatePixelScale();
    }

    // Captures are in physical pixels; showing them at one pixel per pixel keeps a small selection crisp instead of blown up.
    private void UpdatePixelScale()
    {
        var dpi = VisualTreeHelper.GetDpi(this);
        pixelScale.ScaleX = 1 / dpi.DpiScaleX;
        pixelScale.ScaleY = 1 / dpi.DpiScaleY;
    }

    public static Button MakeButton(string label, Action click, string? tooltip = null)
    {
        var button = new Button { Content = label, ToolTip = tooltip, Margin = new Thickness(3, 0, 3, 0), Padding = new Thickness(12, 5, 12, 6) };
        button.Click += (_, _) => click();
        return button;
    }

    public static Button DockAction(string icon, string tooltip, Action click)
    {
        var button = new Button { Content = Icons.Make(icon), ToolTip = tooltip };
        button.SetResourceReference(StyleProperty, "DockButton");
        System.Windows.Automation.AutomationProperties.SetName(button, tooltip);
        button.Click += (_, _) => click();
        return button;
    }

    public static FrameworkElement DockDivider()
    {
        var line = new Border { Width = 1, Height = 20, Margin = new Thickness(6, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
        line.SetResourceReference(Border.BackgroundProperty, "DividerStrokeColorDefaultBrush");
        return line;
    }

    public bool HandleKey(KeyEventArgs args)
    {
        if (args.OriginalSource is TextBoxBase || textEditor.IsOpen) return false;
        if (Keyboard.Modifiers.HasFlag(ModifierKeys.Control))
        {
            if (args.Key == Key.Z) { Undo(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)); return true; }
            if (args.Key == Key.Y) { Undo(true); return true; }
            return false;
        }
        if (Keyboard.Modifiers != ModifierKeys.None) return false;
        if (args.Key is Key.Delete or Key.Back) { DeleteSelection(); return true; }
        if (args.Key == Key.Escape && selected is not null) { Select(null); return true; }
        var item = Tools.FirstOrDefault(tool => tool.Key == args.Key);
        if (item is null) return false;
        SetTool(item.Tool);
        return true;
    }

    public void FocusCanvas() => surface.Focus();

    public void SetTool(Tool value)
    {
        tool = value;
        foreach (var (key, button) in buttons) button.IsChecked = key == value;
        surface.Cursor = value == Tool.Select ? Cursors.Arrow : value == Tool.Text ? Cursors.IBeam : Cursors.Cross;
        if (value != Tool.Select) Select(null);
        StateChanged?.Invoke();
    }

    private void StartMark(object sender, MouseButtonEventArgs args)
    {
        surface.Focus();
        var point = args.GetPosition(surface);
        if (tool == Tool.Select)
        {
            var hit = renderer.Hit(capture.Record.Marks, point, 6);
            Select(hit);
            if (hit is null) return;
            if (args.ClickCount == 2 && (hit.Tool is Tool.Text or Tool.Counter)) { EditText(); return; }
        }
        else if (point.X >= renderer.Width || point.Y >= renderer.Height) return;

        start = point;
        stroke.Clear();
        stroke.Add(MarkupRenderer.Coordinate(point));
        Mouse.Capture(surface);
        args.Handled = true;
    }

    private void MoveMark(object sender, MouseEventArgs args)
    {
        if (start is not { } origin || args.LeftButton != MouseButtonState.Pressed) return;
        var point = args.GetPosition(surface);
        if (tool == Tool.Select)
        {
            var mark = Selected;
            if (mark is null) return;
            var delta = point - origin;
            Pixel Move(Pixel value) => new(value.X + delta.X, value.Y + delta.Y);
            draft = mark with { Start = Move(mark.Start), End = Move(mark.End), Points = mark.Points.Select(Move).ToArray() };
        }
        else
        {
            point = new Point(Math.Clamp(point.X, 0, renderer.Width), Math.Clamp(point.Y, 0, renderer.Height));
            var pixel = MarkupRenderer.Coordinate(point);
            if (tool == Tool.Draw && stroke[^1] != pixel) stroke.Add(pixel);
            draft = new Mark(Guid.Empty, tool, MarkupRenderer.Coordinate(origin), pixel, stroke.ToArray(), tint, weight, "");
        }
        surface.InvalidateVisual();
    }

    private void EndMark(object sender, MouseButtonEventArgs args)
    {
        if (start is not { } origin) return;
        var distance = (args.GetPosition(surface) - origin).Length;
        var mark = draft;
        start = null;
        draft = null;
        Mouse.Capture(null);
        if (tool is Tool.Text or Tool.Counter)
        {
            var point = MarkupRenderer.Coordinate(origin);
            mark = new Mark(Guid.NewGuid(), tool, point, point, [], tint, weight, "");
            if (tool == Tool.Counter) Replace(mark);
            OpenText(mark);
        }
        else if (mark is not null && distance >= 1)
        {
            if (tool == Tool.Select) Replace(mark);
            else Replace(mark with { Id = Guid.NewGuid(), Points = tool == Tool.Draw ? mark.Points : [] });
        }
        Refresh();
        args.Handled = true;
    }

    private Mark? Selected => capture.Record.Marks.FirstOrDefault(mark => mark.Id == selected);

    private void Select(Mark? mark)
    {
        selected = mark?.Id;
        if (mark is not null) { tint = mark.Tint; weight = mark.Width; }
        Refresh();
        StateChanged?.Invoke();
    }

    private void ApplyStyle()
    {
        if (Selected is { } mark && (mark.Tint != tint || mark.Width != weight))
        {
            if (mark.Tool == Tool.Spotlight)
                capture.Edit(capture.Record.Marks.Select(item => item.Tool == Tool.Spotlight ? item with { Tint = tint, Width = weight } : item).ToArray());
            else { Replace(mark with { Tint = tint, Width = weight }); return; }
            NotifyEdit();
        }
    }

    private void EditText()
    {
        if (Selected is { Tool: Tool.Text or Tool.Counter } mark) OpenText(mark);
    }

    private void OpenText(Mark mark)
    {
        textTarget = mark;
        textCanceled = false;
        textInput.Text = mark.Text;
        textDelete.Visibility = capture.Record.Marks.Any(item => item.Id == mark.Id) ? Visibility.Visible : Visibility.Collapsed;
        var origin = surface.TranslatePoint(MarkupRenderer.Position(mark.Start), this);
        textEditor.PlacementTarget = this;
        textEditor.HorizontalOffset = Math.Clamp(origin.X - 8, 0, Math.Max(0, ActualWidth - 260));
        textEditor.VerticalOffset = Math.Clamp(origin.Y + 14, 0, Math.Max(0, ActualHeight - 80));
        textEditor.IsOpen = true;
    }

    private void FinishText()
    {
        if (textEditor.IsOpen) textEditor.IsOpen = false;
    }

    private void CommitText()
    {
        if (textTarget is not { } mark) return;
        var text = textInput.Text.Trim();
        if (text != mark.Text && (text.Length > 0 || mark.Tool == Tool.Counter))
            Replace(mark with { Text = text });
    }

    private void Replace(Mark mark)
    {
        var marks = capture.Record.Marks;
        capture.Edit(marks.Any(item => item.Id == mark.Id)
            ? marks.Select(item => item.Id == mark.Id ? mark : item).ToArray() : [.. marks, mark]);
        Select(mark);
        NotifyEdit();
    }

    public void DeleteSelection()
    {
        if (selected is { } id) Remove(id);
    }

    private void Remove(Guid id)
    {
        if (capture.Record.Marks.All(mark => mark.Id != id)) return;
        capture.Edit(capture.Record.Marks.Where(mark => mark.Id != id).ToArray());
        Select(null);
        NotifyEdit();
    }

    public void Undo(bool redo = false)
    {
        FinishText();
        if (!(redo ? capture.Redo() : capture.Undo())) return;
        Select(Selected);
        NotifyEdit();
    }

    private System.Windows.Threading.DispatcherTimer? thumbnailTimer;

    private void NotifyEdit()
    {
        Refresh();
        ScheduleThumbnail();
        Changed?.Invoke();
        StateChanged?.Invoke();
    }

    // Rebuilt shortly after the last edit, so dragging a mark does not flatten the capture on every step.
    private void ScheduleThumbnail()
    {
        thumbnailTimer ??= new System.Windows.Threading.DispatcherTimer(TimeSpan.FromMilliseconds(450), System.Windows.Threading.DispatcherPriority.Background,
            (_, _) => { thumbnailTimer!.Stop(); UpdateThumbnail(); }, Dispatcher);
        thumbnailTimer.Stop();
        thumbnailTimer.Start();
    }

    private void UpdateThumbnail()
    {
        try
        {
            capture.UpdateThumbnail(Snapshot());
            ThumbnailUpdated?.Invoke();
        }
        catch (Exception error) when (error is OutOfMemoryException or System.Runtime.InteropServices.COMException) { }
    }

    public event Action? ThumbnailUpdated;

    private void Refresh()
    {
        var size = renderer.Measure(capture.Record.Marks);
        surface.Width = size.Width;
        surface.Height = size.Height;
        surface.InvalidateVisual();
        undoButton.IsEnabled = capture.CanUndo;
        redoButton.IsEnabled = capture.CanRedo;
    }

    private sealed class DrawingSurface(EditorPane editor) : FrameworkElement
    {
        protected override void OnRender(DrawingContext dc)
        {
            var marks = editor.capture.Record.Marks;
            var selected = editor.Selected;
            if (editor.draft is { } mark)
            {
                var boxesOnly = mark.Tool is Tool.Blur or Tool.Pixelate;
                if (boxesOnly)
                {
                    editor.renderer.Draw(dc, marks);
                    dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(48, 0, 0, 0)),
                        new Pen(Brushes.White, 2) { DashStyle = DashStyles.Dash }, MarkupRenderer.Bounds(mark));
                    return;
                }
                marks = mark.Id == Guid.Empty ? [.. marks, mark] : marks.Select(item => item.Id == mark.Id ? mark : item).ToArray();
                selected = mark.Id == Guid.Empty ? null : mark;
            }
            editor.renderer.Draw(dc, marks, selected);
        }
    }
}
