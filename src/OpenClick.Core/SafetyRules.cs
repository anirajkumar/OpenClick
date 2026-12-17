// Ported from the Mac app's SafetyRules: what needs a yes before the agent does it. It judges by what the
// control is called, so an unlabelled button isn't caught.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public static class SafetyRules
{
    public const string Refused = "Not done: the user did not approve it. Do not try to do it another way; tell them it was not done.";

    /// How far the pointer may travel before it counts as you taking over, in pixels at 100% scaling.
    public static int Tolerance(string name) => name switch { "sensitive" => 15, "assistive" => 150, _ => 40 };

    /// A control that sends, deletes or spends.
    public static bool IsConsequential(string label) => Regex.IsMatch(label,
        @"\b(send|delete|remove|erase|discard|empty (the )?(recycle )?(bin|trash)|pay|buy|purchase|place (your )?order|checkout|transfer|publish|post|submit)\b",
        RegexOptions.IgnoreCase);

    private static bool IsChat(string app) =>
        Regex.IsMatch(app, @"^(slack|whatsapp|telegram|discord|signal|teams|ms-teams)(\.|$)", RegexOptions.IgnoreCase);

    /// Shortcuts that send or delete. Enter alone sends only in chat apps.
    public static bool IsConsequentialKey(string key, string app)
    {
        var parts = key.ToLowerInvariant().Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (parts.Length == 0) return false;
        var enter = parts[^1] is "return" or "enter" or "kp_enter";
        if (enter && parts.Any(p => p is "ctrl" or "control")) return true;
        if (parts[^1] is "delete" && parts.Contains("shift")) return true;   // past the Recycle Bin
        return enter && !parts.Contains("shift") && IsChat(app);
    }

    /// What needs a yes before this action, or null when nothing does.
    public static string? Question(ComputerAction a, string app, Func<string> label, Func<bool> passwordFocused) => a.Name switch
    {
        "left_click" or "double_click" or "triple_click" when label() is var name && IsConsequential(name) =>
            $"Click “{(name.Length > 60 ? name[..60] : name)}”?",
        "key" when IsConsequentialKey(a.Text, app) => $"Press {a.Text} in {app}?",
        "type" when passwordFocused() => "Type into a password field?",
        "type" when a.Text.Contains('\n') && IsChat(app) => $"Send this message in {app}?",
        _ => null,
    };
}
