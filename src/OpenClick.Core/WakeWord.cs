// The recognizer sometimes keeps "Click" from "Hey Click" in front of what you said.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public static class WakeWord
{
    // Before these it can't mean "click that button".
    public static string Strip(string said) => Regex.Replace(said,
        @"^\s*(hey[ ,]+click\b[ ,.!]*|click[ ,.!]+(?=(can you|could you|would you|how|what|why|where|who|when|guide me|show me|tell me|resume|mark and|explain|remind me|hello|please|if i|i want|i will|do you|are you|is there)\b))",
        "", RegexOptions.IgnoreCase);
}
