// A second small process while guarding: if OpenClick is ended without saying goodbye, it locks the PC
// and sends the alert. The alert address is passed through a pipe, never on the command line.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

namespace OpenClick;

internal static class Watchdog
{
    public const string Argument = "--guard-watchdog";

    [DllImport("user32.dll")] private static extern bool LockWorkStation();

    public static Process? Start(string? alertTo)
    {
        try
        {
            var process = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, Argument) { UseShellExecute = false, RedirectStandardInput = true });
            process?.StandardInput.WriteLine(alertTo ?? "");
            process?.StandardInput.Flush();
            return process;
        }
        catch (Exception e) when (e is Win32Exception or IOException or InvalidOperationException) { return null; }
    }

    public static void Dismiss(Process? process)
    {
        try { process?.StandardInput.WriteLine("ok"); process?.StandardInput.Close(); }
        catch (Exception e) when (e is IOException or InvalidOperationException or ObjectDisposedException) { }
        process?.Dispose();
    }

    /// The watching side: the pipe closing without "ok" means OpenClick was killed.
    public static void Run()
    {
        using var input = new StreamReader(Console.OpenStandardInput());
        var to = input.ReadLine();
        if (input.ReadLine() == "ok") return;
        LockWorkStation();
        if (!string.IsNullOrEmpty(to)) Outlook.Send(to, "OpenClick Guard", "OpenClick was closed while it was guarding your PC. The PC has been locked.", null);
    }
}
