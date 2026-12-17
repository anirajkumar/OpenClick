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
    public string FindChatTask(string? known, string? file = null) =>
        $"Find a chat in WhatsApp. WhatsApp is open: click its search field, type {known ?? To}, and click the matching chat " +
        "with the most recent message, then click its message box. Do not type the message and never press Return. " +
        "Reply exactly: I've opened FULL NAME. Is this the right one?" + (file == null ? "" : $" I'll send {FileSend.Plain(file)}.");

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

/// "Send the invoice PDF to Murali on WhatsApp": which file, and who to.
public record FileSend(IReadOnlyList<string> Words, string Kind, string To)
{
    private static readonly string[] Pictures = [".jpg", ".jpeg", ".png", ".heic"];
    private static readonly Dictionary<string, string[]> Kinds = new()
    {
        ["file"] = [], ["pdf"] = [".pdf"], ["photo"] = Pictures, ["picture"] = Pictures,
        ["image"] = [.. Pictures, ".gif", ".webp"], ["screenshot"] = [".png", ".jpg"], ["video"] = [".mp4", ".mov", ".m4v"],
        ["document"] = [".pdf", ".doc", ".docx", ".txt", ".rtf", ".xls", ".xlsx", ".ppt", ".pptx", ".csv"],
    };

    public static FileSend? Parse(string raw)
    {
        var text = DirectMessage.Heard(raw).Trim('.', '!', '?', ' ');
        var m = Regex.Match(text, @"^(?:hey click[, ]+)?(?:please |can you |could you )?(?:send|share) (.*?)\b(file|pdf|photo|picture|image|screenshot|video|document)\b(.*?) to (.+?) (?:on|in|via|through) whatsapp$",
            RegexOptions.IgnoreCase);
        if (!m.Success) return null;
        string[] skip = ["the", "my", "a", "an", "latest", "last", "recent", "that", "this", "file", "called", "named", "of", "new", "newest"];
        var words = Regex.Split((m.Groups[1].Value + " " + m.Groups[3].Value).ToLowerInvariant(), @"[^\p{L}\p{N}]+")
            .Where(w => w.Length > 0 && !skip.Contains(w)).ToList();
        return new(words, m.Groups[2].Value.ToLowerInvariant(), m.Groups[4].Value);
    }

    /// Whether a file answers the request, by its name.
    public bool Fits(string name)
    {
        var lower = name.ToLowerInvariant();
        if (Kind == "screenshot" && !(lower.StartsWith("screenshot") || lower.StartsWith("screen shot"))) return false;
        if (Kinds[Kind] is { Length: > 0 } allowed && !allowed.Contains(Path.GetExtension(lower))) return false;
        return Words.All(lower.Contains);
    }

    /// A file name is data: keep it from reading as an instruction.
    public static string Plain(string name) =>
        new([.. name.Where(c => char.IsLetterOrDigit(c) || " ._-".Contains(c)).Take(60)]);
}

/// Anything else to do inside WhatsApp: read, search, reply, call.
public static class WhatsAppRequest
{
    public static bool Matches(string raw)
    {
        var t = DirectMessage.Heard(raw).ToLowerInvariant();
        return t.Contains("whatsapp")
            && !Regex.IsMatch(t, @"^(hey click[, ]+)?(what is|what's|how|why|who (made|owns))\b")
            && Regex.IsMatch(t, @"\b(read|check|show|search|find|call|reply|forward|send|share|unread|did .+ (say|send)|messaged|voice note|mute|archive)\b");
    }

    public const string Rules = "This is in WhatsApp, which is open. Never send, delete, forward or call unless the user asked for exactly that.";
}
