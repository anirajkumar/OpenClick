// Ported from the Mac app: a WhatsApp message said in one breath, and choosing between contacts with the same name.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

/// "Send Murali on WhatsApp a message saying I'm late". Windows has no iMessage, so only WhatsApp is direct.
public record DirectMessage(string To, string Words)
{
    public static DirectMessage? Parse(string raw)
    {
        var text = Heard(raw);
        const string app = @"(?: (?:on|in|via|through) (?:whatsapp))";
        const string noun = @"(?:an? )?(?:new )?(?:(?:whatsapp )?(?:text )?message|text|whatsapp(?: message)?)";
        const string said = @"(?:(?: saying| that says|:|,? and (?:say|tell (?:him|her|them))(?: that)?|,? and the message(?: is)?|,? with the message)[,:.]*) (?<words>.+)$";
        const string lead = @"^(?:hey click[, ]+)?(?:please |can you |could you |i want (?:you )?to )?";
        const string follow = @"[,.:!?…]* (?!please$)(?<words>.+)$";
        string[] forms = [lead + "(?:send " + noun + " to|text|whatsapp|message) (?<to>.+?)" + app + "?" + said,
                          lead + "send (?<to>.+?)" + app + "? " + noun + said,
                          lead + "send " + noun + app + " to (?<to>.+?)" + said,
                          lead + "send (?<to>.+?) " + noun + app + said,
                          // With the app named, the words can simply follow: "message Sam on WhatsApp, I'm late".
                          lead + "(?:send " + noun + " to|message|whatsapp|text) (?<to>.+?)" + app + follow,
                          lead + "send (?<to>.+?)" + app + " " + noun + follow,
                          lead + "send (?<to>.+?) " + noun + app + follow];
        foreach (var form in forms)
        {
            var m = Regex.Match(text, form, RegexOptions.IgnoreCase);
            if (!m.Success) continue;
            var (to, words) = (m.Groups["to"].Value, m.Groups["words"]);
            // Without WhatsApp named before the words, it could mean Slack or a chat on screen.
            if (!ContactChoice.IsName(to) || !text[..words.Index].Contains("whatsapp", StringComparison.OrdinalIgnoreCase)) continue;
            return new(to, words.Value);
        }
        return null;
    }

    /// Speech recognition hears "WhatsApp" in several ways.
    public static string Heard(string raw) =>
        Regex.Replace(raw.Trim(), @"\bwhat'?s ?app\b|\b(on|in|via) what'?s ?up\b", "$1 WhatsApp", RegexOptions.IgnoreCase)
            .Replace("  ", " ").Trim();

    public static bool IsYes(string answer) =>
        new string(answer.ToLowerInvariant().Where(c => char.IsLetter(c) || c == ' ').ToArray()).Trim() is
            "yes" or "yeah" or "yep" or "yes send it" or "yes thats him" or "yes thats the one" or "yes thats right" or "thats him" or "thats right"
            or "correct" or "confirm" or "send" or "send it" or "send the message" or "yes go ahead" or "go ahead";

    /// Opens the chat and stops there: you say whether it's the right person before anything is typed.
    public string FindChatTask(string? known) =>
        $"Find a chat in WhatsApp. WhatsApp is open: click its search field, type {known ?? To}, and click the matching chat " +
        "with the most recent message, then click its message box. Do not type the message and never press Return. " +
        "Reply exactly: I've opened FULL NAME. Is this the right one?";

    /// The chat name in that reply.
    public static string? OpenedChat(string reply)
    {
        var m = Regex.Match(reply, @"opened (.+)\. Is this the right one");
        return m.Success ? m.Groups[1].Value : null;
    }
}

public static class ContactChoice
{
    public static bool IsName(string to) => !Regex.IsMatch(to,
        @"^(him|her|them)$|\b(person|contact|chat|screen|on|message|whatsapp|slack|telegram|discord|signal|teams)\b", RegexOptions.IgnoreCase);
}
