// Ported from the Mac app's SafetyRules: what needs a yes before the agent does it. It judges by what the
// control is called, so an unlabelled button isn't caught.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

/// What can be read about the screen, asked only when a rule needs it.
public record Eyes(Func<string> Label, Func<bool> PasswordFocused, Func<string> Field, Func<string> EnterButton, Func<bool> PayingPage);

public static class SafetyRules
{
    public const string Refused = "Not done: the user did not approve it. Do not try to do it another way; tell them it was not done.";

    /// How far the pointer may travel before it counts as you taking over, in pixels at 100% scaling.
    public static int Tolerance(string name) => name switch { "sensitive" => 15, "assistive" => 150, _ => 40 };

    /// A spoken "no" may decline an approval; a yes still has to be pressed.
    public static bool IsNo(string said) => Regex.IsMatch(Regex.Replace(said.ToLowerInvariant(), "[^a-z]+", " ").Trim(),
        @"^((hey click|ok|okay|please) )*(no|nope|don t|do not|no don t|no thanks)( (don t|thanks|thank you))*$");

    /// A control that sends, deletes, spends, agrees or changes an account.
    /// What was clicked, from the element and the ones around it (nearest first). A price inside a button
    /// named "Pay ..." is the Pay button; a name on something that is not a button counts only when there is no button.
    public static string ClickLabel(IEnumerable<(string Role, string[] Names)> chain)
    {
        var list = chain.ToList();
        bool Pressable(string role) => role is "Button" or "Hyperlink" or "SplitButton" or "MenuItem" or "AXButton" or "AXLink";
        return list.Where(e => Pressable(e.Role)).SelectMany(e => e.Names).FirstOrDefault(n => n.Length > 0)
            ?? list.SelectMany(e => e.Names).FirstOrDefault(n => n.Length > 0) ?? "";
    }

    public static bool IsConsequential(string label) => Regex.IsMatch(label,
        @"\b(send|delete|remove|erase|discard|empty (the )?(recycle )?(bin|trash)|(move|send) to (the )?(recycle )?(bin|trash)|pay|buy|purchase|place (your |my |the )?(order|bid)|order now|checkout|donate|transfer|withdraw|publish|post|submit|confirm|book (now|it)|reserve|subscribe|unsubscribe|allow|authori[sz]e|approve|accept|agree|install|uninstall|reset|disable|turn off|deactivate|sign ?out|log ?out|merge|deploy)\b",
        RegexOptions.IgnoreCase);

    /// Dropping something here deletes it.
    public static bool IsTrash(string label) => label.ToLowerInvariant() is "recycle bin" or "trash" or "bin";

    /// A button that makes the page in front a payment or a booking.
    public static bool IsPaying(string label) => Regex.IsMatch(label,
        @"^(pay|place (your |my )?(order|bid)|complete (your |my )?(purchase|order|booking|payment)|confirm (and |your |my )?(pay|payment|purchase|order|booking|transfer)|book now|transfer|send money)\b",
        RegexOptions.IgnoreCase);

    private static string[] Parts(string key) => key.ToLowerInvariant().Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    /// Enter, or a key that does the same.
    public static bool IsReturn(string key)
    {
        var parts = Parts(key);
        return parts.Length > 0 && (parts[^1] is "return" or "enter" or "kp_enter"
            || parts[^1] is "m" or "j" && parts.Any(p => p is "ctrl" or "control"));
    }

    private static bool IsChat(string app) =>
        Regex.IsMatch(app, @"^(slack|whatsapp|telegram|discord|signal|teams|ms-teams)(\.|$)", RegexOptions.IgnoreCase);

    public static bool IsBrowser(string app) => Regex.IsMatch(app, @"^(chrome|msedge|firefox|brave|opera|vivaldi)$", RegexOptions.IgnoreCase);

    /// A terminal window, or the terminal inside a code editor, which names its field "Terminal …".
    public static bool IsTerminal(string app, string field = "") =>
        Regex.IsMatch(app, @"^(windowsterminal|powershell|pwsh|powershell_ise|cmd|conhost|openconsole|wt|mintty|bash|wsl|alacritty|wezterm-gui|kitty|hyper|tabby|warp|conemu64|conemu)$", RegexOptions.IgnoreCase)
        || field.StartsWith("Terminal", StringComparison.OrdinalIgnoreCase);

    /// Shortcuts that send or delete. Enter alone sends in chat apps and runs the command in a terminal.
    public static bool IsConsequentialKey(string key, string app, string field = "")
    {
        var parts = Parts(key);
        if (parts.Length == 0) return false;
        if (IsReturn(key) && parts.Any(p => p is "ctrl" or "control")) return true;
        if (parts[^1] is "delete" && parts.Contains("shift")) return true;   // past the Recycle Bin
        if (IsReturn(key) && IsTerminal(app, field)) return true;
        return IsReturn(key) && !parts.Contains("shift") && IsChat(app);
    }

    /// What needs a yes before this action, or null when nothing does.
    public static string? Question(ComputerAction a, string app, Eyes eyes)
    {
        static string Short(string s) => s.Length > 60 ? s[..60] : s;
        switch (a.Name)
        {
            case "left_click" or "double_click" or "triple_click" or "middle_click":
                var name = eyes.Label();
                return IsConsequential(name) ? $"Click “{Short(name)}”?" : null;
            case "left_click_drag":
                return IsTrash(eyes.Label()) ? "Drag this to the Recycle Bin?" : null;
            case "key":
                if (IsConsequentialKey(a.Text, app) || IsReturn(a.Text) && IsConsequentialKey(a.Text, app, eyes.Field())) return $"Press {a.Text} in {app}?";
                var space = Parts(a.Text) is ["space"];
                if (!space && !IsReturn(a.Text)) return null;
                var button = eyes.EnterButton();
                if (IsConsequential(button)) return $"Press {a.Text} on “{Short(button)}”?";
                return !space && IsBrowser(app) && eyes.PayingPage() ? "Press Enter on a page with a payment button?" : null;
            case "type":
                if (eyes.PasswordFocused()) return "Type into a password field?";
                if (IsBrowser(app) && TypedAddress(a.Text) is { } address && MayLeak(address, "")) return $"Type this address? It carries details to {Host(address)}.";
                if (!a.Text.Contains('\n')) return null;
                if (IsChat(app)) return $"Send this message in {app}?";
                return IsTerminal(app, eyes.Field()) ? $"Run this command in {app}?" : null;
            default: return null;
        }
    }

    /// Well-known places whose addresses normally carry a search or a draft.
    private static readonly string[] UsualSites = ["google.com", "google.co.in", "google.co.uk", "youtube.com", "bing.com", "duckduckgo.com", "wikipedia.org",
        "amazon.com", "amazon.in", "amazon.co.uk", "github.com", "x.com", "twitter.com", "reddit.com", "linkedin.com",
        "apple.com", "live.com", "office.com", "microsoft.com", "netflix.com", "spotify.com", "booking.com"];

    public static string Host(string address) => Uri.TryCreate(address, UriKind.Absolute, out var url) ? url.Host : address;

    /// Could this address carry something private to a site you never mentioned? A page can't be allowed
    /// to talk the model into opening "evil.example/?d=<your words>".
    public static bool MayLeak(string address, string task)
    {
        if (!Uri.TryCreate(address, UriKind.Absolute, out var url) || url.Scheme is not ("http" or "https")) return false;
        var host = url.Host.ToLowerInvariant();
        var labels = host.Split('.', StringSplitOptions.RemoveEmptyEntries);
        var carries = url.Query.Length > 1 || url.UserInfo.Length > 0 || url.Fragment.Length > 21
            || url.AbsolutePath.Length > 120 || labels.Any(l => l.Length > 40);
        if (!carries) return false;
        // Anyone can make a form or a script on these, whoever owns the site.
        var anyones = host.StartsWith("script.") || host.StartsWith("sites.") || url.AbsolutePath.Contains("/forms/");
        if (!anyones && UsualSites.Any(s => host == s || host.EndsWith("." + s))) return false;
        // The site's own name, not a subdomain: "weather.evil.example" is evil.
        var name = labels.SkipLast(1).ToList();
        if (name.Count > 1 && labels[^1].Length == 2 && name[^1] is "co" or "com" or "org" or "net" or "gov" or "ac" or "edu") name.RemoveAt(name.Count - 1);
        var said = new string(task.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());
        return name.Count == 0 || name[^1].Length < 3 || !said.Contains(new string(name[^1].Where(char.IsLetterOrDigit).ToArray()));
    }

    /// Words typed into a browser that are really an address.
    public static string? TypedAddress(string text)
    {
        var t = text.Trim();
        if (!t.Contains('.') || t.Any(char.IsWhiteSpace)) return null;
        return t.Contains("://") ? t : "https://" + t;
    }
}
