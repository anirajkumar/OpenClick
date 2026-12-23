// Ported from the Mac's SpeechPause, and how to tell an app's window has arrived.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

/// How long a silence means "I've finished" in hands-free. Cloud transcription only gives the audio
/// level, so the recorder keeps its one value.
public static class SpeechPause
{
    private static readonly HashSet<string> Unfinished = ["and", "then", "plus", "minus", "times", "by", "into", "divided", "multiplied", "of", "to",
        "the", "a", "with", "add", "subtract", "equals", "also", "comma", "+", "-", "×", "÷", "*", "/", "x", "open", "type"];

    public static double BeforeSending(string said)
    {
        var command = Conversation.Command(said).Trim().TrimEnd('.', '!', '?');
        var last = command.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "";
        if (Unfinished.Contains(last)) return 4.5;           // clearly mid-sentence
        if (GazePhrase.Parse(command) != null) return 0.6;
        if (Steering.Parse(command) != null) return 0.5;     // "stop", "wait", "continue"
        // A plain search is held a little longer: the words after "search for" often come late.
        if (Regex.IsMatch(command, @"^(hey click[, ]+)?(search|google)\b", RegexOptions.IgnoreCase) && FastCommand.Sequence(command) != null) return 1.3;
        if (FastCommand.Sequence(command) != null || WindowStep.Parse(command) != null || InstantPlan.ClickTarget(command) != null) return 0.6;
        if (Dictation.Text(command) is { } words && words.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length <= 2) return 0.8;
        return 1.8;   // shorter cut sentences in two at a breath
    }
}

public static class SpokenReply
{
    /// The model sometimes thinks aloud about "the user" before it answers. Those paragraphs are notes to
    /// itself, so they are neither shown nor read out; if that is all there is, the last one stays.
    public static string ForUser(string text)
    {
        var parts = Regex.Split(text, @"\r?\n[ \t]*\r?\n").Select(p => p.Trim()).Where(p => p.Length > 0).ToList();
        var kept = parts.Where(p => !Regex.IsMatch(p, @"\bthe user(['’]s)?\b", RegexOptions.IgnoreCase)).ToList();
        return string.Join("\n\n", kept.Count > 0 ? kept : parts.TakeLast(1));
    }
}

public static class AppMatch
{
    /// Is this window the named app's? Edge puts an invisible character inside its own name, so only letters and digits count.
    public static bool IsWindowOf(string app, string process, string title)
    {
        static string Plain(string s) => Regex.Replace(s.ToLowerInvariant(), @"[^\p{L}\p{N}]", "");
        var name = Plain(app);
        return name.Length > 0 && (Plain(process) == name || Plain(title).EndsWith(name));
    }
}
