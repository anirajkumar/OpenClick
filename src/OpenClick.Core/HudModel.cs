// The floating HUD's rules: four looks, when it folds, what can be hidden, what it says, and when it steps aside. Ported from the Mac's HUDModel.swift. Pure.
namespace OpenClick.Core;

public record HudRect(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
}

public enum HudStyle { Island, Orbit, Aura, Buddy }

public static class HudStyles
{
    public static HudStyle From(string? stored) => Enum.TryParse<HudStyle>(stored, true, out var s) && Enum.IsDefined(s) ? s : HudStyle.Aura;
    public static string Title(this HudStyle s) => s.ToString();
    public static string About(this HudStyle s) => s switch
    {
        HudStyle.Island => "A pill at the top of the screen",
        HudStyle.Orbit => "A ring round the mascot",
        HudStyle.Aura => "A glow along the top edge",
        _ => "The mascot with cards",
    };
    /// These two float freely, so you can put them where you like.
    public static bool Movable(this HudStyle s) => s is HudStyle.Orbit or HudStyle.Buddy;
    public static bool Folds(this HudStyle s) => !s.Movable();

    /// Hanging from the top, inside the screen: the area the windows can use ('room') already leaves out the taskbar.
    public static HudRect Frame(double width, double height, double topX, double topY, HudRect room) =>
        new(Math.Min(Math.Max(topX - width / 2, room.X), Math.Max(room.X, room.Right - width)), Math.Max(Math.Min(topY, room.Bottom) - height, room.Y), width, height);
}

/// Aura and Island fold up to a thin line while they only wait, so what is under them can be used.
public static class HudFold
{
    /// 'on' and 'off': how long the pointer has been on it, or away from it. 'shown': since the HUD came up.
    public static bool Next(bool folded, bool waiting, double? on, double? off, double shown)
    {
        if (!waiting) return false;
        if (folded) return (on ?? 0) < 0.25;            // passing over it on the way elsewhere doesn't open it
        return (off ?? 0) > 0.8 && shown > 4;           // long enough to read "Say Hey Click"
    }
}

/// What you can hide from the big HUD, by right-clicking it.
public enum HudPart { Said, Progress, Next, Care, Suggestions, Hint }

public static class HudParts
{
    public static string Title(this HudPart p) => p switch
    {
        HudPart.Said => "What you said", HudPart.Progress => "Progress", HudPart.Next => "Next event",
        HudPart.Care => "Timer and nudges", HudPart.Suggestions => "Suggestions", _ => "Esc key notice",
    };
    private static string Key(HudPart p) => p.ToString().ToLowerInvariant();
    /// Kept in settings as "hint,next".
    public static HashSet<HudPart> Hidden(string stored) =>
        [.. stored.Split(',').Select(s => Enum.GetValues<HudPart>().Cast<HudPart?>().FirstOrDefault(p => Key(p!.Value) == s.Trim())).OfType<HudPart>()];
    public static string Toggled(HudPart part, string stored)
    {
        var set = Hidden(stored);
        if (!set.Remove(part)) set.Add(part);
        return string.Join(",", set.Select(Key).Order(StringComparer.Ordinal));
    }
}

/// What the HUD says and offers right now.
public class HudContent
{
    public enum State { Idle, Off, Listening, Working, Paused, Speaking, Done, Stopped, Failed }
    public enum Action { Talk, MyDay, Cancel, Type, Pause, CarryOn, Stop, Hush, Again, Window, Start, Dismiss }
    public record Button(string Title, Action Action);

    public record Input
    {
        public bool Running, Paused, CanPause, MicOpen, HandsFree, Awake, Speaking;
        public int Step;
        public string Heard = "", Notice = "", Activity = "", Ask = "", Reply = "", Spoken = "";
        /// "done", or "stopped:why" / "failed:why"; null while there is no result.
        public string? Result;
    }

    public State Now { get; }
    public string Title { get; } = "";
    public string Detail { get; } = "";
    /// Your words: live while listening, then what it is working on.
    public string Said { get; } = "";
    /// 0 heard, 1 thinking, 2 doing, 3 done; null when there is nothing under way.
    public int? Stage { get; }
    public List<Button> Buttons { get; } = [];
    public static readonly string[] Stages = ["Heard", "Thinking", "Doing", "Done"];

    public HudContent(Input now)
    {
        var window = new Button("Open window", Action.Window);
        if (now.Running)
        {
            Now = now.Paused ? State.Paused : State.Working;
            Title = now.Activity;
            Detail = now.Step > 0 ? $"Step {now.Step}" : "";
            Said = now.Ask;
            Stage = now.Step > 0 ? 2 : 1;
            var stop = new Button("Stop", Action.Stop);
            var other = now.Paused ? new Button("Continue", Action.CarryOn) : new Button("Pause", Action.Pause);
            Buttons = now.CanPause ? [stop, other] : [stop, window];
        }
        else if (now.Speaking)
        {
            Now = State.Speaking; Title = "Speaking";
            Detail = now.Spoken.Length == 0 ? now.Reply : now.Spoken;
            Said = now.Ask;
            Buttons = [new("Stop talking", Action.Hush), window];
        }
        else if (now.Awake)
        {
            Now = State.Listening;
            Title = now.Heard.Length == 0 && now.Notice.Length > 0 ? now.Notice : "Listening…";
            Said = now.Heard; Stage = 0;
            Buttons = [new("Cancel", Action.Cancel), new("Type instead", Action.Type)];
        }
        else if (now.Result is { } result)
        {
            if (result == "done") { (Now, Title, Detail, Stage) = (State.Done, "Done", now.Reply, 3); Buttons = [new("Say it again", Action.Again), window]; }
            else if (result.StartsWith("stopped:")) (Now, Title, Detail) = (State.Stopped, "Stopped", result[8..]);
            else (Now, Title, Detail) = (State.Failed, "That didn't work", result.StartsWith("failed:") ? result[7..] : result);
            Said = now.Ask;
            if (Buttons.Count == 0) Buttons = [window, new("Close", Action.Dismiss)];
        }
        else if (!now.MicOpen)
        {
            Now = State.Off; Title = now.HandsFree ? "Paused" : "Microphone off"; Detail = "I'm not listening.";
            Buttons = [new("Start listening", Action.Start), window];
        }
        else
        {
            Now = State.Idle; Title = "Say “Hey Click”";
            Buttons = [new("Talk", Action.Talk), new("My day", Action.MyDay)];
        }
    }

    /// The one line of the small HUD: your own words as they are heard, or what is going on.
    public string Line => Now switch
    {
        State.Listening => Said.Length == 0 ? Title : $"“{Said}”",
        State.Speaking or State.Done or State.Stopped or State.Failed => Detail.Length == 0 ? Title : Detail,
        _ => Title,
    };

    /// Its newest words matter most, so the start gives way.
    public bool ShowsEnd => Now is State.Listening or State.Speaking;
}

/// Which way a click on the tray icon goes.
public static class IconClick
{
    public enum Move { Show, Tuck }
    /// On another desktop counts as not showing: you clicked to see it.
    public static Move Decide(bool visible, bool here, bool shrinking) => visible && here && !shrinking ? Move.Tuck : Move.Show;
}

/// Is a film, a presentation or any other app filling the whole screen?
public static class FullScreen
{
    /// 'Shell' windows (the taskbar, the desktop, our own) never count.
    public record Window(HudRect Rect, bool Shell);

    public static bool Fills(HudRect screen, IEnumerable<Window> windows) =>
        windows.Any(w => !w.Shell && w.Rect.X <= screen.X && w.Rect.Right >= screen.Right && w.Rect.Y <= screen.Y && w.Rect.Bottom >= screen.Bottom);
}
