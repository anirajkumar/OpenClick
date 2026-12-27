// The recognizer sometimes keeps "Click" from "Hey Click" in front of what you said.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public static class WakeWord
{
    private static readonly string[] Phrases = ["hey click", "hey clicky", "hey clique", "hay click", "hi click", "hey openclick", "hey open click", "okay click", "ok click"];

    /// Where the last "Hey Click" is, in lower case words. Whole words only: "when they click" isn't calling anyone.
    public static (int Start, int End)? Last(string flat)
    {
        (int Start, int End)? best = null;
        foreach (var phrase in Phrases)
            for (var at = flat.LastIndexOf(phrase, StringComparison.Ordinal); at >= 0; at = at == 0 ? -1 : flat.LastIndexOf(phrase, at - 1, StringComparison.Ordinal))
                if (at == 0 || flat[at - 1] == ' ')
                {
                    if (best is not { } b || at > b.Start) best = (at, at + phrase.Length);
                    break;
                }
        return best;
    }

    // Before these it can't mean "click that button".
    public static string Strip(string said) => Regex.Replace(said,
        @"^\s*(hey[ ,]+click\b[ ,.!]*|click[ ,.!]+(?=(can you|could you|would you|how|what|why|where|who|when|guide me|show me|tell me|resume|mark and|explain|remind me|hello|please|if i|i want|i will|do you|are you|is there)\b))",
        "", RegexOptions.IgnoreCase);
}
