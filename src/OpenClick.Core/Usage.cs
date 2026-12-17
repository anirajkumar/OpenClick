// Ported from the Mac app's Usage.swift. Tokens OpenClick itself used, per day and model, kept on this PC:
// counts only, never what was asked. Costs are estimates from list prices; the provider's bill is the real figure.
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public record Count(int Requests = 0, int Input = 0, int Output = 0, int CacheRead = 0, int CacheWrite = 0)
{
    public int Tokens => Input + Output + CacheRead + CacheWrite;
    public static Count operator +(Count a, Count b) =>
        new(a.Requests + b.Requests, a.Input + b.Input, a.Output + b.Output, a.CacheRead + b.CacheRead, a.CacheWrite + b.CacheWrite);
}

public class UsageLog
{
    /// "2026-12-17" -> model -> what it used.
    public Dictionary<string, Dictionary<string, Count>> Days { get; set; } = [];
    public string LastModel { get; set; } = "";
    public Count Last { get; set; } = new();

    /// US dollars per million tokens: input, output, cache read. Only prices we know.
    private static readonly (string Prefix, double Input, double Output, double CacheRead)[] Prices =
        [("claude-haiku-5-5", 0.10, 0.50, 0.01), ("claude-sonnet-5-5", 2, 10, 0.10), ("claude-opus-5-5", 4, 20, 0.20)];

    public static double? Cost(Count c, string model)
    {
        if (model.StartsWith("Ollama/")) return 0;   // runs on this PC
        foreach (var p in Prices)
            if (model.StartsWith(p.Prefix))
                return (c.Input * p.Input + c.CacheWrite * p.Input * 1.25 + c.CacheRead * p.CacheRead + c.Output * p.Output) / 1_000_000;
        return null;
    }

    public static string Day(DateTime date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    /// Reads the token counts from a reply in the Claude shape.
    public void Add(string reply, string model, DateTime now)
    {
        JsonNode? usage;
        try { usage = JsonNode.Parse(reply)?["usage"]; }
        catch (Exception e) when (e is JsonException or InvalidOperationException) { return; }
        if (usage is not JsonObject u) return;
        int Number(string key) => u[key] is JsonValue v && v.TryGetValue(out int n) ? n : 0;
        var count = new Count(1, Number("input_tokens"), Number("output_tokens"),
            Number("cache_read_input_tokens"), Number("cache_creation_input_tokens"));
        if (count.Tokens <= 0) return;
        if (!Days.TryGetValue(Day(now), out var models)) Days[Day(now)] = models = [];
        models[model] = models.GetValueOrDefault(model, new()) + count;
        (LastModel, Last) = (model, count);
        foreach (var old in Days.Keys.Order().SkipLast(400).ToList()) Days.Remove(old);
    }
}

public enum UsageKind { Cost, Tokens, Requests, Breakdown, Last, Model }
public enum UsagePeriod { Today, Yesterday, Week, LastWeek, Month, LastMonth, SevenDays, All }

/// "How much have I spent this week?" Answered from the log, with no AI call.
public record UsageQuestion(UsageKind Kind, UsagePeriod Period = UsagePeriod.Today)
{
    public static UsageQuestion? Parse(string task)
    {
        var text = string.Join(' ', Regex.Split(task.ToLowerInvariant(), @"[^\p{L}\p{N}]+").Where(w => w.Length > 0));
        bool Has(string pattern) => Regex.IsMatch(text, $@"\b(?:{pattern})\b");
        if (Has("(which|what) (ai|model|ai model|provider) (am i|are you|is this) (using|on)|(which|what) (ai )?(model|provider) is (this|being used)"))
            return new(UsageKind.Model);
        // It has to be about the AI: money or tokens in general are ordinary questions.
        if (!Has("api|tokens?|ai (cost|bill|usage|spend)|(my|openclick|claude) (usage|spend|spending|bill)|usage (report|summary)|(last|that) (request|task|question|command) cost|have (i|you) (spent|used) (on (ai|you)|so far|today|yesterday|this week|this month)|have you cost"))
            return null;
        if (!Has("how (much|many)|what|show|tell|usage|report|summary|tokens used")) return null;
        var period = Has("yesterday") ? UsagePeriod.Yesterday : Has("last week") ? UsagePeriod.LastWeek
            : Has("this week|the week|weekly") ? UsagePeriod.Week : Has("last month") ? UsagePeriod.LastMonth
            : Has("this month|the month|monthly") ? UsagePeriod.Month : Has("(last|past) (7|seven) days") ? UsagePeriod.SevenDays
            : Has("so far|in total|total|all time|altogether|overall") && !Has("today") ? UsagePeriod.All : UsagePeriod.Today;
        if (Has("(last|that) (request|task|question|command)")) return new(UsageKind.Last);
        if (Has("breakdown|by model|report|summary|most")) return new(UsageKind.Breakdown, period);
        if (Has("requests?|times|calls")) return new(UsageKind.Requests, period);
        if (Has("tokens?") && !Has("cost|money|spent|spend")) return new(UsageKind.Tokens, period);
        return new(UsageKind.Cost, period);
    }

    public bool Includes(string day, DateTime now, DayOfWeek firstDay)
    {
        var today = now.Date;
        var week = today.AddDays(-(((int)today.DayOfWeek - (int)firstDay + 7) % 7));
        var month = new DateTime(today.Year, today.Month, 1);
        var (from, to) = Period switch
        {
            UsagePeriod.Today => (today, today),
            UsagePeriod.Yesterday => (today.AddDays(-1), today.AddDays(-1)),
            UsagePeriod.Week => (week, week.AddDays(6)),
            UsagePeriod.LastWeek => (week.AddDays(-7), week.AddDays(-1)),
            UsagePeriod.Month => (month, month.AddMonths(1).AddDays(-1)),
            UsagePeriod.LastMonth => (month.AddMonths(-1), month.AddDays(-1)),
            UsagePeriod.SevenDays => (today.AddDays(-6), today),
            _ => (DateTime.MinValue, DateTime.MaxValue),
        };
        return string.CompareOrdinal(day, UsageLog.Day(from)) >= 0 && string.CompareOrdinal(day, UsageLog.Day(to)) <= 0;
    }

    private string When => Period switch
    {
        UsagePeriod.Today => "today", UsagePeriod.Yesterday => "yesterday", UsagePeriod.Week => "this week",
        UsagePeriod.LastWeek => "last week", UsagePeriod.Month => "this month", UsagePeriod.LastMonth => "last month",
        UsagePeriod.SevenDays => "in the last seven days", _ => "so far",
    };

    private static string Money(double v) =>
        v == 0 ? "nothing" : v < 0.01 ? "less than one cent" : "about $" + v.ToString("0.00", CultureInfo.InvariantCulture);

    private static string Plural(int n, string word) => $"{n.ToString("N0", CultureInfo.InvariantCulture)} {word}{(n == 1 ? "" : "s")}";

    /// Lines after the first are for the window, not for speech.
    public string Answer(UsageLog log, string provider, string model, DateTime now, DayOfWeek firstDay = DayOfWeek.Monday)
    {
        if (Kind == UsageKind.Model) return $"You're using {provider}, model {model}.";
        if (Kind == UsageKind.Last)
        {
            if (log.Last.Tokens == 0) return "I haven't made an AI request yet.";
            var price = UsageLog.Cost(log.Last, log.LastModel) is { } p ? $"cost {Money(p)} and " : "";
            return $"The last request {price}used {Plural(log.Last.Tokens, "token")}. It was {log.LastModel}.";
        }
        var models = log.Days.Where(d => Includes(d.Key, now, firstDay)).SelectMany(d => d.Value)
            .GroupBy(m => m.Key).Select(g => (Name: g.Key, Count: g.Aggregate(new Count(), (a, m) => a + m.Value))).ToList();
        var total = models.Aggregate(new Count(), (a, m) => a + m.Count);
        if (total.Requests == 0) return $"OpenClick has no AI usage recorded {When}.";
        var known = models.Select(m => UsageLog.Cost(m.Count, m.Name)).OfType<double>().ToList();
        var cost = known.Count == 0 ? "I don't know this model's price"
            : Money(known.Sum()) + (known.Count < models.Count ? " plus models I have no price for" : "");
        var reply = Kind switch
        {
            UsageKind.Tokens => $"You used {Plural(total.Tokens, "token")} {When}. Cost: {cost}.",
            UsageKind.Requests => $"OpenClick made {Plural(total.Requests, "AI request")} {When}. Cost: {cost}.",
            _ => $"AI usage {When}: {cost}. That's {Plural(total.Requests, "request")} and {Plural(total.Tokens, "token")}.",
        };
        reply += " This is an estimate of what OpenClick used; your provider's bill is the exact figure.";
        if (Kind == UsageKind.Breakdown)
            foreach (var m in models.OrderByDescending(m => m.Count.Tokens))
                reply += $"\n• {m.Name}: {Plural(m.Count.Requests, "request")}, {Plural(m.Count.Tokens, "token")}, "
                    + (UsageLog.Cost(m.Count, m.Name) is { } c ? Money(c) : "price unknown");
        return reply;
    }
}

public static class Help
{
    public static bool Matches(string task) =>
        Regex.IsMatch(task.Trim(), @"^(help|what can you do|what else can you do)[\s?.!]*$", RegexOptions.IgnoreCase);

    public const string Text = """
        I can work your PC for you: tell me what to do, typed or with Right Ctrl held.
        • PC, without AI: shut down, restart, sign out (it asks first), sleep, Wi-Fi on or off, Bluetooth, Nearby Sharing
        • Dialogs: "what does this dialog say", then a button's name
        • Voice: "silent mode", "normal mode", "talkative mode", "remember ...", "forget everything"
        • AI use: "how much have I spent today", "tokens used this week", "usage report for this month", "what did the last request cost", "which model am I using"
        • Guides: "how do I ...", then "next", "back", "repeat", "show me", "you do it", "close the guide"
        • Lessons: "show me how to ..." does it while explaining, then "let me try"; "resume" after a stop
        • Calendar, without AI: "remind me to call Sam at 5pm", "add lunch tomorrow at 1pm to my calendar", "what's on my calendar this week", "show my reminders", "clear my reminders"
        • Wellbeing, without AI: "remind me to stand up every 45 minutes", "remind me to stretch every weekday at 9:30", "stop reminding me", "how much screen time today", "how many videos today"
        • Email: "use Gmail for email", "open my work email"; with AI, search and drafts, sent only after "send it"
        • WhatsApp: "send Priya on WhatsApp a message saying …", then "send it"
        • WhatsApp files: "send the invoice PDF to Priya on WhatsApp", then "yes"
        • Camera: "can you see me?", ask about what you show, then "close the camera"
        • With AI: tasks on screen, "explain this page", "explain a jet engine in 3D", "what am I holding?"
        """;
}
