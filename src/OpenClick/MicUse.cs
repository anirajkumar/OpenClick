// Is another app recording right now, such as a call? Reads Windows' own list of who is using the microphone.
using System;
using System.Linq;
using Microsoft.Win32;

namespace OpenClick;

internal static class MicUse
{
    private const string Store = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone";

    public static bool OtherAppListening()
    {
        try { return InUse(Store) || InUse(Store + @"\NonPackaged"); }
        catch (Exception e) when (e is System.Security.SecurityException or UnauthorizedAccessException or System.IO.IOException) { return false; }
    }

    // An app still recording has a start time and a stop time of zero. Ours and Windows' speech service aren't calls.
    private static bool InUse(string path)
    {
        using var list = Registry.CurrentUser.OpenSubKey(path);
        return list?.GetSubKeyNames().Any(name =>
        {
            if (name.Contains("openclick", StringComparison.OrdinalIgnoreCase) || name.Contains("speech", StringComparison.OrdinalIgnoreCase)) return false;
            using var app = list.OpenSubKey(name);
            return app?.GetValue("LastUsedTimeStart") is long start && start != 0 && app.GetValue("LastUsedTimeStop") is long stop && stop == 0;
        }) == true;
    }
}
