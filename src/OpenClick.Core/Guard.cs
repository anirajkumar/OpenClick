// The words and rules of Guard mode, after the Mac's. Pure, so it is tested without a camera.
using System;
using System.Linq;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public enum GuardAsk { Start, StartSilent, Stop }

public static class GuardCommand
{
    /// While guarding, anything that sounds like "I'm back" asks to unlock: speech often garbles the
    /// start, and the Windows sign-in check still decides.
    public static bool IsReturn(string raw)
    {
        if (Parse(raw) == GuardAsk.Stop) return true;
        var text = raw.ToLowerInvariant().Replace('’', '\'');
        var words = text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length;
        if (words <= 10 && Regex.IsMatch(text, @"\b(i'?m|i am|am) back\b")) return true;
        // "back" alone, but not somebody asking for a call back.
        return words <= 8 && Regex.IsMatch(text, @"\b(back|unlock)\b")
            && !Regex.IsMatch(text, @"\b(call|text|ring|give|get|pay|bring|come|be|write|phone)( \w+)? back\b");
    }

    public static GuardAsk? Parse(string raw)
    {
        var text = raw.ToLowerInvariant().Replace('’', '\'').Replace(",", "").Trim().Trim('.', ',', '!', '?', ' ');
        text = Regex.Replace(text, $@"^(({string.Join('|', Conversation.WakePhrases)}|ok|okay|now|please|can you|could you|click|so|and|just)\b[,. ]*)+", "");
        // "I'm stepping out for a while, just keep an eye on my laptop".
        text = Regex.Replace(text, @"^(i'?m|i am|i'?ll be|i will be|i have to|i need to|i'?ve got to)\b[a-z' ]*\b(away|out|off|break|leaving|lunch|moment|minute|while)\b.*?(?=\b((silently|quietly|secretly) )?(guard|protect|watch|keep (an |a )?eye)\b)", "");
        // Speech often writes "watch my laptop" as "what's my laptop"; only with a "while I'm away" after it.
        text = Regex.Replace(text, @"^what'?s (?=(my|the|this) (laptop|pc|mac|computer) (while|until|till) i)", "watch ");
        // "Guard my laptop" is often heard as "guide my laptop", which means nothing else.
        text = Regex.Replace(text, @"^(guide|god|card) (?=(my|the|this) (laptop|pc|mac|computer)\b)", "guard ");
        // "got" is a real word, so only as the whole request.
        text = Regex.Replace(text, @"^(got|gaurd|gard|cod|guards) (?=(my|the|this) (laptop|pc|mac|computer)$)", "guard ");
        bool Is(string pattern) => Regex.IsMatch(text, "^(" + pattern + ")$");
        const string mode = "(silent |spy )?(guard(ing)?( mode)?|spy mode)";
        if (Is($"(stop|end|exit|turn off|switch off|disable) (the )?({mode}|watching( my (laptop|pc|computer))?)")
            || Is("unlock( (the |my )?(laptop|pc|computer|guard))?|(i'?m|i am) back( (now|again|thanks|thank you|clicky?))*")
            || Is("i have returned|stand down|(stop|end) ((the |your )?(watchman( (role|mode|duty))?|watch( duty)?))")) return GuardAsk.Stop;
        const string thing = "(my |the |this )?(laptop|pc|computer|desk)";
        const string tail = "( (silently|quietly|secretly|please|for me|in silent mode|in spy mode|for (a )?(while|bit|moment|few minutes)|(while|until|till) i[' a-z]*))*";
        // However it is put, "watch my laptop" plus a word about leaving means guard, unless it is a question.
        bool Has(string pattern) => Regex.IsMatch(text, pattern);
        var leaving = Has($@"\b(guard|protect|watch( over)?|keep (an |a )?eye on) {thing}\b(?! (usage|use|screen|video|time))")
            && Has(@"\b(away|stepping|leaving|gone|lunch|break|out|back)\b")
            && !Has(@"^(how|why|what|when|did|do|does|were|are|is|was|don'?t|stop)\b");
        if (!leaving && !Is($@"((silently|quietly|secretly) )?(guard|protect|watch( over)?|keep (an |a )?eye on) {thing}{tail}")
            && !Is($@"((start|turn on|switch on|enable|activate) )?(the )?((silent |spy )guard( mode)?|guard mode|spy mode){tail}")) return null;
        return Regex.IsMatch(text, @"\b(silent|silently|quietly|secretly|spy)\b") ? GuardAsk.StartSilent : GuardAsk.Start;
    }
}

/// Turns a stream of "is there a face?" looks into arrivals.
public class Presence
{
    private int seen;
    private DateTime lastSeen;
    private bool here;

    /// True once per visitor: two looks in a row, after nobody for half a minute.
    public bool Look(bool face, DateTime now)
    {
        if (here && (now - lastSeen).TotalSeconds > 30) (here, seen) = (false, 0);
        if (!face) { seen = 0; return false; }
        if (++seen < 2) return false;
        lastSeen = now;
        var arrived = !here;
        here = true;
        return arrived;
    }
}

public static class GuardText
{
    /// Said in one breath after "Hey Click": Windows' wake listener only hears phrases it is given.
    public static readonly string[] Returns = ["hey click i'm back", "hey click i am back", "hey click i'm back now", "hey click i have returned",
        "hey click stand down", "hey click stop guarding", "hey click stop the watchman", "hey click unlock"];

    /// The first word of a full name that isn't just an initial: "A. Niraj Kumar" is Niraj.
    public static string FirstName(string full) =>
        full.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(w => w.Trim('.', ',', '\'', '"', '(', ')')).FirstOrDefault(w => w.Length > 1) ?? "";

    public static string Greeting(string owner) => $"Excuse me, what's up? I'm on watch for {(owner.Length == 0 ? "the owner" : owner)}, so do you have a message?";

    /// One email address and nothing else: Outlook would read a list of names as several people.
    public static string? Address(string raw) =>
        raw.Trim() is var text && Regex.IsMatch(text, @"^[^\s@""<>;,]+@[^\s@""<>;,]+\.[A-Za-z]{2,}$") ? text : null;

    /// Only says the owner is being sent the photo when there is somewhere to send it.
    public static string Warning(bool alerting) =>
        $"Whoa, hands off! Say cheese, {(alerting ? "your photo is going to the owner" : "I've taken your photo")}.";

    public static string Summary(int visitors, int touches, int messages, int sent = 0, int failed = 0)
    {
        if (visitors == 0 && touches == 0 && messages == 0) return "Welcome back. Nobody came by.";
        var text = $"Welcome back. {visitors} visitor{(visitors == 1 ? "" : "s")}";
        if (touches > 0) text += ", someone touched the laptop";
        if (messages > 0) text += $", {messages} message{(messages == 1 ? "" : "s")}";
        // Said second, so it is heard even when replies are kept short.
        var alerts = failed > 0 ? $" {failed} alert{(failed == 1 ? "" : "s")} could not be sent."
            : sent > 0 ? $" I sent {sent} alert{(sent == 1 ? "" : "s")} by email." : "";
        return text + "." + alerts;
    }

    /// Whether a visitor's answer is worth keeping.
    public static bool IsMessage(string said) =>
        said.ToLowerInvariant().Trim().Trim('.', ',', '!', '?') is not ("" or "no" or "no thanks" or "no thank you" or "nope" or "nothing" or "stop" or "cancel");
}
