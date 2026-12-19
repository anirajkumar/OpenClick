// Sticky reminders: on screen from when they are due until you close them, kept on this PC.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows.Threading;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    private readonly DispatcherTimer pinClock = new() { Interval = TimeSpan.FromSeconds(2) };
    private readonly HashSet<Item> saidPins = [];   // said once per launch
    private List<Item> pins = [];

    private void StartPins()
    {
        pins = Store.Read<List<Item>>(Settings.PinsFile) ?? [];
        pinClock.Tick += (_, _) => PinTick();
        pinClock.IsEnabled = pins.Count > 0;
    }

    private void SavePins()
    {
        try { Store.Write(Settings.PinsFile, pins); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Note("Error: I couldn't save the sticky reminders. " + e.Message); }
        pinClock.IsEnabled = pins.Count > 0;
    }

    private IEnumerable<Item> DuePins() => pins.Where(p => p.When <= DateTime.Now).OrderBy(p => p.When);

    /// What to keep showing; nothing while you are away or a task is working on the screen.
    private string? PinText()
    {
        var showing = DuePins().ToList();
        if (guarding || running != null || showing.Count == 0) return null;
        return $"📌 {showing[0].Title}\n" + (showing.Count > 1 ? $"+{showing.Count - 1} more. " : "") + "Tap or say “got it”.";
    }

    private void PinTick()
    {
        if (!guarding)
            foreach (var pin in DuePins().Where(saidPins.Add).ToList()) Remind("📌 " + pin.Title);
        Render();
    }

    private string Pin(Agenda item)
    {
        pins.Add(new Item { Title = item.Title, When = item.When ?? DateTime.Now });
        SavePins();
        PinTick();
        return item.When is { } when ? $"Sticky reminder set, {when:ddd d MMM} {when:t}: {item.Title}." : "Pinned. It stays until you say got it.";
    }

    /// A tap or "got it": closes the passing reminder, else the oldest sticky one.
    private void Acknowledge(bool all)
    {
        if (all) pins.Clear();
        else if (due == null && DuePins().FirstOrDefault() is { } first) pins.Remove(first);
        SavePins();
        ClearReminder();
    }
}
