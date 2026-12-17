// WhatsApp: the agent opens the most recent matching chat, you say whether it's the right one, then it is typed and sent here.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32;
using OpenClick.Core;

namespace OpenClick;

internal sealed class Messages
{
    private (DirectMessage Message, DateTime At)? checking;

    /// A message waiting for you to say the open chat is the right one.
    public DirectMessage? Checking => checking is { } c && DateTime.UtcNow - c.At < TimeSpan.FromSeconds(180) ? c.Message : null;

    /// Say: a reply. Task: what the agent does to find the chat.
    public record Outcome(string? Say = null, string? Task = null);

    public Outcome Start(DirectMessage message)
    {
        using var registered = Registry.ClassesRoot.OpenSubKey("whatsapp");
        if (registered == null) return new("I couldn't find WhatsApp on this PC.");
        try { Process.Start(new ProcessStartInfo("whatsapp:") { UseShellExecute = true }); }
        catch (Win32Exception) { return new("I couldn't open WhatsApp."); }
        checking = (message, DateTime.UtcNow);
        return new(Task: message.FindChatTask(Names().GetValueOrDefault(message.To.ToLowerInvariant())));
    }

    private static Dictionary<string, string> Names() => Store.Read<Dictionary<string, string>>(Settings.ChoicesFile) ?? [];

    public static void ForgetNames()
    {
        try { File.Delete(Settings.ChoicesFile); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    private static bool IsWhatsApp(IntPtr window)
    {
        Native.GetWindowThreadProcessId(window, out var pid);
        try { using var p = Process.GetProcessById((int)pid); return p.ProcessName.StartsWith("WhatsApp", StringComparison.OrdinalIgnoreCase); }
        catch (ArgumentException) { return false; }
    }

    /// "Yes": type the words into the chat that's open and send them, but only if WhatsApp really is in front.
    public async Task<string> Send(string reply, bool allowControl)
    {
        if (Checking is not { } message) return "There's nothing waiting to be sent.";
        if (DirectMessage.OpenedChat(reply) is not { } name) return "I'm not sure which chat is open, so I didn't send anything.";
        checking = null;
        var names = Names();
        names[message.To.ToLowerInvariant()] = name;
        try { Store.Write(Settings.ChoicesFile, names); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        if (!allowControl) return "Mouse and keyboard control is off, so I didn't send anything.";
        var app = Process.GetProcesses().FirstOrDefault(p => p.ProcessName.StartsWith("WhatsApp", StringComparison.OrdinalIgnoreCase) && p.MainWindowHandle != IntPtr.Zero);
        if (app != null) Native.SetForegroundWindow(app.MainWindowHandle);
        await Task.Delay(700);
        if (!IsWhatsApp(Native.GetForegroundWindow())) return "WhatsApp isn't in front, so I didn't send anything.";
        await Desktop.TypeText(message.Words.ReplaceLineEndings(" "), CancellationToken.None);
        await Task.Delay(400);
        if (!IsWhatsApp(Native.GetForegroundWindow())) return "WhatsApp is no longer in front, so I didn't press Enter.";
        Desktop.PressEnter();
        return $"Sent to {name}.";
    }

    public void Forget() => checking = null;
}
