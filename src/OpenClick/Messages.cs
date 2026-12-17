// WhatsApp: the agent opens the most recent matching chat, you say whether it's the right one, then it is typed and sent here.
using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Runtime.InteropServices;
using System.Windows;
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
    private string? file;   // to attach instead of words

    /// A message waiting for you to say the open chat is the right one.
    public DirectMessage? Checking => checking is { } c && DateTime.UtcNow - c.At < TimeSpan.FromSeconds(180) ? c.Message : null;

    /// Say: a reply. Task: what the agent does to find the chat.
    public record Outcome(string? Say = null, string? Task = null);

    public Outcome Start(DirectMessage message, string? attach = null)
    {
        file = attach;
        using var registered = Registry.ClassesRoot.OpenSubKey("whatsapp");
        if (registered == null) return new("I couldn't find WhatsApp on this PC.");
        try { Process.Start(new ProcessStartInfo("whatsapp:") { UseShellExecute = true }); }
        catch (Win32Exception) { return new("I couldn't open WhatsApp."); }
        checking = (message, DateTime.UtcNow);
        return new(Task: message.FindChatTask(Names().GetValueOrDefault(message.To.ToLowerInvariant()),
            attach == null ? null : Path.GetFileName(attach)));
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
        if (file is { } path)
        {
            file = null;
            if (!File.Exists(path)) return "I couldn't find the file any more.";
            return await Attach(path) ? $"Sent {Path.GetFileName(path)} to {name}." : "I couldn't finish attaching it, so check WhatsApp before trying again.";
        }
        await Desktop.TypeText(message.Words.ReplaceLineEndings(" "), CancellationToken.None);
        await Task.Delay(400);
        if (!IsWhatsApp(Native.GetForegroundWindow())) return "WhatsApp is no longer in front, so I didn't press Enter.";
        Desktop.PressEnter();
        return $"Sent to {name}.";
    }

    /// The newest matching file in your own folders.
    public static Task<string?> Newest(FileSend request) => Task.Run(() =>
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string[] roots = [Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            Path.Combine(home, "Downloads"), Environment.GetFolderPath(Environment.SpecialFolder.MyPictures)];
        var options = new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, MaxRecursionDepth = 8,
            AttributesToSkip = FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint };
        try
        {
            return roots.Where(Directory.Exists).SelectMany(r => new DirectoryInfo(r).EnumerateFiles("*", options)).Take(40_000)
                .Where(f => request.Fits(f.Name)).MaxBy(f => f.LastWriteTimeUtc)?.FullName;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    });

    /// Pastes the file into WhatsApp and presses Enter on its preview, then puts your clipboard back.
    private static async Task<bool> Attach(string path)
    {
        var saved = new DataObject();
        try
        {
            if (Clipboard.GetDataObject() is { } old)
                foreach (var format in old.GetFormats(false))
                    try { if (old.GetData(format, false) is { } value) saved.SetData(format, value); }
                    catch (Exception) { }   // a format that cannot be read cannot be kept
            var data = new DataObject();
            data.SetFileDropList(new StringCollection { path });
            data.SetData("ExcludeClipboardContentFromMonitorProcessing", new MemoryStream([1]));   // keep it out of clipboard history
            Clipboard.SetDataObject(data, true);
        }
        catch (COMException) { return false; }   // another program holds the clipboard
        try
        {
            Desktop.Paste();
            await Task.Delay(1500);   // WhatsApp shows a preview first
            if (!IsWhatsApp(Native.GetForegroundWindow())) return false;
            Desktop.PressEnter();
            await Task.Delay(1000);
            return true;
        }
        finally
        {
            try
            {
                if (Clipboard.ContainsFileDropList() && Clipboard.GetFileDropList().Contains(path))
                {
                    if (saved.GetFormats().Length > 0) Clipboard.SetDataObject(saved, true);
                    else Clipboard.Clear();
                }
            }
            catch (COMException) { }
        }
    }

    public void Forget() => checking = null;
}
