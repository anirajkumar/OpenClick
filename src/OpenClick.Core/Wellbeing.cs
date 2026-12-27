// Ported from the Mac app's Wellbeing.swift: repeating nudges, time at the computer and a daily video limit.
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

/// Days of the week and a time.
public record Schedule(DayOfWeek[] Days, int Hour, int Minute)
{
    public string Text
    {
        get
        {
            var days = Days.Order().ToList();
            var which = days.Count == 7 ? "every day"
                : days.SequenceEqual([DayOfWeek.Monday, DayOfWeek.Tuesday, DayOfWeek.Wednesday, DayOfWeek.Thursday, DayOfWeek.Friday]) ? "weekdays"
                : string.Join(", ", days.Select(d => d.ToString()[..3]));
            return $"{which} at {Hour}:{Minute:00}";
        }
    }

    /// Due from its time until ten minutes after, so a sleeping PC doesn't nag hours later.
    public bool IsDue(DateTime now)
    {
        var late = now.Hour * 60 + now.Minute - (Hour * 60 + Minute);
        return Days.Contains(now.DayOfWeek) && late is >= 0 and < 10;
    }
}

public enum WellbeingKind { Every, Weekly, Stop, List, ScreenTime, Videos }

public record Wellbeing(WellbeingKind Kind, string? Title = null, int Minutes = 0, Schedule? Schedule = null)
{
    public static Wellbeing? Parse(string raw)
    {
        var text = Regex.Replace(raw.ToLowerInvariant().Trim().Trim('.', '!', '?', ' '), "^(hey click[, ]+)?(please |can you |could you )?", "");
        if (ParseWeekly(text) is { } weekly) return weekly;
        Match M(string pattern) => Regex.Match(text, pattern);
        if (M(@"^remind me (?:to )?(.+?) every (\d{1,4} |an? |half an? )?(minute|min|hour)s?$") is { Success: true } every)
        {
            var amount = every.Groups[2].Value.Trim();
            var count = amount.StartsWith("half") ? 0.5 : double.TryParse(amount, out var n) ? n : 1;
            return new(WellbeingKind.Every, every.Groups[1].Value, Math.Max(1, (int)(count * (every.Groups[3].Value == "hour" ? 60 : 1))));
        }
        if (M(@"^stop (all )?(the |my )?(reminders|nudges|reminding me)$").Success) return new(WellbeingKind.Stop);
        if (M("^stop reminding me (?:to |about )?(.+)$") is { Success: true } stop) return new(WellbeingKind.Stop, stop.Groups[1].Value);
        if (M(@"^(what|show|list).*\b(nudges|repeating reminders|regular reminders)\b").Success) return new(WellbeingKind.List);
        if (M(@"^(how much (screen|computer) time\b|how (much time|long) (have i|did i|i have|i've)\b.*\b(computer|pc|screen|apps?)\b|(what|show).*\b(screen time|computer usage|apps? (did )?i use))").Success)
            return new(WellbeingKind.ScreenTime);
        return M(@"^how many (videos|reels|shorts)\b").Success ? new(WellbeingKind.Videos) : null;
    }

    /// "… every Monday and Thursday at 7 am", "every weekday at 9:30 …".
    private static Wellbeing? ParseWeekly(string text)
    {
        var remembering = text.StartsWith("remember to ");
        if (!text.StartsWith("remind me ") && !remembering) return null;
        var rest = text[(remembering ? 12 : 10)..].Replace(".m.", "m").Replace(".m", "m");
        // "every night", "every morning", "daily": every day, at a time of day.
        var allDays = Regex.IsMatch(rest, @"\bdaily\b|\bevery (night|evening|morning|afternoon)\b");
        const string day = "(?:sun|mon|tues|wednes|thurs|fri|satur)days?|weekdays?|weekends?|day";
        // "every Monday", "on Mondays and Fridays": a plain "on Friday" is a one-off for the calendar.
        var when = Regex.Match(rest, $@"\b(?:(?:on )?every|on(?= \w+days\b)) (?:{day})\b(?:(?:, and| and|,)? (?:every )?(?:{day})\b)*");
        if (!when.Success && !allDays) return null;
        var days = new HashSet<DayOfWeek>();
        if (allDays) days.UnionWith(Enum.GetValues<DayOfWeek>());
        foreach (var word in Regex.Split(when.Success ? when.Value : "", @"[^a-z]+"))
        {
            if (word == "day") days.UnionWith(Enum.GetValues<DayOfWeek>());
            else if (word.StartsWith("weekday")) days.UnionWith(Enum.GetValues<DayOfWeek>().Where(d => d is not (DayOfWeek.Saturday or DayOfWeek.Sunday)));
            else if (word.StartsWith("weekend")) days.UnionWith([DayOfWeek.Saturday, DayOfWeek.Sunday]);
            else
                foreach (var d in Enum.GetValues<DayOfWeek>())
                    if (word.StartsWith(d.ToString()[..3].ToLowerInvariant())) days.Add(d);
        }
        if (when.Success) rest = rest.Remove(when.Index, when.Length);
        var period = Regex.Match(rest, @"\b(?:every |in the |at |on )?(night|evening|morning|afternoon)\b|\bdaily\b");
        var part = period.Groups[1].Value;
        if (period.Success) rest = rest.Remove(period.Index, period.Length);
        // A bare number only counts as a time after "at" or with am/pm or minutes.
        var time = Regex.Matches(rest, @"\b(?:at )?(\d{1,2})(?::(\d\d))? ?(am|pm)?\b")
            .LastOrDefault(m => m.Value.StartsWith("at ") || m.Groups[2].Success || m.Groups[3].Success);
        if (days.Count == 0 || time == null && part.Length == 0) return null;
        // With no time said: morning 8, afternoon 14, evening 18, night 21.
        var hour = part switch { "morning" => 8, "afternoon" => 14, "evening" => 18, "night" => 21, _ => 9 };
        var minute = 0;
        if (time != null)
        {
            hour = int.Parse(time.Groups[1].Value);
            minute = time.Groups[2].Success ? int.Parse(time.Groups[2].Value) : 0;
            if (time.Groups[3].Success) hour = hour % 12 + (time.Groups[3].Value == "pm" ? 12 : 0);
            else if (part is "evening" or "afternoon" && hour < 12) hour += 12;
            else if (part == "night") hour = hour == 12 ? 0 : hour is >= 6 and < 12 ? hour + 12 : hour;
        }
        if (hour >= 24 || minute >= 60) return null;
        var title = string.Join(' ', (time == null ? rest : rest.Remove(time.Index, time.Length)).Split(' ', StringSplitOptions.RemoveEmptyEntries));
        title = Regex.Replace(title, "^(to|about) ", "");
        return new(WellbeingKind.Weekly, title.Length == 0 ? "check your reminder" : title, Schedule: new([.. days.Order()], hour, minute));
    }

    /// Counts working time towards each nudge (title -> minutes) and returns those now due. 'idle' is the time since the last
    /// touch; 'gap' the wall-clock time since the last count, which is long only when the PC slept.
    public static List<string> Due(IReadOnlyDictionary<string, int> nudges, Dictionary<string, int> waited, int tick, double idle, double gap, bool watching = false)
    {
        foreach (var gone in waited.Keys.Where(k => !nudges.ContainsKey(k)).ToList()) waited.Remove(gone);   // switched off: starts afresh next time
        var away = watching ? 0 : idle;   // watching a video counts as being there
        // Opening the laptop, or coming back after half an hour, starts every count again.
        if (gap >= 300 || away >= 1800) waited.Clear();
        if (away >= 300)
        {
            // Five minutes away is already a rest for eyes and legs.
            foreach (var title in nudges.Keys.Where(t => Regex.IsMatch(t, @"\b(eyes?|stand|break|stretch|rest|walk)", RegexOptions.IgnoreCase))) waited[title] = 0;
            return [];
        }
        var due = new List<string>();
        foreach (var title in nudges.Keys.Order())
        {
            waited[title] = waited.GetValueOrDefault(title) + tick;
            if (waited[title] < nudges[title] * 60) continue;
            waited[title] = 0;
            due.Add(title);
        }
        return due;
    }

    /// The video a page address shows, or null. Feeds and search pages aren't videos.
    public static string? VideoId(string address)
    {
        if (!address.Contains("://")) address = "https://" + address;   // address bars leave it off
        if (!Uri.TryCreate(address, UriKind.Absolute, out var url)) return null;
        var host = url.Host.ToLowerInvariant();
        var path = url.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        bool On(string site) => host == site || host.EndsWith("." + site);
        var first = path.Length > 0 ? path[0] : "";
        var next = path.Length > 1 ? path[1] : null;
        string? id = null;
        if (On("youtube.com"))
            id = first == "watch" ? Regex.Match(url.Query, "[?&]v=([^&]+)") is { Success: true } v ? v.Groups[1].Value : null
                : first == "shorts" ? next : null;
        else if (On("instagram.com")) id = first is "reel" or "reels" ? next : null;
        else if (On("tiktok.com")) id = path.Length > 2 && path[1] == "video" ? path[2] : null;
        else if (On("netflix.com")) id = first == "watch" ? next : null;
        else if (On("facebook.com")) id = first == "reel" ? next : null;
        else if (On("vimeo.com")) id = int.TryParse(first, out _) ? first : null;
        return id == null ? null : $"{host.Replace("www.", "")}/{id}";
    }

    /// Warn on the first video over the limit, then every five more.
    public static bool Warns(int count, int limit) => count > limit && (count - limit - 1) % 5 == 0;
}

/// What the user asked for, kept on this PC.
public class Care
{
    public Dictionary<string, int> Nudges { get; set; } = [];
    public Dictionary<string, Schedule> Schedules { get; set; } = [];
    public bool Track { get; set; }
    public int VideoLimit { get; set; } = 5;
}

/// What was used on one day. Video addresses are kept only as fingerprints.
public class Day
{
    public string Date { get; set; } = "";
    public Dictionary<string, int> Seconds { get; set; } = [];   // app name -> time
    public HashSet<string> Videos { get; set; } = [];

    /// True when this video is new today.
    public bool Watched(string id) => Videos.Add(Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(id)), 0, 8));

    public static string Span(int seconds)
    {
        var minutes = seconds / 60;
        return minutes < 60 ? $"{minutes} minute{(minutes == 1 ? "" : "s")}" : $"{minutes / 60} h {minutes % 60} min";
    }

    public string Summary() => Seconds.Count == 0 ? "I have no computer time recorded today yet."
        : $"Today: {Span(Seconds.Values.Sum())} at the computer. Most used: " +
          string.Join(", ", Seconds.OrderByDescending(a => a.Value).Take(4).Select(a => $"{a.Key} {Span(a.Value)}")) + ".";
}
