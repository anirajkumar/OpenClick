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
        if (Steering.Parse(command) != null) return 0.5;     // "stop", "wait", "continue"
        if (FastCommand.Sequence(command) != null || WindowStep.Parse(command) != null || InstantPlan.ClickTarget(command) != null) return 0.6;
        if (Dictation.Text(command) is { } words && words.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length <= 2) return 0.8;
        return 1.4;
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
