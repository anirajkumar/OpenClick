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
        const string said = @"(?:(?: saying| that says|:|,? and (?:say|tell (?:him|her|them))(?: that)?|,? and the message(?: is)?|,? with the message)[,:.]?) (?<words>.+)$";
        const string lead = @"^(?:hey click[, ]+)?(?:please |can you |could you |i want (?:you )?to )?";
        const string follow = @"[,.:]? (?!please$)(?<words>.+)$";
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

    /// For the agent, when the contacts on this PC can't settle who it is.
    public string Task =>
        $"Open WhatsApp, search for {To} and open the most recent matching chat. If more than one person matches, ask which. Send this message exactly: {Words}";
}

public record ContactChoice(string Name, string Nickname, string Address)
{
    /// What a remembered choice points at.
    public string Id => Name + "|" + new string(Address.Where(char.IsLetterOrDigit).ToArray());

    public static bool IsName(string to) => !Regex.IsMatch(to,
        @"^(him|her|them)$|\b(person|contact|chat|screen|on|message|whatsapp|slack|telegram|discord|signal|teams)\b", RegexOptions.IgnoreCase);

    /// An exact name or nickname wins over a first name, which wins over any partial match.
    public static List<ContactChoice> Matching(string said, IReadOnlyList<ContactChoice> people)
    {
        var name = said.ToLowerInvariant();
        var exact = people.Where(p => p.Name.ToLowerInvariant() == name || p.Nickname.ToLowerInvariant() == name).ToList();
        if (exact.Count > 0) return exact;
        var first = people.Where(p => p.Name.ToLowerInvariant().Split(' ')[0] == name).ToList();
        return first.Count > 0 ? first : [.. people];
    }

    private static string Label(ContactChoice p, IReadOnlyList<ContactChoice> people) =>
        people.Count(o => o.Name == p.Name) > 1 ? $"{p.Name} ending {p.Address[Math.Max(0, p.Address.Length - 4)..]}" : p.Name;

    public static string List(IReadOnlyList<ContactChoice> people) => string.Join(", or ", people.Take(5).Select(p => Label(p, people)));

    /// "The second one", "Murali Krishna", "the one ending 1234". Null unless exactly one fits.
    public static ContactChoice? Pick(string answer, IReadOnlyList<ContactChoice> people)
    {
        var said = answer.ToLowerInvariant().Trim().Trim('.', '!', '?');
        var words = said.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        string[][] places = [["first", "1"], ["second", "2"], ["third", "3"], ["fourth", "4"], ["fifth", "5"]];
        for (var i = 0; i < places.Length && i < people.Count; i++)
            if (words.Any(places[i].Contains)) return people[i];
        var full = people.Where(p => Label(p, people).ToLowerInvariant() == said).ToList();
        if (full.Count == 1) return full[0];
        var rest = words.Where(w => w is not ("the" or "one" or "ending")).ToList();
        var fitting = people.Where(p => words.Length > 0 && rest.All(Label(p, people).ToLowerInvariant().Split(' ').Contains)).ToList();
        return fitting.Count == 1 ? fitting[0] : null;
    }

    /// WhatsApp only takes numbers written with their country code.
    public static string? WhatsAppUrl(string address, string words)
    {
        var digits = new string(address.Where(char.IsAsciiDigit).ToArray());
        return address.Trim().StartsWith('+') && digits.Length > 0 ? $"whatsapp://send?phone={digits}&text={Uri.EscapeDataString(words)}" : null;
    }

    public static bool IsSendIt(string said) =>
        said.ToLowerInvariant().Trim().Trim('.', '!', '?') is "send" or "send it" or "yes send it" or "send the message" or "confirm";
}
