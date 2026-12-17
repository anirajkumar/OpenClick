// Carries out an Agenda request and speaks up when something is due. Nothing here goes to the AI.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using System.Threading.Tasks;
using OpenClick.Core;

namespace OpenClick;

internal sealed class Calendar
{
    private readonly Action<string> say;
    private readonly HashSet<string> told = [];   // Outlook's events; ours carry their own mark
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(30) };
    private Window? card;

    public Calendar(Action<string> say)
    {
        this.say = say;
        timer.Tick += async (_, _) => await Check();
    }

    public void Alerts(bool on)
    {
        timer.IsEnabled = on;
        if (on) _ = Check();
    }

    private static AgendaList Load() => Store.Read<AgendaList>(Settings.AgendaFile) ?? new();

    private static string Say(DateTime when) => when.Date == DateTime.Today ? when.ToString("t") : when.ToString("dddd d MMMM ") + when.ToString("t");

    public async Task<string> Perform(Agenda request)
    {
        var now = DateTime.Now;
        var list = Load();
        switch (request.Kind)
        {
            case AgendaKind.Remind:
                list.Add(new() { Title = request.Title, When = request.When }, now);
                Store.Write(Settings.AgendaFile, list);
                return $"I'll remind you: {request.Title}" + (request.When is { } due ? $", {Say(due)}." : ". No time set.");
            case AgendaKind.Event:
                if (request.When is not { } at) return "When is it? Say it again with a day and time.";
                if (Outlook.Installed && await Task.Run(() => Outlook.Add(request.Title, at)))
                    return $"Added {request.Title} to your Outlook calendar, {Say(at)}.";
                list.Add(new() { Title = request.Title, When = at, IsEvent = true }, now);
                Store.Write(Settings.AgendaFile, list);
                return $"Added {request.Title} to OpenClick's own calendar on this PC, {Say(at)}.";
            case AgendaKind.Events:
                var from = request.From == 0 ? now : now.Date.AddDays(request.From);
                var to = now.Date.AddDays(request.To + 1);
                var found = list.Items.Where(i => i.IsEvent && i.When >= from && i.When < to).Select(i => (i.Title, Start: i.When!.Value)).ToList();
                var missed = "";
                if (Outlook.Installed)
                {
                    if (await Task.Run(() => Outlook.Events(from, to)) is { } theirs) found.AddRange(theirs.Select(e => (e.Title, e.Start)));
                    else missed = " I couldn't read Outlook.";
                }
                else missed = " I can only see events added through OpenClick.";
                if (found.Count == 0) return "Nothing on your calendar then." + missed;
                return $"You have {found.Count}: " + string.Join(", ", found.OrderBy(e => e.Start).Take(8).Select(e => $"{e.Title} at {Say(e.Start)}")) + "." + missed;
            case AgendaKind.Clear:
                list.Items.RemoveAll(i => !i.IsEvent);
                Store.Write(Settings.AgendaFile, list);
                return "I cleared your reminders.";
            default:
                var open = list.Items.Where(i => !i.IsEvent && !i.Told).ToList();
                return open.Count == 0 ? "You have no open reminders in OpenClick."
                    : $"You have {open.Count}: " + string.Join(", ", open.Take(8).Select(i => i.When is { } w ? $"{i.Title} at {Say(w)}" : i.Title)) + ".";
        }
    }

    private async Task Check()
    {
        var now = DateTime.Now;
        var list = Load();
        var lines = list.Due(now);
        if (lines.Count > 0) Store.Write(Settings.AgendaFile, list);
        // Only while Outlook is already open: a timer must not start it.
        if (Outlook.Installed && Outlook.Running && await Task.Run(() => Outlook.Events(now, now.AddMinutes(10))) is { } theirs)
            lines.AddRange(theirs.Where(e => !e.AllDay && e.Start > now && told.Add($"{e.Title}|{e.Start:o}"))
                .Select(e => AgendaList.Soon(e.Title, e.Start - now)));
        if (lines.Count > 0) Alert(string.Join("\n", lines));
    }

    private void Alert(string text)
    {
        card?.Close();
        card = new Window
        {
            Title = "OpenClick reminder", Width = 320, SizeToContent = SizeToContent.Height, Topmost = true, ShowActivated = false,
            ResizeMode = ResizeMode.NoResize, WindowStartupLocation = WindowStartupLocation.CenterScreen, Foreground = Brushes.White,
            Background = new SolidColorBrush(Color.FromRgb(0x24, 0x16, 0x14)),
            Content = new TextBlock { Text = text, FontSize = 14, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Margin = new(18) },
        };
        Overlay.DarkTitleBar(card);
        card.Show();
        say(text.Replace("\n", ". "));
    }
}
