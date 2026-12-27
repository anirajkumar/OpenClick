// The day ahead: once a day on first use from 5 am, and whenever you ask.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Threading;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    private DayCard? dayCard;
    private CancellationTokenSource? dayReading;
    private readonly DispatcherTimer dayClock = new() { Interval = TimeSpan.FromSeconds(30) };

    private void StartDay()
    {
        dayClock.Tick += (_, _) => DayCheck();
        dayClock.Start();
    }

    private void DayCheck()
    {
        Native.GetWindowThreadProcessId(Native.GetForegroundWindow(), out var pid);
        var locked = Native.GetForegroundWindow() == IntPtr.Zero;
        var info = new Native.LASTINPUTINFO { size = (uint)System.Runtime.InteropServices.Marshal.SizeOf<Native.LASTINPUTINFO>() };
        var idle = Native.GetLastInputInfo(ref info) ? unchecked((uint)Environment.TickCount - info.time) / 1000.0 : 999;
        // It waits during a lock, a call and Guard mode, and while the setup is on screen.
        var there = !locked && !guarding && !onCall && IsSetUp && dayCard == null;
        if (!DayAhead.IsTime(DateTime.Now, settings.DayShown, idle, there)) return;
        ShowDay();
    }

    private static List<DayAhead.Item> DayItems(DateTime now, IEnumerable<Item> pins, IEnumerable<string> habits)
    {
        var list = Store.Read<AgendaList>(Settings.AgendaFile) ?? new();
        var items = new List<DayAhead.Item>();
        foreach (var i in list.Items.Where(i => !i.Told && i.When is not null))
            if (i.When!.Value.Date == now.Date) items.Add(new(i.Title, i.When, i.IsEvent ? DayAhead.Kind.Event : DayAhead.Kind.Reminder));
            else if (i.When < now.Date && !i.IsEvent) items.Add(new(i.Title, i.When, DayAhead.Kind.Overdue));
        items.AddRange(pins.Select(p => new DayAhead.Item(p.Title, p.When, DayAhead.Kind.Pinned)));
        return items;
    }

    /// Shows the card and has the mascot read it. In Silent mode it only shows.
    public void ShowDay()
    {
        var now = DateTime.Now;
        settings.DayShown = DayAhead.Day(now);
        settings.Save();
        var day = new DayAhead(DayItems(now, pins, watcher.Care.Nudges.Keys));
        var greeting = DayAhead.Greeting(now, "");
        var lines = day.Script(greeting, d => d.ToString("t"));
        dayReading?.Cancel();
        dayCard?.Close();
        var card = dayCard = new DayCard();
        card.Fill(lines[0].Text, lines);
        card.Stop += () => { dayReading?.Cancel(); voice.Stop(); };
        card.Again += () => ReadDay(card, lines);
        card.Closing_ += () => { dayReading?.Cancel(); voice.Stop(); card.Close(); };
        card.Closed += (_, _) => { if (dayCard == card) dayCard = null; };
        card.Show();
        ReadDay(card, lines);
    }

    private async void ReadDay(DayCard card, List<DayAhead.Line> lines)
    {
        dayReading?.Cancel();
        var cancel = dayReading = new CancellationTokenSource();
        if (settings.Talk == TalkMode.Silent) return;
        try
        {
            foreach (var line in lines)
            {
                if (cancel.IsCancellationRequested) break;
                card.Reading(line.Row);
                await Speak(line.Text, TalkMode.Normal);
                if (!voice.Speaking && cancel.IsCancellationRequested) break;
            }
        }
        finally { if (!cancel.IsCancellationRequested) card.Reading(null); }
    }
}
