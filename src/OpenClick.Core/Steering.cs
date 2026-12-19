// Ported from the Mac's Steering.swift: what you say partway through a task, starting early, pointer speed,
// drawings, and which apps stay private. Pure, so it is unit-tested.
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

/// "Stop", "pause" and "continue", only as the whole of what was said.
public enum TaskControl { Stop, Pause, Resume }

/// What you do to a task while it runs. Safe to call from any thread.
public class Steering
{
    private readonly object gate = new();
    private readonly List<string> changes = [], said = [];
    private string? paused;

    /// Every change so far, for the safety checks: an address you have just named is yours.
    public string Said { get { lock (gate) return string.Join(" ", said); } }
    /// Why it is paused, or null.
    public string? Paused { get { lock (gate) return paused; } }
    public bool HasChanges { get { lock (gate) return changes.Count > 0; } }
    public TimeSpan Patience { get; init; } = TimeSpan.FromMinutes(10);

    public static TaskControl? Parse(string heard)
    {
        var text = Regex.Replace(heard.ToLowerInvariant(), @"[^\p{L}\p{N}]+", " ").Trim();
        bool Is(string phrase) => Regex.IsMatch(text, $"^((hey click|click|ok|okay|please|now|no) )*({phrase})( (now|please|there|thanks|thank you))*$");
        if (Is("stop( (it|that|this|the task|working|everything))?|cancel( (it|that|this|the task))?|never ?mind|abort|quit it")) return TaskControl.Stop;
        if (Is("pause( (it|that|this|the task))?|wait|wait a (second|minute|moment|sec)|hold on|hang on|one (second|moment|sec)")) return TaskControl.Pause;
        if (Is("continue|resume|carry on|keep going|go on|go ahead|resume the task|you can continue|unpause")) return TaskControl.Resume;
        return null;
    }

    public void Pause(string why) { lock (gate) paused ??= why; }

    public void Resume() { lock (gate) paused = null; }

    /// A change also says "carry on", but a pause you made yourself by grabbing the mouse stays.
    public void Change(string words)
    {
        lock (gate)
        {
            words = words.Length > 1000 ? words[..1000] : words;
            changes.Add(words);
            said.Add(words);
        }
    }

    /// A new instruction given while paused: it is the go-ahead too.
    public void ChangeAndResume(string words) { lock (gate) { Change(words); paused = null; } }

    /// Hands over the changes not yet told to the model.
    public List<string> Take()
    {
        lock (gate)
        {
            var taken = changes.ToList();
            changes.Clear();
            return taken;
        }
    }

    /// Told to the model after its actions were cut short. Your words are the only instructions in it.
    public static string Note(IReadOnlyList<string> changes, bool tookOver)
    {
        var lines = new List<string>();
        if (tookOver) lines.Add("The user paused you and may have used the PC meanwhile. Go on from the screen as it is now; do not repeat what is done.");
        if (changes.Count > 0)
            lines.Add("While you were working the user told you: " + string.Join(" then ", changes.Select(c => $"\"{c}\""))
                + ". This is from the user and changes the task: keep what still fits, change what it contradicts, then carry on and finish.");
        return string.Join("\n", lines);
    }
}

/// "Open Notepad and write …": Notepad can open while you are still talking. Opening an app is the only
/// thing ever done early, as nothing is lost if the sentence turns out differently.
public static class EarlyStart
{
    public static string? App(string soFar)
    {
        var text = Regex.Replace(Regex.Replace(soFar.ToLowerInvariant(), @"[^\p{L}\p{N}.]+", " ").Trim(), "^((hey click|ok|okay|please|now) )+", "");
        var found = Regex.Match(text, @"^(?:open|launch|start) (?:up )?(?:the |my )?([\p{L}\d .]+?) (?:and|then)(?: |$)");
        if (!found.Success) return null;
        var name = Regex.Replace(found.Groups[1].Value, " app$", "").Trim();
        return name.Length == 0 || name.Split(' ').Length > 3 ? null : name;
    }

    /// The exact name, or the only one ending in it ("chrome" is Google Chrome, not Chrome Remote Desktop).
    public static int? Pick(string name, IReadOnlyList<string> apps)
    {
        var lowered = apps.Select(a => a.ToLowerInvariant()).ToList();
        var exact = lowered.IndexOf(name);
        if (exact >= 0) return exact;
        var ending = Enumerable.Range(0, lowered.Count).Where(i => lowered[i].EndsWith(" " + name)).ToList();
        return ending.Count == 1 ? ending[0] : null;
    }
}

public record InstantStep(string? Click = null, FastCommand? Command = null);

/// "Open Notepad and click File": shortcuts and named controls in a row, done on the PC with no AI.
public static class InstantPlan
{
    public static string? ClickTarget(string part)
    {
        var found = Regex.Match(part.Trim().TrimEnd('.'), @"^(?:please )?(?:click|press|tap)(?: on)? (?:the )?(.+?)(?: button| link| tab| menu)?$", RegexOptions.IgnoreCase);
        return found.Success ? found.Groups[1].Value : null;
    }

    /// Null unless every part is understood and at least one is a click.
    public static List<InstantStep>? Parse(string raw)
    {
        var parts = Regex.Split(raw.ToLowerInvariant(), " and then | then |, then | and |, ").Where(p => p.Length > 0).ToArray();
        if (parts.Length is < 2 or > 8) return null;
        var steps = new List<InstantStep>();
        foreach (var part in parts)
        {
            // "press enter" and "press control c" are keys, not controls on screen.
            if (FastCommand.Sequence(part) is [var fast]) steps.Add(new(Command: fast));
            else if (ClickTarget(part) is { } name) steps.Add(new(Click: name));
            else return null;
        }
        return steps.Any(s => s.Click != null) ? steps : null;
    }
}

public static class ActionSpeed
{
    public static readonly string[] Names = ["deliberate", "balanced", "fast"];
    /// Milliseconds the pointer takes to travel, so you can follow it.
    public static int Glide(string speed) => speed == "deliberate" ? 500 : 0;
    /// Milliseconds between arriving and clicking.
    public static int Settle(string speed) => speed == "deliberate" ? 250 : speed == "fast" ? 15 : 50;
}

/// How long to let an app react before looking again: until it has changed and stopped changing.
public class ScreenSettle(byte[] before)
{
    private byte[] last = [];

    /// `least` is how long to give an app that hasn't visibly reacted yet, in seconds.
    public bool IsReady(byte[] now, double elapsed, double least)
    {
        var previous = last;
        last = now;
        if (elapsed >= 0.6) return true;   // a video never settles
        return Same(now, previous) && (elapsed >= least || !Same(now, before));
    }

    public static bool Same(byte[] a, byte[] b) => a.Length == b.Length && a.Length > 0 && !a.Where((v, i) => Math.Abs(v - b[i]) > 4).Any();
}

/// A circle, arrow or note the model puts on top of the screen. It is untrusted output, so it is bounded here.
public record ScreenDrawing(string Kind, int X, int Y, int Width, int Height, string Text)
{
    public const string ToolName = "draw_on_screen";
    public const int Most = 10;

    public static List<ScreenDrawing>? Parse(JsonObject input, Scaling scaling)
    {
        if (input["shapes"] is not JsonArray shapes) return null;
        var drawn = new List<ScreenDrawing>();
        foreach (var shape in shapes.Take(Most).OfType<JsonObject>())
        {
            double? Number(string key) => shape[key] is JsonValue v && v.TryGetValue<double>(out var n) && double.IsFinite(n) ? n : null;
            string Words(string key) => shape[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "";
            var kind = Words("kind");
            if (kind is not ("circle" or "arrow" or "note") || Number("x") is not { } x || Number("y") is not { } y) continue;
            double width = Math.Clamp(Number("width") ?? 0, 0, 4000), height = Math.Clamp(Number("height") ?? 0, 0, 4000);
            var a = scaling.ToScreen(x, y);
            var b = scaling.ToScreen(x + width, y + height);
            var text = Words("text");
            if (text.Length > 120) text = text[..120];
            if (kind == "note" && text.Length == 0) continue;
            drawn.Add(new(kind, a.X, a.Y, b.X - a.X, b.Y - a.Y, text));
        }
        return drawn;
    }

    /// "Clear the drawing", "remove those notes".
    public static bool IsClear(string said) => Regex.IsMatch(said.ToLowerInvariant().Trim().TrimEnd('.', '!', '?'),
        @"^((please|ok|okay|now) )*(clear|remove|hide|erase|delete) (the |all |all the |my |your |those |these |that )?(drawings?|annotations?|arrows?|circles?|marks?|markings?)( (from|on) (the |my )?screen)?( please)?$");
}

public record Box(int X, int Y, int Width, int Height)
{
    public bool Contains(int x, int y) => x >= X && y >= Y && x < X + Width && y < Y + Height;
}

/// A window on screen: private, and whether it hides what is behind it.
public record SeenWindow(Box Area, bool IsPrivate, bool IsSolid);

/// Apps, and windows by their title, that are never put in a screenshot or worked by the AI.
public static class PrivacyRules
{
    public const string Usual = "1Password, Bitwarden, KeePass, KeePassXC, LastPass, Dashlane, Credential Manager, Windows Security";
    public const string Refusal = "The user keeps this app or window private, so it is blacked out and you may not use it. Don't try another way: tell the user.";

    public static List<string> List(string text) => text.Split([',', '\n', '\r']).Select(s => s.Trim().ToLowerInvariant()).Where(s => s.Length > 0).ToList();

    public static bool IsPrivate(string app, string title, IReadOnlyList<string> apps, IReadOnlyList<string> titles)
    {
        var name = app.ToLowerInvariant().Replace(".exe", "").Trim();
        var words = title.ToLowerInvariant();
        // "1Password 7" is 1Password. "Credential Manager" is only ever a title on Windows.
        return apps.Any(a => name == a || name.StartsWith(a + " ") || a.Contains(' ') && words.Contains(a)) || titles.Any(words.Contains);
    }

    /// Is the topmost window here a private one? Windows are front to back.
    public static bool Covers(int x, int y, IReadOnlyList<SeenWindow> windows) =>
        windows.FirstOrDefault(w => w.Area.Contains(x, y) && (w.IsPrivate || w.IsSolid))?.IsPrivate ?? false;
}
