// The day ahead: what is on it, in which order, and how the mascot puts it. Ported from the Mac's DayAhead.swift. Pure.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public class DayAhead
{
    public enum Kind { Overdue, Pinned, Event, Reminder }
    public record Item(string Title, DateTime? Time, Kind Kind);
    /// One thing the mascot says, and the row it is about.
    public record Line(string Text, int? Row);

    public const int Most = 8;

    public IReadOnlyList<Item> Items { get; }
    public int Hidden { get; }
    public IReadOnlyList<string> Habits { get; }

    /// Late things first, then what has no time, then by the clock.
    public DayAhead(IEnumerable<Item> items, IEnumerable<string>? habits = null)
    {
        static int Rank(Item i) => i.Kind == Kind.Overdue ? 0 : i.Time == null ? 1 : 2;
        var sorted = items.Select((item, n) => (item, n)).OrderBy(x => Rank(x.item)).ThenBy(x => x.item.Time ?? DateTime.MinValue).ThenBy(x => x.n).Select(x => x.item).ToList();
        // A long list of late things must not push today's off the card.
        var late = sorted.Where(i => i.Kind == Kind.Overdue).ToList();
        var rest = sorted.Where(i => i.Kind != Kind.Overdue).ToList();
        var lateShown = Math.Min(late.Count, Math.Max(2, Most - rest.Count));
        Items = [.. late.Take(lateShown), .. rest.Take(Most - lateShown)];
        Hidden = sorted.Count - Items.Count;
        Habits = [.. (habits ?? []).Order(StringComparer.Ordinal)];
    }

    public static string Greeting(DateTime at, string name)
    {
        var part = at.Hour < 12 ? "Good morning" : at.Hour < 17 ? "Good afternoon" : "Good evening";
        return name.Length == 0 ? part : $"{part}, {name}";
    }

    /// 'clock' writes a time the way you read it ("5:00 PM").
    public List<Line> Script(string greeting, Func<DateTime, string> clock, bool canRead = true)
    {
        var total = Items.Count + Hidden;
        var count = total == 1 ? "There is one thing for today." : $"There are {total} things for today.";
        var lines = new List<Line> { new($"{greeting}! " + (total > 0 ? count : canRead ? "Nothing is planned for today." : "Let me see your calendar and I'll tell you what's ahead."), null) };
        for (var row = 0; row < Items.Count; row++)
        {
            var item = Items[row];
            var at = item.Time is { } t ? clock(t) : null;
            lines.Add(new(item.Kind switch
            {
                Kind.Overdue => $"Still waiting from before: {item.Title}.",
                Kind.Pinned => at != null ? $"Pinned for {at}: {item.Title}." : $"Pinned: {item.Title}.",
                Kind.Event => at != null ? $"At {at}, {item.Title}." : $"All day: {item.Title}.",
                _ => at != null ? $"Remember, at {at}: {item.Title}." : $"Some time today: {item.Title}.",
            }, row));
        }
        if (Hidden > 0) lines.Add(new($"And {Hidden} more. Ask me for your reminders to hear them.", null));
        var nudges = Habits.Count == 0 ? "" : "I'll also nudge you to " + (Habits.Count == 1 ? Habits[0] : string.Join(", ", Habits.Take(Habits.Count - 1)) + " and " + Habits[^1]) + ". ";
        lines.Add(new(nudges + "Have a good day!", null));
        return lines;
    }

    /// The day this belongs to. It turns at five in the morning, so working past midnight isn't a new day.
    public static string Day(DateTime now) => UsageLog.Day(now.AddHours(-5));

    /// Once a day, when you are really there: awake, unlocked and touching the PC.
    public static bool IsTime(DateTime now, string? shown, double idle, bool visible) => visible && idle < 20 && shown != Day(now);

    /// "What's my day like", "show my day ahead", "brief me".
    public static bool IsRequest(string raw)
    {
        var text = raw.ToLowerInvariant().Replace('’', '\'').Trim().Trim(raw.Where(char.IsPunctuation).Distinct().ToArray()).Trim();
        const string ask = @"^(please |can you |could you )?((show|tell|give|read)( me)?( about)?|what's|what is|what does|how's|how is|how does) (my day( today)?|(my|the) day( ahead| look( like)?| like| summary)( today)?|(my|the) (daily|morning) (summary|briefing))$";
        return Regex.IsMatch(text, ask) || text is "brief me" or "my day" or "my day ahead" or "day ahead";
    }
}
