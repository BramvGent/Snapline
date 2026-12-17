using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Media.Imaging;

namespace Snapline.Windows;

internal static class LocalOcr
{
    public static async Task<string> ReadAsync(BitmapSource image, string executable, string language)
    {
        using var buffer = new MemoryStream();
        await Task.Run(() => ImageFiles.WritePng(image, buffer));
        buffer.Position = 0;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(60));
        using var process = Process.Start(new ProcessStartInfo(Path.GetFullPath(executable))
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false), StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
            ArgumentList = { "stdin", "stdout", "-l", language, "--psm", "11" }
        }) ?? throw new IOException("Tesseract could not start.");
        var output = process.StandardOutput.ReadToEndAsync(timeout.Token);
        var errors = process.StandardError.ReadToEndAsync(timeout.Token);
        try
        {
            try { await buffer.CopyToAsync(process.StandardInput.BaseStream, timeout.Token); }
            catch (IOException) when (process.HasExited) { }
            finally { process.StandardInput.Close(); }
            await process.WaitForExitAsync(timeout.Token);
            if (process.ExitCode != 0) throw new IOException((await errors).Trim());
            return await output;
        }
        catch (OperationCanceledException) when (timeout.IsCancellationRequested)
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
            throw new TimeoutException("Text recognition timed out.");
        }
        finally
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
        }
    }
}
