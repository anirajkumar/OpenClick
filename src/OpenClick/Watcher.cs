// Nudges on a schedule, and, only if switched on, today's app time and video count on this PC. Nothing is sent anywhere.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Windows.Threading;
using OpenClick.Core;

namespace OpenClick;

internal sealed class Watcher
{
    private const int Tick = 10;
    private readonly Action<string> alert;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(Tick) };
    private readonly Dictionary<string, int> waited = [];   // nudge -> active seconds since it last spoke
    private readonly Dictionary<string, string> spoke = [];   // schedule -> the day it last spoke
    private string? lastVideo;
    private bool busy;

    public Care Care { get; } = Store.Read<Care>(Settings.CareFile) ?? new();
    private Day today = Store.Read<Day>(Settings.DayFile) ?? new();
    /// Today's record, or an empty one if the last one is from another day.
    public Day Today { get { RollOver(); return today; } }

    public Watcher(Action<string> alert)
    {
        this.alert = alert;
        timer.Tick += async (_, _) => await Check();
        timer.IsEnabled = Needed;
    }

    private bool Needed => Care.Track || Care.Nudges.Count > 0 || Care.Schedules.Count > 0;

    public void Save()
    {
        try { Store.Write(Settings.CareFile, Care); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        timer.IsEnabled = Needed;
    }

    public void Clear()
    {
        today = new();
        try { File.Delete(Settings.DayFile); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    public string Perform(Wellbeing request)
    {
        var title = request.Title ?? "";
        switch (request.Kind)
        {
            case WellbeingKind.Every:
                (Care.Nudges[title], waited[title]) = (request.Minutes, 0);
                Save();
                return $"I'll remind you to {title} every {request.Minutes} minute{(request.Minutes == 1 ? "" : "s")} while you're at the computer.";
            case WellbeingKind.Weekly:
                Care.Schedules[title] = request.Schedule!;
                spoke.Remove(title);
                Save();
                return $"I'll remind you to {title}, {request.Schedule!.Text}.";
            case WellbeingKind.Stop:
                if (request.Title == null)
                {
                    Care.Nudges.Clear();
                    Care.Schedules.Clear();
                    Save();
                    return "I've stopped all the regular reminders.";
                }
                var found = Care.Nudges.Keys.Concat(Care.Schedules.Keys).Where(k => k.Contains(title) || title.Contains(k)).ToList();
                foreach (var key in found) { Care.Nudges.Remove(key); Care.Schedules.Remove(key); }
                Save();
                return found.Count == 0 ? "I wasn't reminding you about that." : "Okay, I'll stop.";
            case WellbeingKind.List:
                var lines = Lines().Select(l => l.Text).ToList();
                return lines.Count == 0 ? "No regular reminders are set." : string.Join("; ", lines) + ".";
            default:
                if (!Care.Track) return "I'm not keeping track yet. Tick Track my computer use in Settings.";
                RollOver();
                return request.Kind == WellbeingKind.Videos
                    ? $"You've watched {today.Videos.Count} videos in your browser today. Your limit is {Care.VideoLimit}."
                    : today.Summary();
        }
    }

    public IEnumerable<(string Title, string Text)> Lines() =>
        Care.Nudges.Select(n => (n.Key, $"{n.Key} every {n.Value} minutes")).Concat(Care.Schedules.Select(s => (s.Key, $"{s.Key} {s.Value.Text}")));

    private void RollOver()
    {
        var date = UsageLog.Day(DateTime.Now);
        if (today.Date != date) today = new() { Date = date };
    }

    private async Task Check()
    {
        if (busy) return;
        busy = true;
        try
        {
            Native.GetWindowThreadProcessId(Native.GetForegroundWindow(), out var pid);
            var handle = Native.GetForegroundWindow();
            var (process, name) = App((int)pid);
            // Off the UI thread: reading another app can hang.
            var video = Care.Track && process is "chrome" or "msedge" or "firefox" or "brave" or "opera" or "vivaldi"
                ? await Task.Run(() => Video(handle)).WaitAsync(TimeSpan.FromSeconds(3)) : null;
            var info = new Native.LASTINPUTINFO { size = (uint)Marshal.SizeOf<Native.LASTINPUTINFO>() };
            var idle = Native.GetLastInputInfo(ref info) ? unchecked((uint)Environment.TickCount - info.time) / 1000 : 0;
            var locked = process is "" or "LockApp";
            // Watching counts as being there, even without touching anything.
            var present = !locked && (idle < 300 || video != null);

            var due = new List<string>();
            foreach (var (title, minutes) in Care.Nudges)
            {
                if (!present)   // a real break already counts as standing up
                {
                    if (title.Contains("stand") || title.Contains("break") || title.Contains("stretch")) waited[title] = 0;
                    continue;
                }
                waited[title] = waited.GetValueOrDefault(title) + Tick;
                if (waited[title] < minutes * 60) continue;
                waited[title] = 0;
                due.Add($"Time to {title}.");
            }

            // Set times fire whether or not you are touching the PC.
            var date = UsageLog.Day(DateTime.Now);
            foreach (var (title, schedule) in Care.Schedules)
                if (spoke.GetValueOrDefault(title) != date && schedule.IsDue(DateTime.Now))
                {
                    spoke[title] = date;
                    due.Add($"Reminder: {title}.");
                }

            if (Care.Track && present)
            {
                RollOver();
                today.Seconds[name] = today.Seconds.GetValueOrDefault(name) + Tick;
                // Seen twice in a row, so flicking past doesn't count.
                if (video != null && video == lastVideo && today.Watched(video) && Wellbeing.Warns(today.Videos.Count, Care.VideoLimit))
                    due.Add($"That's {today.Videos.Count} videos today, over your limit of {Care.VideoLimit}. Time for something else?");
                Store.Write(Settings.DayFile, today);
            }
            lastVideo = video;
            if (due.Count > 0) alert(string.Join("\n", due));
        }
        catch (Exception e) when (e is TimeoutException or IOException or UnauthorizedAccessException) { }
        finally { busy = false; }
    }

    private static (string Process, string Name) App(int pid)
    {
        try
        {
            using var process = System.Diagnostics.Process.GetProcessById(pid);
            var name = process.ProcessName;
            try { if (process.MainModule?.FileVersionInfo.FileDescription is { Length: > 0 } nice) return (name, nice); }
            catch (Exception) { }   // another user's or an elevated app
            return (name, name);
        }
        catch (ArgumentException) { return ("", ""); }
    }

    /// The video open in the front browser window, read from its address bar.
    private static string? Video(IntPtr window)
    {
        try
        {
            var queue = new List<AutomationElement> { AutomationElement.FromHandle(window) };
            for (var i = 0; i < queue.Count && i < 400; i++)
            {
                var element = queue[i];
                var type = element.Current.ControlType;
                if (type == ControlType.Document) continue;   // the page itself is never searched
                if (type == ControlType.Edit && element.TryGetCurrentPattern(ValuePattern.Pattern, out var p))
                    return element.Current.HasKeyboardFocus ? null : Wellbeing.VideoId(((ValuePattern)p).Current.Value);
                for (var child = TreeWalker.ControlViewWalker.GetFirstChild(element); child != null && queue.Count < 400;
                     child = TreeWalker.ControlViewWalker.GetNextSibling(child))
                    queue.Add(child);
            }
        }
        catch (Exception) { }   // the window changed while being read
        return null;
    }
}
