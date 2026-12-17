// WhatsApp without the AI: find the person in classic Outlook's contacts, open a draft, send only when told.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.Win32;
using OpenClick.Core;

namespace OpenClick;

internal sealed class Messages
{
    private DateTime draftAt, askingAt;
    private (DirectMessage Message, List<ContactChoice> People)? asking;

    public bool HasDraft => DateTime.UtcNow - draftAt < TimeSpan.FromSeconds(120);
    public bool IsAsking => asking != null && DateTime.UtcNow - askingAt < TimeSpan.FromSeconds(90);

    /// Say: a reply. Task: the contacts can't settle it, so the agent finds the chat in WhatsApp.
    public record Outcome(string? Say = null, string? Task = null);

    public async Task<Outcome> Start(DirectMessage message)
    {
        var people = await System.Threading.Tasks.Task.Run(() => Outlook.Installed && Outlook.Running ? Outlook.Contacts(message.To) : null);
        if (people == null || people.Count == 0) return new(Task: message.Task);
        var matches = ContactChoice.Matching(message.To, people);
        if (Choices().TryGetValue(message.To.ToLowerInvariant(), out var id) && matches.FirstOrDefault(p => p.Id == id) is { } chosen)
            matches = [chosen];
        if (matches.Count == 1) return Open(message, matches[0]);
        (asking, askingAt) = ((message, matches), DateTime.UtcNow);
        return new($"Which {message.To}: {ContactChoice.List(matches)}?");
    }

    /// The answer to "Which Murali?".
    public Outcome Choose(string answer)
    {
        if (asking is not { } ask) return new("I wasn't asking about anyone.");
        if (ContactChoice.Pick(answer, ask.People) is not { } person)
            return new($"Say the full name, or first or second: {ContactChoice.List(ask.People)}.");
        asking = null;
        var choices = Choices();
        choices[ask.Message.To.ToLowerInvariant()] = person.Id;
        try { Store.Write(Settings.ChoicesFile, choices); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return Open(ask.Message, person);
    }

    private static Dictionary<string, string> Choices() => Store.Read<Dictionary<string, string>>(Settings.ChoicesFile) ?? [];

    public static void ForgetChoices()
    {
        try { File.Delete(Settings.ChoicesFile); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    private Outcome Open(DirectMessage message, ContactChoice person)
    {
        // No country code, or no desktop WhatsApp: search inside the app instead.
        using var registered = Registry.ClassesRoot.OpenSubKey("whatsapp");
        if (registered == null || ContactChoice.WhatsAppUrl(person.Address, message.Words) is not { } url) return new(Task: message.Task);
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Win32Exception) { return new(Task: message.Task); }
        draftAt = DateTime.UtcNow;
        return new($"Your message to {person.Name} is ready. Say “send it”, or “cancel”.");
    }

    private static bool IsWhatsApp(IntPtr window)
    {
        Native.GetWindowThreadProcessId(window, out var pid);
        try { using var p = Process.GetProcessById((int)pid); return p.ProcessName.StartsWith("WhatsApp", StringComparison.OrdinalIgnoreCase); }
        catch (ArgumentException) { return false; }
    }

    /// The user said to send it: press Enter, but only if WhatsApp really is in front.
    public async Task<string> Send(bool allowControl)
    {
        draftAt = default;
        if (!allowControl) return "Mouse and keyboard control is off, so press Enter in WhatsApp yourself.";
        var app = Process.GetProcesses().FirstOrDefault(p => p.ProcessName.StartsWith("WhatsApp", StringComparison.OrdinalIgnoreCase) && p.MainWindowHandle != IntPtr.Zero);
        if (app != null) Native.SetForegroundWindow(app.MainWindowHandle);
        await System.Threading.Tasks.Task.Delay(700);
        if (!IsWhatsApp(Native.GetForegroundWindow())) return "WhatsApp isn't in front, so I didn't send anything.";
        Desktop.PressEnter();
        return "Sent.";
    }

    public void Forget() => (draftAt, asking) = (default, null);
}
