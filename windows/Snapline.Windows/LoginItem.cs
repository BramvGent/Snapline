using System;
using System.IO;
using Microsoft.Win32;

namespace Snapline.Windows;

// Opening at sign-in uses the per-user Run key, like the Windows Settings > Apps > Startup list. Task Manager
// and Settings can switch a Run entry off through StartupApproved without removing it, so both are read.
internal static class LoginItem
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string Name = "Snapline";

    private static string Command => $"\"{Environment.ProcessPath}\" --tray";

    public static bool Enabled
    {
        get
        {
            try
            {
                using var run = Registry.CurrentUser.OpenSubKey(RunKey);
                if (!string.Equals(run?.GetValue(Name) as string, Command, StringComparison.OrdinalIgnoreCase)) return false;
                using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey);
                // The first byte is even when the entry is allowed to run (2 or 6) and odd when it was switched off (3).
                return approved?.GetValue(Name) is not byte[] { Length: > 0 } state || state[0] % 2 == 0;
            }
            catch (Exception error) when (Expected(error)) { return false; }
        }
        set
        {
            using var run = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) run.SetValue(Name, Command);
            else run.DeleteValue(Name, false);
            // Turning it on in Snapline is an explicit choice, so clear an earlier "switched off" mark too.
            using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey, writable: true);
            approved?.DeleteValue(Name, false);
        }
    }

    // A new version installs into a new folder. When the sign-in entry still names a Snapline.exe that no longer
    // exists, point it at this copy so opening at sign-in survives the upgrade.
    public static void Repair()
    {
        try
        {
            using var run = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
            if (run?.GetValue(Name) is not string current || string.Equals(current, Command, StringComparison.OrdinalIgnoreCase)) return;
            var target = current.Trim().StartsWith('"') ? current.Trim().Split('"', StringSplitOptions.RemoveEmptyEntries)[0] : current.Split(' ')[0];
            if (!File.Exists(target)) run.SetValue(Name, Command);
        }
        catch (Exception error) when (Expected(error)) { }
    }

    private static bool Expected(Exception error) =>
        error is UnauthorizedAccessException or IOException or System.Security.SecurityException or ArgumentException;
}
