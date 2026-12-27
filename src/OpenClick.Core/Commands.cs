// Instant commands with no AI call: apps, sites, keys and window arranging. Mirrors the Mac's parsers, with Windows keys.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public enum FastKind { Keys, OpenUrl, OpenApp, QuitApp, Minimize, Lock }

public record FastCommand(FastKind Kind, string Value = "", int Times = 1, string? App = null)
{
    private static readonly string[] Fillers = ["hey click", "okay", "ok", "please", "can you", "could you", "would you", "will you", "i want you to", "just"];
    private static readonly string[] Numbers = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];

    private static readonly (string Pattern, string Combo)[] KeyCommands =
    [
        ("(reload|refresh)( this| the)?( page| tab)?", "ctrl+r"),
        ("select all", "ctrl+a"), ("copy( that| this| it)?", "ctrl+c"), ("paste( it| that| here)?", "ctrl+v"),
        ("undo( that)?", "ctrl+z"), ("redo( that)?", "ctrl+y"), ("cut( that| this| it)?", "ctrl+x"),
        ("save( this| it| the file| the document)?", "ctrl+s"),
        ("(press |hit )?(enter|return)", "Return"), ("(press |hit )?tab", "Tab"),
        ("(press |hit )?(delete|backspace)", "backspace"), ("(press |hit )?space( bar)?", "space"),
        ("new line|next line", "shift+Return"),
        ("scroll down|page down", "pagedown"), ("scroll up|page up", "pageup"),
        ("(go )?back", "alt+left"), ("(go )?forward", "alt+right"),
        ("(go to (the )?)?next tab", "ctrl+Tab"), ("(go to (the )?)?previous tab", "ctrl+shift+Tab"),
        ("zoom in", "ctrl+="), ("zoom out", "ctrl+-"), ("actual size|reset zoom", "ctrl+0"),
        ("find( (on|in) (this |the )?page)?", "ctrl+f"), ("bookmark( this)?( page| tab)?", "ctrl+d"),
        ("(reopen|restore)( the| my)?( last)?( closed)? tab", "ctrl+shift+t"),
        ("(open )?(a )?(new )?(private|incognito) window", "ctrl+shift+n"),
        ("(open |show )?(my |the )?(browser |browsing )?history", "ctrl+h"),
        ("(scroll |go )?(to )?(the )?top( of (the )?page)?", "ctrl+home"),
        ("(scroll |go )?(to )?(the )?bottom( of (the )?page)?", "ctrl+end"),
        ("(enter |exit |toggle )?full screen( mode)?", "f11"),
        ("switch (app|apps|application)|next app", "alt+Tab"),
        ("search (my |the )?(pc|computer)", "win+s"),
        ("show all( my)? windows|task view", "win+Tab"),
        ("print( this)?( page)?", "ctrl+p"),
    ];

    public static readonly Dictionary<string, string> Sites = new()
    {
        ["youtube"] = "youtube.com", ["gmail"] = "mail.google.com", ["google maps"] = "maps.google.com", ["maps"] = "maps.google.com",
        ["github"] = "github.com", ["twitter"] = "x.com", ["linkedin"] = "linkedin.com", ["facebook"] = "facebook.com",
        ["amazon"] = "amazon.com", ["netflix"] = "netflix.com", ["irctc"] = "irctc.co.in", ["chatgpt"] = "chatgpt.com",
    };

    /// Domain-like text ("irctc.co.in", "wp24x7 dot com") becomes a URL.
    /// Words around site names that ask for nothing but opening them.
    private static readonly HashSet<string> Linking = new(("a an the and then also with for on in to of at is as each every one two three four five six seven eight "
        + "nine ten 1 2 3 4 5 6 7 8 9 10 first second third fourth last other another onewith new separate different tab tabs window browser website websites "
        + "site sites open go load launch show add create make me my up please").Split(' '));

    private static readonly (string Said, string App)[] Browsers =
        [("google chrome", "google chrome"), ("microsoft edge", "microsoft edge"), ("chrome", "google chrome"), ("firefox", "firefox"), ("edge", "microsoft edge"), ("brave", "brave")];

    /// Said quickly, "another one with x.com" is heard as "another onewithx.com". Split only when the sentence
    /// is about several tabs or sites, so a real address such as oneforall.com stays whole.
    public static string SplitGlued(string text)
    {
        if (!Regex.IsMatch(text, @"\b(tabs|another|websites|sites|one with|one for)\b|\bone with[a-z0-9-]+\.", RegexOptions.IgnoreCase)) return text;
        var split = Regex.Replace(text, @"\b(and)?(?:one(with|for)|one (with))(?=[a-z0-9-]+\.[a-z])", "$1 one $2$3 ", RegexOptions.IgnoreCase);
        return Regex.Replace(split, "  +", " ").Trim();
    }

    /// "Open Chrome with three tabs, one for google.com, one with facebook.com and one with x.com": each site
    /// in turn, which gives each its own tab. Null when any word asks for something more.
    public static List<FastCommand>? SeveralSites(string raw)
    {
        var t = SplitGlued(raw.ToLowerInvariant().Replace(" dot ", "."));
        t = " " + string.Join(" ", new string(t.Select(c => char.IsLetterOrDigit(c) || c is '.' or '-' ? c : ' ').ToArray())
            .Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(w => w.Trim('.', '-'))) + " ";
        foreach (var filler in Fillers)
            while (t.StartsWith(" " + filler + " ", StringComparison.Ordinal)) t = t[(filler.Length + 1)..];
        if (!Regex.IsMatch(t, "^ (open|go to|launch|load|show me) |^ (add|create|make) (.* )?tabs? ")) return null;
        string? app = null;
        foreach (var (said, name) in Browsers)
        {
            if (!t.Contains($" {said} ")) continue;
            if (app != null) return null;   // two browsers: not simply a list
            app = name;
            t = t.Replace($" {said} ", " ");
        }
        var found = new List<string>();
        foreach (var word in t.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            if (Linking.Contains(word)) continue;
            var url = word.Contains('.') ? Url(word) : word == "google" ? "https://google.com" : Sites.TryGetValue(word, out var host) ? "https://" + host : null;
            if (url == null) return null;
            found.Add(url);
        }
        return found.Count is >= 2 and <= 10 ? found.Select(u => new FastCommand(FastKind.OpenUrl, u, App: app)).ToList() : null;
    }

    public static string? Url(string text)
    {
        var words = text.Replace(" dot ", ".").Split(' ', StringSplitOptions.RemoveEmptyEntries);
        // A name heard as two or three words ("my shop.com") is joined; a sentence never is.
        if (words.Length > 3 || words[..^Math.Min(1, words.Length)].Any(w => w.Contains('.') || Linking.Contains(w))) return null;
        var spoken = string.Concat(words);
        return Regex.IsMatch(spoken, @"^[a-z0-9-]+(\.[a-z0-9-]+)+$") ? "https://" + spoken : null;
    }

    private static string? Site(string name) => Sites.TryGetValue(name, out var host) ? "https://" + host : null;

    public static FastCommand? Parse(string raw)
    {
        var t = new string(raw.ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) || c is '.' or '-' ? c : ' ').ToArray());
        t = string.Join(" ", t.Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Select(w => Array.IndexOf(Numbers, w) is var n and >= 0 ? (n + 1).ToString() : w)).Trim('.', '-', ' ');
        foreach (var filler in Fillers)
            while (t.StartsWith(filler + " ", StringComparison.Ordinal)) t = t[(filler.Length + 1)..];
        foreach (var suffix in new[] { " please", " for me", " now" })
            if (t.EndsWith(suffix, StringComparison.Ordinal)) t = t[..^suffix.Length];
        if (t.Length == 0) return null;

        var m = Regex.Match(t, @"^(?:open |create |make |start |add )?(?:(\d+) |a |another )?(?:new |another )?(tab|window)s?$");
        if (m.Success && (t.Contains("new") || t.Contains("another") || m.Groups[1].Success || t.StartsWith("open ")))
            return new(FastKind.Keys, m.Groups[2].Value == "tab" ? "ctrl+t" : "ctrl+n", Count(m.Groups[1].Value));
        m = Regex.Match(t, @"^close (?:(\d+) |this |the |current |a |all )?(tab|window)s?$");
        if (m.Success) return new(FastKind.Keys, "ctrl+w", Count(m.Groups[1].Value));
        if (Regex.IsMatch(t, "^(?:minimi[sz]e|hide)( this| the)?( window| app)?$")) return new(FastKind.Minimize);
        if (Regex.IsMatch(t, "^lock( the| my)?( screen| pc| computer)$")) return new(FastKind.Lock);
        foreach (var (pattern, combo) in KeyCommands)
            if (Regex.IsMatch(t, "^(?:" + pattern + ")$")) return new(FastKind.Keys, combo);
        m = Regex.Match(t, "^(?:search|google|search google|search on google|search google for|search for|google search for) (?:for )?(.+)$");
        if (m.Success) return MoreThanSearch(m.Groups[1].Value) ? null : new(FastKind.OpenUrl, "https://www.google.com/search?q=" + Uri.EscapeDataString(m.Groups[1].Value));
        m = Regex.Match(t, "^(?:open|go to|launch|start|show me) (.+)$");
        if (m.Success)
        {
            var rest = m.Groups[1].Value;
            var at = rest.LastIndexOf(" in ", StringComparison.Ordinal);
            if (at > 0 && (Url(rest[..at]) ?? Site(rest[..at])) is { } there) return new(FastKind.OpenUrl, there, App: rest[(at + 4)..]);
            if ((Url(rest) ?? Site(rest)) is { } url) return new(FastKind.OpenUrl, url);
            // App names are short; a long target is a task for the model, not an app.
            return rest.Split(' ').Length > 3 || Regex.IsMatch(rest, @"^(the )?(first|second|third|last|next|top)\b|^\d+ ") ? null : new(FastKind.OpenApp, Strip(rest));
        }
        m = Regex.Match(t, "^(?:quit|exit|kill|close|stop) (.+)$");
        return m.Success && m.Groups[1].Value.Split(' ').Length <= 3 && Strip(m.Groups[1].Value) is var app
            && app is not ("it" or "this" or "that" or "listening" or "talking" or "speaking" or "reminding me")
            && !NoAppMeant.Contains(app)
            ? new(FastKind.QuitApp, app) : null;
    }

    // Nothing here names an app: guessing would close the wrong one, or OpenClick itself. The AI looks at the screen.
    private static readonly HashSet<string> NoAppMeant = ["app", "apps", "application", "everything", "all", "popup", "pop up", "pop-up", "window", "windows",
        "tab", "tabs", "dialog", "program", "page", "notification", "notifications", "message", "openclick", "open click", "click", "the app"];

    private static readonly string SearchSites = "amazon|flipkart|ebay|walmart|youtube|netflix|spotify|github|gmail|maps|explorer|finder|notepad|notes|word|excel|outlook|chrome|edge|firefox|settings|whatsapp|facebook|twitter|linkedin|instagram";

    /// "Search for flights and pick the cheapest" or "search for shoes on Amazon" is more than a web search.
    private static bool MoreThanSearch(string query) =>
        Regex.IsMatch(query, @"\b(and|then) (then )?(pick|choose|select|open|click|compare|find|buy|add|book|play|show|read|sort|filter|go|tell|send|email|copy|save)\b")
        || Regex.IsMatch(query, $@"\b(on|in|at|using|with) (the )?({SearchSites})\b");

    private static int Count(string digits) => int.TryParse(digits, out var n) ? Math.Clamp(n, 1, 10) : 1;

    private static string Strip(string name) => Regex.Replace(Regex.Replace(name, "^(the|my) ", ""), " (app|application)$", "");

    /// One command, or several joined by "and" / "then" (all must be instant commands).
    public static List<FastCommand>? Sequence(string raw)
    {
        if (SeveralSites(raw) is { } sites) return sites;
        var parts = Regex.Split(raw.ToLowerInvariant(), " and then | then |, then | and |, ").Where(p => p.Length > 0).ToArray();
        if (parts.Length > 1)
        {
            var all = parts.Select(Parse).ToList();
            if (all.All(c => c != null)) return all!;
        }
        return Parse(raw) is { } one ? [one] : null;
    }
}

public enum Slot { TopLeft, TopRight, BottomLeft, BottomRight, Left, Right, Top, Bottom, Full }

public enum PlaceKind { Current, NewWindow, Url, Folder, App }

/// Tiling windows and opening folders by voice. Anything not fully understood returns null, so it goes to the model.
public record WindowStep(PlaceKind Kind, string Target, Slot? Slot)
{
    public static readonly string[] Folders = ["downloads", "documents", "desktop", "pictures", "videos", "movies", "music", "home"];

    private static readonly (string Name, Slot Slot)[] Slots =
    [
        ("top left", Core.Slot.TopLeft), ("top right", Core.Slot.TopRight), ("bottom left", Core.Slot.BottomLeft), ("bottom right", Core.Slot.BottomRight),
        ("left", Core.Slot.Left), ("right", Core.Slot.Right), ("top", Core.Slot.Top), ("bottom", Core.Slot.Bottom), ("full", Core.Slot.Full),
    ];

    /// The part of the screen, origin at the top left.
    public static (int X, int Y, int W, int H) Frame(Slot slot, int x, int y, int width, int height)
    {
        var right = slot is Core.Slot.Right or Core.Slot.TopRight or Core.Slot.BottomRight;
        var bottom = slot is Core.Slot.Bottom or Core.Slot.BottomLeft or Core.Slot.BottomRight;
        return (x + (right ? width / 2 : 0), y + (bottom ? height / 2 : 0),
                slot is Core.Slot.Full or Core.Slot.Top or Core.Slot.Bottom ? width : width / 2,
                slot is Core.Slot.Full or Core.Slot.Left or Core.Slot.Right ? height : height / 2);
    }

    public static List<WindowStep>? Parse(string raw)
    {
        var text = raw.ToLowerInvariant().Replace('-', ' ').Replace("upper ", "top ").Replace("lower ", "bottom ")
            .Replace("full screen", "full").Replace(" dot ", ".");
        text = new string(text.Select(c => char.IsLetterOrDigit(c) || c is '.' or ',' ? c : ' ').ToArray());
        var steps = new List<WindowStep>();
        foreach (var part in Regex.Split(text, " and then | then | and |, "))
        {
            var clause = string.Join(" ", part.Split(' ', StringSplitOptions.RemoveEmptyEntries)).Trim(' ', '.', ',');
            foreach (var filler in new[] { "hey click ", "okay ", "please ", "can you ", "could you " })
                if (clause.StartsWith(filler, StringComparison.Ordinal)) clause = clause[filler.Length..];
            if (clause.Length == 0) continue;
            if (Step(clause) is not { } step) return null;
            // "open this folder … and stack it on the right" moves what the part before opened.
            if (step.Kind == PlaceKind.Current && Regex.IsMatch(clause, @"\bit\b") && steps.Count > 0 && steps[^1].Slot == null)
                steps[^1] = steps[^1] with { Slot = step.Slot };
            else steps.Add(step);
        }
        return steps.Count is > 0 and <= 8 && steps.Any(s => s.Kind == PlaceKind.Folder || s.Slot != null) ? steps : null;
    }

    private static WindowStep? Step(string clause)
    {
        if (Regex.IsMatch(clause, "^maximi[sz]e( this window| the window| window)?$")) return new(PlaceKind.Current, "", Core.Slot.Full);
        Slot? slot = null;
        var names = string.Join("|", Slots.Select(s => s.Name));
        var position = Regex.Match(clause, $" (?:on|to|at|in)(?: the| my)? ({names})(?: hand| side| half| corner| screen| tab| window| of (?:the |my )?screen)*$");
        if (position.Success)
        {
            slot = Slots.First(s => s.Name == position.Groups[1].Value).Slot;
            clause = clause[..position.Index];
        }
        clause = Regex.Replace(clause, " (on|in) (a|another)( new)? (tab|window)$", "");
        var verb = Regex.Match(clause, "^(open|stack|snap|move|put|place|arrange|keep|show)( |$)");
        if (verb.Success) clause = clause[verb.Length..];
        bool Is(string pattern) => Regex.IsMatch(clause, "^(?:" + pattern + ")$");

        if (Is("(a |another |one more )?(new )?(tab|window)")) return new(PlaceKind.NewWindow, "", slot);
        if (Is("|it|this|this (window|tab|folder|one|app)|the (window|current window)"))
            return slot != null ? new(PlaceKind.Current, "", slot) : null;
        var folder = Folders.FirstOrDefault(f => Is($"(the |my )?{f}( folder)?"));
        if (folder != null && (verb.Success || slot != null)) return new(PlaceKind.Folder, folder, slot);
        if ((FastCommand.Url(clause) ?? (FastCommand.Sites.TryGetValue(clause, out var host) ? "https://" + host : clause == "google" ? "https://google.com" : null)) is { } url)
            return new(PlaceKind.Url, url, slot);
        // A plain app name, only when it is clearly being opened or placed.
        if (!verb.Success || slot == null || clause.Split(' ').Length > 3
            || Regex.IsMatch(clause, @"\b(file|folder|email|mail from|message|account|text|cursor|mouse|icon|button)\b")) return null;
        return new(PlaceKind.App, clause, slot);
    }
}

/// "Type …": everything after the word is typed as spoken into whatever has the focus.
public static class Dictation
{
    private const string LeadIn = @"(?:(?:i (?:asked|told|want|need) you to|i said|can you|could you|would you|will you|please|now|and|so|just|also|ok(?:ay)?)\b[\s,]*)";
    /// These need more than typing: going somewhere first, or a different job altogether.
    private const string Elsewhere = @"^\s*(?:(?:please|now|and|can you|could you)\s+)*(?:open|go to|launch|switch|search|remind|set|show me|teach me|how (?:do|to|can))\b";

    private static bool Starts(string raw, string rest) =>
        Regex.IsMatch(raw, @"^\s*" + LeadIn + @"*type\b" + rest, RegexOptions.IgnoreCase);

    /// "OK type …": everything after it is yours, whatever it sounds like.
    public static bool Begins(string raw) => Starts(raw, "");

    /// Only "OK type" or "type this" so far: the words are still to come.
    public static bool IsBare(string raw) => Starts(raw, @"(\s+(this|the following|a message|this message))?\W*$");

    /// "OK type this in my view was …" and "OK type yes, I typed it, …" are messages, not "type that".
    private static bool IsOwnWords(string raw, Match back)
    {
        var verb = Regex.Match(raw, @"^\s*" + LeadIn + @"*(?=type\b)", RegexOptions.IgnoreCase);
        return verb.Success && (back.Index > verb.Length || raw[(back.Index + back.Length)..].Split(' ', StringSplitOptions.RemoveEmptyEntries).Length > 10);
    }

    /// What to type for a sentence with "type" in it; previous is what was said just before.
    public static string? Text(string raw, string? previous = null)
    {
        static Match Find(string pattern, string text) => Regex.Match(text, pattern, RegexOptions.IgnoreCase);
        static string? Tidy(string text) => text.Trim() is { Length: > 0 } clean ? clean : null;
        if (!Find(@"\btype[ds]?\b", raw).Success || Find(Elsewhere, raw).Success) return null;
        // "What type of car is this?" asks something; "what type of car is this, type that" still types.
        if (Find(@"^\s*(?:hey click[\s,]+)?(?:what|which|who|how|why|is|are|do|does|tell me)\b", raw).Success
            && !Find(@"\btype[ds]?\b", Regex.Replace(raw, @"\b(?:(?:what|which|blood)\s+types?|types?\s+of)\b", " ", RegexOptions.IgnoreCase)).Success) return null;
        // "type that": the words are the ones before it, or the ones you said a moment ago.
        var back = Find(@"\btyped?\s+(?:that|this|it|the same|what i (?:just )?(?:said|dictated))(?:\s+(?:message|sentence|question|text))?(?=\s*$|\s*[.,?!]|\s+(?:here|there|in|into|inside|on|which|please|now|for me)\b)", raw);
        if (back.Success && !IsOwnWords(raw, back)) return Tidy(Regex.Replace(raw[..back.Index], @"\b" + LeadIn + "+$", "", RegexOptions.IgnoreCase)) ?? previous;
        // "type …": what follows, without the "in this text box" that says where.
        var start = Find(@"^\s*" + LeadIn + @"*type\b[\s,:.]*", raw);
        if (start.Success)
            return Tidy(Regex.Replace(raw[start.Length..], @"\s+(?:in|into|inside|on)\s+(?:this|the|that)\s+(?:[\w']+\s+){0,3}?(?:box|field|textbox|input)(?:\s+(?:button|box|field|area))?(?:\s+(?:on|of|in)\s+\w+)?[.!]?\s*$", "", RegexOptions.IgnoreCase));
        // "type" anywhere else: the whole sentence.
        return Tidy(raw);
    }
}

/// "No, I meant Priya": fixes the last thing you asked instead of starting over.
public static class Correction
{
    public static string? Task(string text, string? previous)
    {
        if (previous == null) return null;
        var lead = Regex.Match(text, @"^\s*(?:(?:no|sorry|oh)\b[\s,.]*)*(?:i mean(?:t)?|no,? i said)\b[\s,:]*", RegexOptions.IgnoreCase);
        var fix = lead.Success ? text[lead.Length..].Trim() : "";
        return fix.Length == 0 ? null : $"{previous}\nCorrection, I meant: {fix}";
    }
}

public enum ClockAsk { Time, Date, Both }

/// "What's the time", "what day is it now": answered by the PC's own clock. Another place's time is not.
public static class ClockQuestion
{
    public static ClockAsk? Parse(string raw)
    {
        var text = string.Join(' ', new string(raw.ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) ? c : ' ').ToArray())
            .Split(' ', StringSplitOptions.RemoveEmptyEntries));
        // "What's" lost its apostrophe above: put the word back together.
        text = text.Replace("what s ", "whats ").Replace("today s ", "todays ");
        foreach (var filler in new[] { "hey click ", "click ", "and ", "okay ", "please ", "can you ", "could you " })
            if (text.StartsWith(filler, StringComparison.Ordinal)) text = text[filler.Length..];
        if (text.EndsWith(" please", StringComparison.Ordinal)) text = text[..^7];
        bool Is(string pattern) => Regex.IsMatch(text, "^(?:" + pattern + ")$");

        const string asks = "((what( is|s)?|tell me|do you know)( the)?( current| todays)? |the )", tail = "( is it)?( (right )?now| today)?";
        if (Is(asks + "(day|date) (and|or) (the )?time" + tail + "|" + asks + "time (and|or) (the )?(day|date)" + tail
            + "|what (day|date) (and|or) time is it( (right )?now)?")) return ClockAsk.Both;
        if (Is(asks + "time" + tail + "|what time is it( (right )?now)?|tell me what time it is")) return ClockAsk.Time;
        if (Is(asks + "(date|day)" + tail + "|what (day|date) is (it|today)( today| now)?|what day of the week is it")) return ClockAsk.Date;
        return null;
    }

    public static string Answer(ClockAsk asked, DateTime now) => asked == ClockAsk.Time ? $"It's {now:t}."
        : asked == ClockAsk.Date ? $"It's {now:dddd, d MMMM yyyy}." : $"It's {now:t} on {now:dddd, d MMMM yyyy}.";
}

/// "Quit yourself", "close Open Click app": OpenClick itself, not another app.
public static class SelfQuit
{
    public static bool Matches(string raw)
    {
        var text = string.Join(" ", new string(raw.ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) ? c : ' ').ToArray())
            .Split(' ', StringSplitOptions.RemoveEmptyEntries));
        return Regex.IsMatch(text, "^((hey click|ok|okay|please|can you|could you|would you) )*(quit|close|exit) " +
            "(yourself|(the )?(open ?click|clicky)( app| application)?)( please| now)?$");
    }
}

/// The one-line top bar: a long message waits a moment, then scrolls sideways once.
/// The floating bar at the top: always there, only while busy, or never.
public enum BarMode { Always, Auto, Hidden }

public static class BarModes
{
    public static string Title(this BarMode mode) => mode == BarMode.Always ? "Always show" : mode == BarMode.Auto ? "Auto-hide" : "Hide";

    public static string Reply(this BarMode mode) => mode == BarMode.Always ? "Here's the bar."
        : mode == BarMode.Auto ? "The bar will only show while I'm busy." : "Bar hidden. Say show the bar to bring it back.";

    /// "Hide the bar", "auto hide the bar", "show the bar".
    public static BarMode? Parse(string said)
    {
        var text = said.ToLowerInvariant().Trim(' ', '.', '!', '?', ',', '\n');
        if (!System.Text.RegularExpressions.Regex.IsMatch(text,
                @"^(please )?(auto[ -]?hide|hide|remove|show|bring back) (the |your )?(floating |status )?(bar|hud)( please)?$")) return null;
        if (text.Contains("auto")) return BarMode.Auto;
        return text.Contains("hide ") || text.Contains("remove ") ? BarMode.Hidden : BarMode.Always;
    }
}

public enum OwnWindow { Tuck, Show }

/// "Minimize yourself": OpenClick's own window. Never for the AI, which can't see that window and would minimise yours.
public static class OwnWindowOrder
{
    public static OwnWindow? Parse(string raw)
    {
        var text = string.Join(' ', new string(raw.ToLowerInvariant().Where(c => char.IsLetter(c) || c == ' ').ToArray()).Split(' ', StringSplitOptions.RemoveEmptyEntries));
        const string me = "(yourself|your self|your (own )?window|(the )?(openclick|open click|clicky)s?( s)?( app| window)?)";
        bool Says(string verbs) => System.Text.RegularExpressions.Regex.IsMatch(text,
            $"^((hey|ok|okay|click|please|now|and|can you|could you|would you|will you|just) )*({verbs}) {me}( away| down| back| up)?( (to|into|in) (the |your )?(bar|menu bar|hud|corner))?( (please|now|for me))*$");
        if (Says("minimi[sz]e|hide|tuck|shrink")) return OwnWindow.Tuck;
        return Says("show|show me|bring back|bring up|restore|unminimi[sz]e|un minimi[sz]e") ? OwnWindow.Show : null;
    }
}

public static class Ticker
{
    /// A reply as words to read: no markdown marks, one line.
    public static string Plain(string text) =>
        string.Join(' ', new[] { "**", "__", "`", "#", "*" }.Aggregate(text, (t, mark) => t.Replace(mark, ""))
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));

    /// The words said by this point of the playback, never fewer than four.
    public static string SoFar(string line, double progress)
    {
        var words = Plain(line).Split(' ');
        return string.Join(' ', words.Take(Math.Max(4, (int)Math.Ceiling(words.Length * Math.Clamp(progress, 0, 1)))));
    }

    public const double Wait = 1.2, Speed = 60;
    public static double Offset(double seconds, double overflow) => Math.Clamp((seconds - Wait) * Speed, 0, Math.Max(0, overflow));
    public static double Duration(double overflow) => Wait + Math.Max(0, overflow) / Speed + 1;
}
