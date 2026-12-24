using System;
using Microsoft.Win32;
using OpenClick.Core;

namespace OpenClick;

/// Per user, no administrator rights: one value under HKCU Run. What Windows says wins.
internal static class LoginItem
{
    private const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string Approved = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string Name = "OpenClick";

    public static bool Registered { get { using var key = Registry.CurrentUser.OpenSubKey(Run); return key?.GetValue(Name) != null; } }

    /// The user turned it off in Windows Settings or Task Manager.
    public static bool Blocked { get { using var key = Registry.CurrentUser.OpenSubKey(Approved); return Login.Blocked(key?.GetValue(Name) as byte[]); } }

    /// What the switch shows: what Windows really does.
    public static bool On => Registered && !Blocked;

    public static void Set(bool on)
    {
        using var key = Registry.CurrentUser.CreateSubKey(Run);
        if (on) key.SetValue(Name, Login.Command(Environment.ProcessPath!));
        else key.DeleteValue(Name, false);
    }

    public static void OpenWindowsSettings() => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:startupapps") { UseShellExecute = true });
}
