// Ported from the Mac app: "message Priya on WhatsApp" with nothing to say yet asks for the words.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public record MessageRequest(string To, string? App)
{
    private const string Lead = @"^(hey click[, ]+)?(please |can you |could you |i want (you )?to )?";
    private static readonly string[] Apps = ["whatsapp", "slack", "messages", "telegram", "discord", "signal", "teams"];

    /// Any request to message someone, with or without the words.
    public static bool IsMessaging(string raw) =>
        Regex.IsMatch(raw, Lead + @"(send\b.*\b(message|text|whatsapp)\b|message |text |whatsapp |reply to )", RegexOptions.IgnoreCase);

    /// Only when the words to send are missing.
    public static MessageRequest? Parse(string raw)
    {
        var text = DirectMessage.Heard(raw).TrimEnd('.', '!', '?', ' ');
        const string stop = @"(?!(?:saying|that|how|what|why|when|where|i|is|are|a|an|to|on|hi|hello|hey)\b)";
        const string name = @"(him|her|them|(?:this|that|the) (?:person|contact|chat)(?: on (?:the |my )?screen)?|" + stop + @"[\p{L}\d'.]+(?: " + stop + @"[\p{L}\d'.]+){0,2})";
        const string app = @"(?: on (whatsapp|slack|messages|telegram|discord|signal|teams))?";
        const string noun = @"(?:(?:a )?(?:new )?(?:whatsapp )?(?:message|text))";
        foreach (var form in new[] { "send " + noun + app + " to " + name + app, "send " + name + " " + noun + app,
                                     "(?:message|text|whatsapp|reply to) " + name + app })
        {
            var match = Regex.Match(text, Lead + form + "(?: please)?$", RegexOptions.IgnoreCase);
            if (!match.Success) continue;
            // The first two groups belong to the opening words.
            var found = match.Groups.Cast<Group>().Skip(3).Where(g => g.Success).Select(g => g.Value).ToList();
            var to = found.FirstOrDefault(f => !Apps.Contains(f.ToLowerInvariant()));
            if (to == null) continue;
            var used = found.FirstOrDefault(f => Apps.Contains(f.ToLowerInvariant()))
                ?? (text.Contains("whatsapp", StringComparison.OrdinalIgnoreCase) ? "WhatsApp" : null);
            return new(to, used);
        }
        return null;
    }

    /// Drafted straight from the contacts on this PC, without the AI.
    public bool IsDirect => string.Equals(App, "whatsapp", StringComparison.OrdinalIgnoreCase) && ContactChoice.IsName(To);

    private bool Pronoun => To.ToLowerInvariant() is "him" or "her" or "them";

    public string Question => $"What should I say to {(Pronoun || To.Contains(' ') ? "them" : To)}?";

    public static bool IsCancel(string answer) =>
        answer.Trim().Trim('.', '!', '?').ToLowerInvariant() is "cancel" or "never mind" or "nevermind" or "stop" or "no" or "forget it";

    public string Task(string words)
    {
        var low = To.ToLowerInvariant();
        var chat = Pronoun || low.Contains(" person") || low.Contains(" chat") ? "the person whose chat is on the screen" : To;
        return $"Send a message{(App == null ? "" : " on " + App)} to {chat}. The message is exactly: {words}";
    }
}
