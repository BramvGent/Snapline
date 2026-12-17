using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;

namespace Snapline.Windows;

// Color swatches and line width for the current editor. The inspector and quick markup's color popover share it.
internal sealed class StylePanel : StackPanel
{
    private readonly RadioButton[] swatches;
    private readonly RadioButton? custom;
    private readonly Slider width;
    private readonly TextBlock widthValue;
    private EditorPane? pane;
    private bool syncing;
    private bool dragging;

    public StylePanel(bool includeCustom, bool titles)
    {
        var group = "swatch-" + Guid.NewGuid().ToString("N");
        var grid = new UniformGrid { Columns = 5, HorizontalAlignment = HorizontalAlignment.Left };
        swatches = EditorPane.Swatches.Select(swatch =>
        {
            var button = new RadioButton { GroupName = group, Background = Brush(swatch.Value), ToolTip = swatch.Name, Margin = new Thickness(0, 0, 8, 6) };
            button.SetResourceReference(StyleProperty, "Swatch");
            System.Windows.Automation.AutomationProperties.SetName(button, swatch.Name);
            button.Checked += (_, _) => { if (!syncing && pane is not null) pane.Tint = swatch.Value; };
            grid.Children.Add(button);
            return button;
        }).ToArray();
        if (includeCustom)
        {
            var spectrum = new LinearGradientBrush(new GradientStopCollection
            {
                new(Color.FromRgb(255, 59, 48), 0), new(Color.FromRgb(255, 204, 0), 0.25), new(Color.FromRgb(52, 199, 89), 0.5),
                new(Color.FromRgb(0, 122, 255), 0.75), new(Color.FromRgb(175, 82, 222), 1)
            }, 45);
            custom = new RadioButton { GroupName = group, Background = spectrum, Tag = spectrum, ToolTip = "Custom color…", Margin = new Thickness(0, 0, 8, 6) };
            custom.SetResourceReference(StyleProperty, "Swatch");
            System.Windows.Automation.AutomationProperties.SetName(custom, "Custom color");
            // Clicking checks the radio button first; the dialog's answer then decides which swatch stays checked.
            custom.Click += (_, _) => ChooseCustom();
            grid.Children.Add(custom);
        }

        width = new Slider { Minimum = 1, Maximum = 25, TickFrequency = 1, IsSnapToTickEnabled = true, Value = 4, VerticalAlignment = VerticalAlignment.Center };
        System.Windows.Automation.AutomationProperties.SetName(width, "Line width");
        widthValue = new TextBlock { Width = 40, TextAlignment = TextAlignment.Right, VerticalAlignment = VerticalAlignment.Center, FontSize = 12 };
        widthValue.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
        width.ValueChanged += (_, _) =>
        {
            widthValue.Text = $"{width.Value:0} px";
            if (!syncing && !dragging && pane is not null) pane.Weight = width.Value;
        };
        width.AddHandler(Thumb.DragStartedEvent, new DragStartedEventHandler((_, _) => dragging = true));
        width.AddHandler(Thumb.DragCompletedEvent, new DragCompletedEventHandler((_, _) =>
        {
            dragging = false;
            if (pane is not null) pane.Weight = width.Value;
        }));
        var widthRow = new DockPanel();
        DockPanel.SetDock(widthValue, Dock.Right);
        widthRow.Children.Add(widthValue);
        widthRow.Children.Add(width);

        if (titles) Children.Add(Title("Color"));
        Children.Add(grid);
        if (titles) Children.Add(Title("Line width", new Thickness(0, 14, 0, 6)));
        else
        {
            var label = new TextBlock { Text = "Width", Width = 48, VerticalAlignment = VerticalAlignment.Center, FontSize = 12 };
            DockPanel.SetDock(label, Dock.Left);
            widthRow.Children.Insert(0, label);
            widthRow.Margin = new Thickness(0, 6, 0, 0);
        }
        Children.Add(widthRow);
        widthValue.Text = "4 px";
    }

    public void Attach(EditorPane? editor)
    {
        if (pane is not null) pane.StateChanged -= Sync;
        pane = editor;
        if (pane is not null) pane.StateChanged += Sync;
        IsEnabled = pane is not null;
        Sync();
    }

    private void Sync()
    {
        if (pane is null) return;
        syncing = true;
        var index = Array.FindIndex(EditorPane.Swatches, swatch => swatch.Value == pane.Tint);
        for (var i = 0; i < swatches.Length; i++) swatches[i].IsChecked = i == index;
        if (custom is not null)
        {
            custom.IsChecked = index < 0;
            custom.Background = index < 0 ? Brush(pane.Tint) : (Brush)custom.Tag;
        }
        if (!dragging) width.Value = pane.Weight;
        syncing = false;
    }

    private void ChooseCustom()
    {
        if (pane is null) return;
        using var dialog = new System.Windows.Forms.ColorDialog { FullOpen = true, Color = System.Drawing.Color.FromArgb(unchecked((int)pane.Tint)) };
        var owner = Window.GetWindow(this);
        var handle = owner is not null ? new WindowInteropHelper(owner).Handle : IntPtr.Zero;
        if (dialog.ShowDialog(new FormsOwner(handle)) == System.Windows.Forms.DialogResult.OK)
            pane.Tint = unchecked((uint)dialog.Color.ToArgb()) | 0xff000000;
        Sync();
    }

    public static SolidColorBrush Brush(uint value)
    {
        var brush = new SolidColorBrush(Color.FromRgb((byte)(value >> 16), (byte)(value >> 8), (byte)value));
        brush.Freeze();
        return brush;
    }

    public static TextBlock Title(string text, Thickness? margin = null)
    {
        var title = new TextBlock { Text = text, Margin = margin ?? new Thickness(0, 0, 0, 8) };
        title.SetResourceReference(StyleProperty, "SectionTitle");
        if (margin is not null) title.Margin = margin.Value;
        return title;
    }

    private sealed class FormsOwner(IntPtr handle) : System.Windows.Forms.IWin32Window
    {
        public IntPtr Handle => handle;
    }
}

// The inspector beside the stage: color and width, the selected mark, the capture timer, image actions,
// and where the capture was last saved.
public partial class MainWindow
{
    private StylePanel? stylePanel;
    private Button? deleteMark;
    private TextBlock? selectionHint;
    private StackPanel? savedSection;
    private TextBlock? savedPath;
    private ComboBox? timerDelay;
    private CaptureMode timerMode = CaptureMode.Area;
    private static readonly int[] Delays = [0, 3, 5, 10];

    private void BuildInspector()
    {
        var panel = InspectorPanel;
        stylePanel = new StylePanel(includeCustom: true, titles: true);
        panel.Children.Add(stylePanel);
        panel.Children.Add(Divider());

        panel.Children.Add(StylePanel.Title("Selection"));
        deleteMark = new Button { Content = Icons.Labeled("trash", "Delete mark", 14), HorizontalAlignment = HorizontalAlignment.Stretch, ToolTip = "Delete the selected mark (Delete)" };
        deleteMark.Click += (_, _) => editor?.DeleteSelection();
        panel.Children.Add(deleteMark);
        selectionHint = new TextBlock { Margin = new Thickness(0, 8, 0, 0) };
        selectionHint.SetResourceReference(StyleProperty, "Footnote");
        selectionHint.Margin = new Thickness(0, 8, 0, 0);
        panel.Children.Add(selectionHint);
        panel.Children.Add(Divider());

        panel.Children.Add(StylePanel.Title("Timer"));
        var modes = new UniformGrid { Rows = 1 };
        foreach (var mode in Enum.GetValues<CaptureMode>())
        {
            var segment = new RadioButton { Content = mode.ToString(), GroupName = "timer-mode", IsChecked = mode == timerMode };
            segment.SetResourceReference(StyleProperty, "Segment");
            segment.Checked += (_, _) => { timerMode = mode; SyncTimer(); };
            modes.Children.Add(segment);
        }
        var segments = new Border { Child = modes };
        segments.SetResourceReference(StyleProperty, "SegmentGroup");
        panel.Children.Add(segments);
        timerDelay = new ComboBox { ItemsSource = new[] { "Off", "3 seconds", "5 seconds", "10 seconds" }, MinWidth = 130 };
        timerDelay.SelectionChanged += (_, _) =>
        {
            if (timerDelay.SelectedIndex < 0) return;
            var options = preferences.Capture[timerMode];
            var delay = Delays[timerDelay.SelectedIndex];
            if (options.DelaySeconds == delay) return;
            preferences.Capture[timerMode] = options with { DelaySeconds = delay };
            Try(() => Library.SaveSettings(preferences), "Could not save the timer");
        };
        var delayRow = new DockPanel { Margin = new Thickness(0, 10, 0, 0) };
        DockPanel.SetDock(timerDelay, Dock.Right);
        delayRow.Children.Add(timerDelay);
        delayRow.Children.Add(new TextBlock { Text = "Delay", VerticalAlignment = VerticalAlignment.Center });
        panel.Children.Add(delayRow);
        SyncTimer();
        panel.Children.Add(Divider());

        panel.Children.Add(StylePanel.Title("Image"));
        panel.Children.Add(InspectorAction("copyText", "Copy text", "Recognize the text in this capture and copy it", () => { if (current is { } item) _ = CopyTextAsync(item); }));
        panel.Children.Add(InspectorAction("pin", "Pin above windows", "Keep this capture floating above other windows", () => { if (current is { } item) Pin(item); }));

        savedSection = new StackPanel();
        savedSection.Children.Add(Divider());
        savedSection.Children.Add(StylePanel.Title("Saved"));
        savedPath = new TextBlock { TextWrapping = TextWrapping.Wrap, FontSize = 12, MaxHeight = 52, TextTrimming = TextTrimming.CharacterEllipsis };
        savedPath.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
        savedSection.Children.Add(savedPath);
        savedSection.Children.Add(InspectorAction("folder", "Show in Explorer", "Show the saved PNG in File Explorer", RevealExport, new Thickness(0, 10, 0, 0)));
        var again = new TextBlock { Text = "Save again to include later edits." };
        again.SetResourceReference(StyleProperty, "Footnote");
        again.Margin = new Thickness(0, 8, 0, 0);
        savedSection.Children.Add(again);
        panel.Children.Add(savedSection);
    }

    private static Button InspectorAction(string icon, string label, string tip, Action click, Thickness? margin = null)
    {
        var button = new Button { Content = Icons.Labeled(icon, label, 14), HorizontalAlignment = HorizontalAlignment.Stretch, ToolTip = tip, Margin = margin ?? new Thickness(0, 0, 0, 6) };
        button.Click += (_, _) => click();
        return button;
    }

    private static FrameworkElement Divider()
    {
        var line = new Border { Height = 1, Margin = new Thickness(0, 16, 0, 14) };
        line.SetResourceReference(Border.BackgroundProperty, "DividerStrokeColorDefaultBrush");
        return line;
    }

    private void SyncTimer()
    {
        if (timerDelay is null) return;
        timerDelay.SelectedIndex = Math.Max(0, Array.IndexOf(Delays, preferences.Capture[timerMode].DelaySeconds));
    }

    private void SyncInspector()
    {
        if (deleteMark is null || selectionHint is null || savedSection is null || savedPath is null) return;
        deleteMark.IsEnabled = editor?.HasSelection == true;
        // The Fluent button barely changes when disabled, so fade it like the toolbar buttons.
        deleteMark.Opacity = deleteMark.IsEnabled ? 1 : 0.45;
        var tool = editor?.CurrentTool ?? Tool.Select;
        selectionHint.Text = tool switch
        {
            Tool.Redact => "Redaction is burned into the copied and saved image. It cannot be recovered from the file.",
            Tool.Blur or Tool.Pixelate => "Line width sets the strength. For passwords or personal details, Redact is the only option that cannot be undone by sharpening.",
            Tool.Spotlight => "Line width sets how dark the rest of the capture gets. Drag again to light up more areas; other marks stay at full brightness.",
            _ when editor?.HasSelection == true => "Drag the mark to move it. Color and width changes apply right away.",
            _ => "To change a mark, choose Select and click it."
        };
        var path = current?.Record.ExportedPath;
        savedSection.Visibility = path is null ? Visibility.Collapsed : Visibility.Visible;
        savedPath.Text = path ?? "";
        savedPath.ToolTip = path;
    }
}
