// "Remind me to…", "add … to my calendar", "what's on my calendar". Ported from the Mac app's Agenda.swift.
// Parsed on the PC, no AI. .NET has no date detector, so only the plain ways of saying a time below are read.
using System.Globalization;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public enum AgendaKind { Remind, Event, Events, Reminders, Clear, AskWhat, Timer, CancelTimer, Sticky, AskSticky }

/// Days: 0 is today.
public record Agenda(AgendaKind Kind, string Title = "", DateTime? When = null, int From = 0, int To = 0)
{
    private const RegexOptions Any = RegexOptions.IgnoreCase;

    public static Agenda? Parse(string raw, DateTime now)
    {
        var text = Regex.Replace(raw.Trim().TrimEnd('.', '?', '!', '…', ' '), @"^(hey click[, ]+)?((ok|okay|so|now|alright|all right|and|also|please|can you|could you|i want to|i need to)\b[,. ]*)*", "", Any);
        if (Pinned(text, now) is { } pinned) return pinned;
        var low = text.ToLowerInvariant().Replace('’', '\'');
        bool Has(string pattern) => Regex.IsMatch(low, pattern);

        if (Has(@"^(cancel|stop|clear|delete|end) (the |my )?timer$")) return new(AgendaKind.CancelTimer);
        // From is the length in seconds; 0 means none was said.
        if (Has(@"^((set|start|put|run|create|give me)\b.*\btimer|timer|[\w-]+[ -](second|sec|minute|min|hour)s? timer)\b"))
            return new(AgendaKind.Timer, From: Seconds(low));

        // It has to be about your own day: "meeting notes" or "the events page" are something else.
        const string mine = @"\b(my (calendar|schedule|agenda)|do i have\b.*\b(meetings?|events?|appointments?)|(meetings|events|appointments)( do i have| (for )?(today|tomorrow|this week)|$)|my (next|upcoming) (meeting|event|appointment))\b";
        if (Has(@"^(what|what's|when|when's|show|read|tell me|do i have)\b") && Has(mine))
            return Has(@"\btomorrow\b") ? new(AgendaKind.Events, From: 1, To: 1) : new(AgendaKind.Events, To: Has(@"\b(week|next|upcoming)\b") ? 6 : 0);
        if (Has(@"^(clear|delete|remove) (all )?(my )?reminders$")) return new(AgendaKind.Clear);
        // From: -1 is all of them, 0 today, 1 tomorrow.
        if (Has(@"^(what|what's|when|when's|which|any|show|read|list|tell me|check|do i have|is there)\b.*\breminders?\b") || Has(@"^(my )?reminders (for )?(today|tomorrow)$"))
            return new(AgendaKind.Reminders, From: Has(@"\btomorrow\b") ? 1 : Has(@"\btoday\b") ? 0 : -1);

        // "Remember to call Sam in 10 minutes" is a reminder; "remember to use dark mode" is something to know.
        var remembering = Has(@"^remember to\b") && Split(text, now).When != null;
        if (Has(@"^(remind me|(set|add|create|make) ((a|another|one more) )?(new )?reminder)\b") || remembering)
        {
            var (rest, when) = Split(text, now);
            rest = Strip(rest, @"^(remind me|remember|(set|add|create|make) ((a|another|one more) )?(new )?reminder)\b");
            rest = Tidy(Strip(rest, @"^\s*(to|about|that|for|of)\b"));
            rest = Strip(rest, @"(^|\s+)of$");
            return rest.ToLowerInvariant() is "" or "reminder" or "something" or "me" or "a"
                ? new(AgendaKind.AskWhat, When: when) : new(AgendaKind.Remind, rest, when);
        }
        var adds = Has(@"^(add|create|put|schedule|book|set up)\b");
        if (adds && Has(@"\b(to|on|in|into) (my |the )?calendar\b") || Has(@"^(add|create|schedule|book|set up) (an? )?(meeting|event|appointment)\b"))
        {
            var (rest, when) = Split(text, now);
            rest = Strip(rest, @"\b(to|on|in|into) (my |the )?calendar\b");
            rest = Strip(rest, @"^(add|create|put|schedule|book|set up)\b");
            rest = Strip(rest, @"^\s*(an? )?(new )?(event|calendar event)\b");
            rest = Tidy(Strip(rest, @"^\s*(an?|called|named|for)\b"));
            return new(AgendaKind.Event, rest.Length == 0 ? "Event" : char.ToUpper(rest[0]) + rest[1..], when);
        }
        return null;
    }

    /// "Got it" closes the reminder on screen (false), "close all reminders" every one (true).
    /// Only asked while one is showing.
    public static bool? Acknowledgement(string text)
    {
        var low = Regex.Replace(text.ToLowerInvariant().Replace('’', '\''), @"^[^a-z]+|[^a-z]+$", "");
        if (Regex.IsMatch(low, @"^(close|clear|dismiss|remove) (all( of)? (the |my )?((sticky|pinned) )?|(the |my )?(sticky|pinned) )(reminders|notes)$")) return true;
        return Regex.IsMatch(low, @"^(ok(ay)?,? )?(got it|noted|acknowledged?|dismiss( it| that| (the )?reminder)?|close (the )?reminder|i('ve| have)? done (it|that))(,? (thanks|thank you))?$")
            ? false : null;
    }

    /// A sticky one is an ordinary reminder with the word taken out.
    private static Agenda? Pinned(string text, DateTime now)
    {
        const string marker = @"\b(sticky|pinned) |^pin (?=(a |an )?(reminder|note)\b)|,? (and )?(keep it |leave it )?(until|till) i (close|acknowledge|dismiss) it\b";
        if (!Regex.IsMatch(text, marker, Any)) return null;
        var plain = Regex.Replace(Regex.Replace(text, marker, "", Any), @"\bnote\b", "reminder", Any).Trim();
        if (Regex.IsMatch(plain, @"^(a |an )?reminder\b", Any)) plain = "set " + plain;
        return Parse(Regex.Replace(plain, @":(?!\d)", " "), now) switch
        {
            { Kind: AgendaKind.Remind } r => r with { Kind = AgendaKind.Sticky },
            { Kind: AgendaKind.AskWhat } a => a with { Kind = AgendaKind.AskSticky },
            _ => null,
        };
    }

    private static readonly string[] Ones = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"];
    private static readonly string[] Tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"];

    private static double Count(string said)
    {
        if (double.TryParse(said, NumberStyles.Float, CultureInfo.InvariantCulture, out var n)) return n;
        if (said is "a" or "an") return 1;
        return said.Split(' ', '-').Sum(w => Array.IndexOf(Ones, w) is >= 0 and var o ? o + 1 : Array.IndexOf(Tens, w) is >= 0 and var t ? (t + 2) * 10 : 0);
    }

    /// "2 mins", "one minute 30 seconds", "half an hour": the lengths in the sentence, added up.
    private static int Seconds(string text)
    {
        var words = text.Replace("a quarter of an ", "0.25 ").Replace("a quarter of a ", "0.25 ").Replace("half an ", "0.5 ").Replace("half a ", "0.5 ");
        // "an hour and a half", "2 and a half minutes"
        words = Regex.Replace(words, @"\b(an?|one|\d+|two|three|four|five|six|seven|eight|nine|ten) (hour|minute|day)s? and a half\b", m => $"{Count(m.Groups[1].Value) + 0.5} {m.Groups[2].Value}s");
        words = Regex.Replace(words, @"\b(an?|one|\d+|two|three|four|five|six|seven|eight|nine|ten) and a half (hour|minute|day)s?\b", m => $"{Count(m.Groups[1].Value) + 0.5} {m.Groups[2].Value}s");
        var total = Regex.Matches(words, $@"((?:\b(?:{string.Join('|', Tens)})[ -])?(?:[\d.]+|[a-z]+))[ -]?(hour|hr|minute|min|second|sec|day)s?\b")
            .Sum(m => Count(m.Groups[1].Value) * (m.Groups[2].Value[0] == 'h' ? 3600 : m.Groups[2].Value[0] == 'm' ? 60 : m.Groups[2].Value[0] == 'd' ? 86400 : 1));
        return (int)Math.Min(total, 1_000_000);
    }

    /// The countdown, to the millisecond.
    public static string Clock(TimeSpan left)
    {
        if (left < TimeSpan.Zero) left = TimeSpan.Zero;
        var time = $"{left.Minutes:00}:{left.Seconds:00}.{left.Milliseconds:000}";
        return left.TotalHours >= 1 ? $"{(int)left.TotalHours}:{time}" : time;
    }

    public static string Length(int seconds) => string.Join(", ",
        new[] { (seconds / 3600, "hour"), (seconds / 60 % 60, "minute"), (seconds % 60, "second") }
            .Where(p => p.Item1 > 0).Select(p => $"{p.Item1} {p.Item2}{(p.Item1 == 1 ? "" : "s")}"));

    /// The answer to "What should I remind you about?".
    public static Agenda Answer(string said, DateTime? when, DateTime now)
    {
        var text = said.Trim().TrimEnd('.', '?', '!', ' ');
        return Parse("remind me to " + text, now) is { Kind: AgendaKind.Remind } told
            ? told with { When = told.When ?? when } : new(AgendaKind.Remind, text, when);
    }

    private static string Strip(string text, string pattern) => Regex.Replace(text, pattern, "", Any).Trim();

    private static string Tidy(string text) =>
        Strip(Strip(string.Join(' ', text.Split(' ', StringSplitOptions.RemoveEmptyEntries)), @"\s+(at|on|by|for)$"), @"^(to|about)\s+");

    private const string Months = "january|february|march|april|may|june|july|august|september|october|november|december";

    /// Takes the time out of the sentence.
    private static (string Left, DateTime? When) Split(string text, DateTime now)
    {
        var rest = text;
        Match? Take(string pattern)
        {
            var m = Regex.Match(rest, pattern, Any);
            if (!m.Success) return null;
            rest = rest.Remove(m.Index, m.Length);
            return m;
        }

        // "in 20 minutes", "in an hour and a half", "in 2 hours 30 minutes", "in half an hour"
        const string length = @"(?:half an?|a quarter of an?|[a-z0-9.-]+(?: and a half)?) (?:hour|hr|minute|min|day)s?(?: and a half)?";
        var inside = Regex.Match(rest, $@"\bin {length}(?:(?:,? and|,?) {length})*\b", Any);
        if (inside.Success && Seconds(inside.Value.ToLowerInvariant()) is > 0 and var seconds)
        {
            rest = rest.Remove(inside.Index, inside.Length);
            return (rest, now.AddSeconds(seconds));
        }

        DateTime? day = null;
        var evening = false;
        var dated = Take($@"\b(?:on )?(?:the )?(\d{{1,2}})(?:st|nd|rd|th)? (?:of )?({Months})\b") is { } dm ? (dm.Groups[1].Value, dm.Groups[2].Value)
            : Take($@"\b(?:on )?({Months}) (\d{{1,2}})(?:st|nd|rd|th)?\b") is { } md ? (md.Groups[2].Value, md.Groups[1].Value)
            : ((string, string)?)null;
        if (dated is var (number, month))
        {
            var m = DateTime.ParseExact(month, "MMMM", CultureInfo.InvariantCulture).Month;
            var d = int.Parse(number);
            if (d >= 1 && d <= DateTime.DaysInMonth(now.Year, m))
            {
                day = new DateTime(now.Year, m, d);
                if (day < now.Date) day = day.Value.AddYears(1);
            }
        }
        else if (Take(@"\b(today|tonight|tomorrow)( morning| afternoon| evening| night)?\b") is { } word)
        {
            day = word.Groups[1].Value.Equals("tomorrow", StringComparison.OrdinalIgnoreCase) ? now.Date.AddDays(1) : now.Date;
            evening = Regex.IsMatch(word.Value, "tonight|afternoon|evening|night", Any);
        }
        else if (Take(@"\b(?:on |next )?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b") is { } week)
        {
            var wanted = Enum.Parse<DayOfWeek>(week.Groups[1].Value, true);
            var ahead = ((int)wanted - (int)now.DayOfWeek + 7) % 7;
            day = now.Date.AddDays(ahead == 0 ? 7 : ahead);
        }

        TimeSpan? time = null;
        if (Take(@"\b(?:at )?(noon|midday|midnight)\b") is { } named)
            time = TimeSpan.FromHours(named.Groups[1].Value.Equals("midnight", StringComparison.OrdinalIgnoreCase) ? 0 : 12);
        else if ((Take(@"\b(?:at )?(\d{1,2})(?::(\d{2}))? ?([ap])\.?m\b\.?") ?? Take(@"\bat (\d{1,2})(?::(\d{2}))?()\b") ?? Take(@"\b(\d{1,2}):(\d{2})()\b")) is { } clock)
        {
            var hour = int.Parse(clock.Groups[1].Value);
            var minute = clock.Groups[2].Success && clock.Groups[2].Value.Length > 0 ? int.Parse(clock.Groups[2].Value) : 0;
            var half = clock.Groups[3].Value.ToLowerInvariant();
            if (half == "p" && hour < 12) hour += 12;
            if (half == "a" && hour == 12) hour = 0;
            // "At 5" with no am or pm means the afternoon; so does "tonight at 9".
            if (half.Length == 0 && hour < 12 && (evening || hour is >= 1 and <= 6 && !clock.Groups[1].Value.StartsWith('0'))) hour += 12;
            if (hour < 24 && minute < 60) time = new TimeSpan(hour, minute, 0);
        }

        if (day == null && time == null) return (text, null);
        var when = (day ?? now.Date) + (time ?? TimeSpan.FromHours(evening ? 19 : 9));
        if (day == null && when <= now) when = when.AddDays(1);
        return (rest, when);
    }
}

public class Item
{
    public string Title { get; set; } = "";
    public DateTime? When { get; set; }
    public bool IsEvent { get; set; }
    public bool Told { get; set; }
}

/// OpenClick's own reminders and events, kept on this PC.
public class AgendaList
{
    public List<Item> Items { get; set; } = [];

    public void Add(Item item, DateTime now)
    {
        Items.RemoveAll(i => i.IsEvent && i.When < now.AddDays(-1));
        Items.Add(item);
        if (Items.Count > 500) Items.RemoveRange(0, Items.Count - 500);
    }

    /// What to speak up about now; each is marked so that it is said once.
    public List<string> Due(DateTime now)
    {
        var lines = new List<string>();
        foreach (var item in Items.Where(i => !i.Told && i.When != null))
        {
            var away = item.When!.Value - now;
            var due = item.IsEvent ? away > TimeSpan.Zero && away <= TimeSpan.FromMinutes(10)
                                   : away <= TimeSpan.Zero && away > TimeSpan.FromMinutes(-30);
            if (!due) continue;
            item.Told = true;
            lines.Add(item.IsEvent ? Soon(item.Title, away) : "Reminder: " + item.Title);
        }
        return lines;
    }

    /// What to say about the reminders: day -1 is all of them, the next dated ones first.
    public string Reminders(int day, DateTime now, Func<DateTime, string> say)
    {
        var open = Items.Where(i => !i.IsEvent && !i.Told).ToList();
        if (open.Count == 0) return "You have no open reminders in OpenClick.";
        string Names(IEnumerable<Item> list) => string.Join(", ", list.Take(8).Select(i => i.Title));
        if (day < 0)
        {
            var next = open.Where(i => i.When > now).OrderBy(i => i.When).Take(3).ToList();
            return next.Count == 0 ? $"Nothing is coming up. You have {open.Count} open, including: {Names(open)}."
                : $"Coming up: {string.Join("; ", next.Select(i => $"{i.Title}, {say(i.When!.Value)}"))}. You have {open.Count} open in all.";
        }
        var start = now.Date.AddDays(day);
        var due = open.Where(i => i.When >= start && i.When < start.AddDays(1)).OrderBy(i => i.When).ToList();
        var overdue = day == 0 ? open.Count(i => i.When < start) : 0;
        var name = day == 0 ? "today" : "tomorrow";
        return (due.Count == 0 ? $"Nothing is due {name}." : $"{due.Count} due {name}: {Names(due)}.") + (overdue == 0 ? "" : $" You also have {overdue} overdue.");
    }

    public static string Soon(string title, TimeSpan away)
    {
        var minutes = Math.Max(1, (int)away.TotalMinutes);
        return $"In {minutes} minute{(minutes == 1 ? "" : "s")}: {title}";
    }
}
