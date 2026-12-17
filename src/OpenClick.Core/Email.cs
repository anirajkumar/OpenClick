// Ported from the Mac app: which email you use, your accounts by nickname (the first is the default), and what counts as mail work.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public enum MailProvider { Mail, Gmail, Outlook }

public record MailAccount(string Name, string Address);

public record EmailSettings(MailProvider Provider, IReadOnlyList<MailAccount> Accounts)
{
    private const string Lead = @"^(hey click[, ]+)?(please |can you |could you |i want (you )?to )?";

    /// One per line: "work = me@company.com", or just the address.
    public static List<MailAccount> ParseAccounts(string text) =>
        text.Split('\n', StringSplitOptions.RemoveEmptyEntries)
            .Select(line => line.Split('=', 2).Select(p => p.Trim()).ToArray())
            .Where(p => p[^1].Contains('@') && !p[^1].Contains(' '))
            .Select(p => new MailAccount(p.Length == 2 ? p[0].ToLowerInvariant() : "", p[^1])).ToList();

    private static string Words(string raw) => Regex.Replace(raw.ToLowerInvariant().Trim().Trim('.', '!', '?', ' '), Lead, "");

    /// "Use Gmail for my email".
    public static MailProvider? ProviderChange(string raw)
    {
        foreach (var p in Enum.GetValues<MailProvider>())
        {
            var name = p == MailProvider.Mail ? "(windows |the )?mail( app)?" : p.ToString().ToLowerInvariant();
            if (Regex.IsMatch(Words(raw), $"^(use|switch to|set) {name} (for|as) (my )?(default )?e-?mail( provider| app)?$")) return p;
        }
        return null;
    }

    /// "Open my email", "open my work email": null when something else was asked.
    public (MailProvider Provider, MailAccount? Account)? OpenRequest(string raw)
    {
        var t = Words(raw);
        var m = Regex.Match(t, @"^(?:open|show|go to|check) (?:my |the )?(?:(\w+) )?(e-?mail|inbox|gmail)(?: account| inbox)?$");
        if (!m.Success) return null;
        var wanted = t.Contains("gmail") ? MailProvider.Gmail : Provider;
        if (!m.Groups[1].Success) return (wanted, Accounts.FirstOrDefault());
        return Accounts.FirstOrDefault(a => a.Name == m.Groups[1].Value) is { } account ? (wanted, account) : null;
    }

    /// The web page for an account; null for the mail app.
    public static string? Inbox(MailProvider provider, MailAccount? account) => provider switch
    {
        MailProvider.Gmail => "https://mail.google.com/mail/" + (account == null ? "" : "?authuser=" + Uri.EscapeDataString(account.Address)),
        MailProvider.Outlook => "https://outlook.live.com/mail/",
        _ => null,
    };

    /// Email and mail search: the agent does these, never a shortcut.
    public static bool IsMailRequest(string raw)
    {
        var t = raw.ToLowerInvariant();
        const string verbs = @"(search|find|show( me)?|check|look for|look up|read|write|draft|compose|prepare|create|type|send|reply to|forward)\b";
        return Regex.IsMatch(t, Lead + verbs + @".*\b(e-?mails?|gmail|inbox|mails?|outlook|google drive|my drive)\b")
            || Regex.IsMatch(t, Lead + @"e-?mail \w");
    }

    /// Instructions about email, sent to the agent with a mail request.
    public string Prompt
    {
        get
        {
            var mine = Accounts.Count == 0 ? "" : "The user's accounts are " +
                string.Join(", ", Accounts.Select(a => a.Name.Length == 0 ? a.Address : $"{a.Name}: {a.Address}")) +
                ". Use the first unless they name another; in Gmail put authuser=that address before the # in the URL, elsewhere choose it in From or the account list. ";
            var chosen = Provider == MailProvider.Mail ? "the PC's mail app (Outlook or Mail)" : Provider == MailProvider.Gmail ? "Gmail in the browser" : "Outlook";
            return $"Email means {chosen} unless the user names another. {mine}" +
                "To write in the mail app, open_url \"mailto:address?subject=...&body=...\" (percent-encoded); if you only have a name, leave the address out, " +
                "then type the name in the To field and pick the suggestion. To search it, use its search box (ctrl+e). " +
                "Gmail: https://mail.google.com/mail/?view=cm&fs=1&to=...&su=...&body=... to write, https://mail.google.com/mail/#search/words to search. " +
                "Google Drive: https://drive.google.com/drive/search?q=words . Writing an email is never permission to send it: leave the draft open and tell " +
                "the user to say \"send it\". Only then send (ctrl+return); the app shows its own approval card, so do not ask again.";
        }
    }
}
