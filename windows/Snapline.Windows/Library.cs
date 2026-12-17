using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Snapline.Windows;

internal enum CaptureMode { Area, Window, Screen }
internal enum Destination { QuickMarkup, Thumbnail, Editor, KeepWorking }
internal enum Retention { UntilQuit, SevenDays, ThirtyDays, Forever }
internal enum Tool { Select, Arrow, Rectangle, Ellipse, Line, Fill, Highlight, Spotlight, Counter, Draw, Text, Blur, Pixelate, Redact }

internal sealed record CaptureOptions(Destination Destination, bool Copy, bool Pointer, int DelaySeconds);
internal sealed record Shortcut(uint Modifiers, uint Key)
{
    public override string ToString()
    {
        var parts = new List<string>();
        if ((Modifiers & 2) != 0) parts.Add("Ctrl");
        if ((Modifiers & 1) != 0) parts.Add("Alt");
        if ((Modifiers & 4) != 0) parts.Add("Shift");
        if ((Modifiers & 8) != 0) parts.Add("Win");
        parts.Add(KeyName(System.Windows.Input.KeyInterop.KeyFromVirtualKey((int)Key)));
        return string.Join("+", parts);
    }

    private static string KeyName(System.Windows.Input.Key key) => key switch
    {
        >= System.Windows.Input.Key.D0 and <= System.Windows.Input.Key.D9 => ((char)('0' + (key - System.Windows.Input.Key.D0))).ToString(),
        >= System.Windows.Input.Key.NumPad0 and <= System.Windows.Input.Key.NumPad9 => "Num " + (key - System.Windows.Input.Key.NumPad0),
        System.Windows.Input.Key.Snapshot => "Print Screen",
        System.Windows.Input.Key.OemPlus => "=", System.Windows.Input.Key.OemMinus => "-", System.Windows.Input.Key.OemComma => ",",
        System.Windows.Input.Key.OemPeriod => ".", System.Windows.Input.Key.Oem2 => "/", System.Windows.Input.Key.Oem1 => ";",
        System.Windows.Input.Key.Oem3 => "`", System.Windows.Input.Key.Oem4 => "[", System.Windows.Input.Key.Oem6 => "]",
        System.Windows.Input.Key.Oem5 => "\\", System.Windows.Input.Key.Oem7 => "'",
        System.Windows.Input.Key.Prior => "Page Up", System.Windows.Input.Key.Next => "Page Down",
        _ => key.ToString()
    };
}

internal sealed class Preferences
{
    public Retention Retention { get; set; } = Retention.SevenDays;
    public bool CaptureSound { get; set; }
    public int ThumbnailSeconds { get; set; } = 4;
    public string ThumbnailCorner { get; set; } = "Bottom right";
    public int ThumbnailWidth { get; set; } = 280;
    public string OcrExecutable { get; set; } = "";
    public string OcrLanguage { get; set; } = "eng";
    public Dictionary<CaptureMode, CaptureOptions> Capture { get; set; } = DefaultCapture();
    public Dictionary<CaptureMode, Shortcut?> Shortcuts { get; set; } = DefaultShortcuts();

    public static Dictionary<CaptureMode, CaptureOptions> DefaultCapture() => new()
    {
        [CaptureMode.Area] = new(Destination.QuickMarkup, true, false, 0),
        [CaptureMode.Window] = new(Destination.QuickMarkup, true, false, 0),
        [CaptureMode.Screen] = new(Destination.Thumbnail, true, false, 0)
    };

    public static Dictionary<CaptureMode, Shortcut?> DefaultShortcuts() => new()
    {
        [CaptureMode.Area] = new(6, '4'), [CaptureMode.Window] = new(6, '5'), [CaptureMode.Screen] = new(6, '3')
    };
}

internal readonly record struct Pixel(double X, double Y);
internal sealed record Mark(Guid Id, Tool Tool, Pixel Start, Pixel End, Pixel[] Points, uint Tint, double Width, string Text);
internal sealed record CaptureRecord(Guid Id, string Name, DateTimeOffset Date, Mark[] Marks, string? ExportedPath);

internal sealed class Capture : INotifyPropertyChanged
{
    private BitmapSource? original;
    private readonly Stack<Mark[]> undo = new();
    private readonly Stack<Mark[]> redo = new();

    public CaptureRecord Record { get; private set; }
    public BitmapSource Thumbnail { get; private set; }
    public bool ThumbnailStale { get; set; }
    public BitmapSource Original => original ?? ImageFiles.Load(Library.OriginalPath(Record.Id));
    public bool Edited { get; private set; }
    public int PixelWidth { get; }
    public int PixelHeight { get; }
    public bool CanUndo => undo.Count > 0;
    public bool CanRedo => redo.Count > 0;
    public string DisplayDate => ShortDate(Record.Date);
    public string Dimensions => $"{PixelWidth} × {PixelHeight}";
    public string Details => $"{DisplayDate}  ·  {Dimensions}" + (Record.ExportedPath is null ? "  ·  Not saved" : "");
    public string DisplayName => string.IsNullOrWhiteSpace(Record.Name) ? "Untitled" : Record.Name;
    public Visibility UnsavedIndicator => Record.ExportedPath is null ? Visibility.Visible : Visibility.Collapsed;
    public event PropertyChangedEventHandler? PropertyChanged;

    public Capture(CaptureRecord record, BitmapSource thumbnail, BitmapSource? original = null, (int Width, int Height)? size = null)
    {
        Record = record;
        Thumbnail = thumbnail;
        this.original = original;
        Edited = record.ExportedPath is null;
        (PixelWidth, PixelHeight) = size ?? (original is null ? (0, 0) : (original.PixelWidth, original.PixelHeight));
    }

    // Today's captures show the time, as in the macOS sidebar; older ones add the day.
    public static string ShortDate(DateTimeOffset date)
    {
        var local = date.ToLocalTime();
        var today = DateTime.Today;
        if (local.Date == today) return local.ToString("t");
        if (local.Date == today.AddDays(-1)) return "Yesterday " + local.ToString("t");
        return local.ToString(local.Year == today.Year ? "d MMM" : "d MMM yyyy") + " " + local.ToString("t");
    }

    private void Changed()
    {
        foreach (var name in new[] { nameof(Record), nameof(UnsavedIndicator), nameof(Details), nameof(DisplayName) })
            PropertyChanged?.Invoke(this, new(name));
    }

    public void ReleaseOriginal() => original = null;

    // The thumbnail shows the capture as it would be exported, annotations included.
    public void UpdateThumbnail(BitmapSource flattened)
    {
        Thumbnail = ImageFiles.Thumbnail(flattened);
        ThumbnailStale = true;
        PropertyChanged?.Invoke(this, new(nameof(Thumbnail)));
    }
    public void Rename(string name)
    {
        Record = Record with { Name = name };
        Changed();
    }
    public void Exported(string path)
    {
        Record = Record with { ExportedPath = path };
        Edited = false;
        Changed();
    }

    public void Edit(Mark[] marks)
    {
        undo.Push(Record.Marks);
        redo.Clear();
        SetMarks(marks);
    }

    public bool Undo() => Restore(undo, redo);
    public bool Redo() => Restore(redo, undo);

    private bool Restore(Stack<Mark[]> source, Stack<Mark[]> target)
    {
        if (!source.TryPop(out var marks)) return false;
        target.Push(Record.Marks);
        SetMarks(marks);
        return true;
    }

    private void SetMarks(Mark[] marks)
    {
        Record = Record with { Marks = marks, ExportedPath = null };
        Edited = true;
        Changed();
    }
}

internal static class ImageFiles
{
    public static BitmapSource Load(string path)
    {
        using var stream = File.OpenRead(path);
        var image = new BitmapImage();
        image.BeginInit();
        image.CacheOption = BitmapCacheOption.OnLoad;
        image.StreamSource = stream;
        image.EndInit();
        image.Freeze();
        return image;
    }

    public static BitmapSource Thumbnail(BitmapSource image)
    {
        var scale = Math.Min(1, 512d / Math.Max(image.PixelWidth, image.PixelHeight));
        if (scale == 1) return image;
        var scaled = new TransformedBitmap(image, new ScaleTransform(scale, scale));
        var converted = new FormatConvertedBitmap(scaled, PixelFormats.Pbgra32, null, 0);
        var stride = converted.PixelWidth * 4;
        var pixels = new byte[stride * converted.PixelHeight];
        converted.CopyPixels(pixels, stride, 0);
        var result = BitmapSource.Create(converted.PixelWidth, converted.PixelHeight, 96, 96, PixelFormats.Pbgra32, null, pixels, stride);
        result.Freeze();
        return result;
    }

    public static void WritePng(BitmapSource image, Stream stream)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        encoder.Save(stream);
    }

    public static void SavePng(BitmapSource image, string path, bool overwrite = true) =>
        Library.WriteAtomically(path, stream => WritePng(image, stream), overwrite);

    // Reads the size from the PNG header, so history opens without decoding every original.
    public static (int Width, int Height) PngSize(string path)
    {
        using var file = File.OpenRead(path);
        var header = new byte[24];
        file.ReadExactly(header);
        return (System.Buffers.Binary.BinaryPrimitives.ReadInt32BigEndian(header.AsSpan(16)),
            System.Buffers.Binary.BinaryPrimitives.ReadInt32BigEndian(header.AsSpan(20)));
    }

    public static string FileStem(string name)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var stem = new string(name.Select(c => invalid.Contains(c) ? '-' : c).Take(100).ToArray()).Trim(' ', '.');
        if (stem.EndsWith(".png", StringComparison.OrdinalIgnoreCase)) stem = stem[..^4].TrimEnd(' ', '.');
        if (stem.Length == 0) return "Capture";
        var firstPart = stem.Split('.')[0].ToUpperInvariant();
        if (firstPart is "CON" or "PRN" or "AUX" or "NUL" ||
            (firstPart.Length == 4 && (firstPart.StartsWith("COM") || firstPart.StartsWith("LPT")) &&
             "0123456789¹²³".Contains(firstPart[3])))
            return "_" + stem;
        return stem;
    }
}

internal static class Library
{
    private static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Snapline");
    private static readonly string HistoryRoot = Path.Combine(Root, "History");
    private static readonly string SettingsPath = Path.Combine(Root, "settings.json");
    public static string DragRoot { get; } = Path.Combine(Path.GetTempPath(), "Snapline", "Drag");
    private static readonly JsonSerializerOptions Json = new() { Converters = { new JsonStringEnumConverter() } };

    private static string Folder(Guid id) => Path.Combine(HistoryRoot, id.ToString());
    public static string OriginalPath(Guid id) => Path.Combine(Folder(id), "original.png");
    private static string ThumbnailPath(Guid id) => Path.Combine(Folder(id), "thumbnail.png");
    private static string MetadataPath(Guid id) => Path.Combine(Folder(id), "capture.json");

    // Overridden by the screenshot mode so a render never reads or writes real history.
    public static bool Ephemeral { get; set; }

    public static Preferences LoadSettings()
    {
        if (Ephemeral || !File.Exists(SettingsPath)) return new Preferences();
        try
        {
            var settings = JsonSerializer.Deserialize<Preferences>(File.ReadAllText(SettingsPath), Json) ?? new();
            settings.Capture ??= new();
            settings.Shortcuts ??= new();
            foreach (var (mode, defaults) in Preferences.DefaultCapture())
                if (!settings.Capture.TryGetValue(mode, out var options) || options is null) settings.Capture[mode] = defaults;
            foreach (var (mode, defaults) in Preferences.DefaultShortcuts())
                settings.Shortcuts.TryAdd(mode, defaults);
            return settings;
        }
        catch (Exception error) when (error is JsonException or IOException or UnauthorizedAccessException)
        {
            return new Preferences();
        }
    }

    public static void SaveSettings(Preferences settings)
    {
        if (!Ephemeral) WriteAtomically(SettingsPath, stream => JsonSerializer.Serialize(stream, settings, Json));
    }

    public static List<Capture> Load(Retention retention)
    {
        var captures = new List<Capture>();
        if (Ephemeral || !Directory.Exists(HistoryRoot)) return captures;
        var cutoff = Cutoff(retention);
        foreach (var path in Directory.EnumerateDirectories(HistoryRoot))
        {
            if (!Guid.TryParse(Path.GetFileName(path), out var id)) continue;
            try
            {
                CaptureRecord? record = null;
                try
                {
                    if (File.Exists(MetadataPath(id)))
                        record = JsonSerializer.Deserialize<CaptureRecord>(File.ReadAllText(MetadataPath(id)), Json);
                }
                catch (JsonException) { }
                if ((record?.Date ?? new DateTimeOffset(Directory.GetCreationTimeUtc(path))) < cutoff)
                {
                    Remove(id);
                    continue;
                }
                if (record?.Id != id || string.IsNullOrWhiteSpace(record.Name) || record.Marks is null ||
                    record.Marks.Any(mark => mark is null || mark.Text is null || mark.Points is null ||
                        !double.IsFinite(mark.Width) || mark.Width <= 0 || !Enum.IsDefined(mark.Tool)) ||
                    !File.Exists(OriginalPath(id))) continue;
                captures.Add(new Capture(record, ImageFiles.Load(ThumbnailPath(id)), size: ImageFiles.PngSize(OriginalPath(id))));
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or NotSupportedException or FormatException)
            {
                // One damaged capture should not prevent the rest of the library from opening.
            }
        }
        return captures.OrderByDescending(capture => capture.Record.Date).ToList();
    }

    public static DateTimeOffset Cutoff(Retention retention) => retention switch
    {
        Retention.UntilQuit => DateTimeOffset.MaxValue,
        Retention.SevenDays => DateTimeOffset.Now.AddDays(-7),
        Retention.ThirtyDays => DateTimeOffset.Now.AddDays(-30),
        _ => DateTimeOffset.MinValue
    };

    public static void Save(Capture capture)
    {
        if (Ephemeral) return;
        var id = capture.Record.Id;
        if (!File.Exists(OriginalPath(id)))
            ImageFiles.SavePng(capture.Original, OriginalPath(id));
        if (capture.ThumbnailStale || !File.Exists(ThumbnailPath(id)))
            ImageFiles.SavePng(capture.Thumbnail, ThumbnailPath(id));
        capture.ThumbnailStale = false;
        WriteAtomically(MetadataPath(id), stream => JsonSerializer.Serialize(stream, capture.Record, Json));
        capture.ReleaseOriginal();
    }

    public static void Remove(Guid id)
    {
        if (Ephemeral) return;
        var path = Folder(id);
        if (Directory.Exists(path)) Directory.Delete(path, true);
    }

    public static void Clear()
    {
        if (Ephemeral || !Directory.Exists(HistoryRoot)) return;
        foreach (var path in Directory.EnumerateDirectories(HistoryRoot))
            if (Guid.TryParse(Path.GetFileName(path), out var id)) Remove(id);
    }

    public static void ExpireDrags()
    {
        if (Ephemeral || !Directory.Exists(DragRoot)) return;
        foreach (var path in Directory.EnumerateDirectories(DragRoot))
        {
            if (!Guid.TryParse(Path.GetFileName(path), out _) || Directory.GetCreationTimeUtc(path) >= DateTime.UtcNow.AddDays(-1))
                continue;
            try { Directory.Delete(path, true); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        }
    }

    internal static void WriteAtomically(string path, Action<Stream> write, bool overwrite = true)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = File.Create(temporary)) write(stream);
            File.Move(temporary, path, overwrite);
        }
        finally
        {
            File.Delete(temporary);
        }
    }
}
