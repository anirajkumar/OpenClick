// Words about a dialog on screen: asking what it says, and naming one of its buttons. Pure.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public static class DialogChoice
{
    private static string Plain(string text)
    {
        var t = string.Join(' ', Regex.Split(text.ToLowerInvariant().Replace('’', '\''), @"[^\p{L}\p{N}']+").Where(w => w.Length > 0));
        return Regex.Replace(t, "^((hey click|please|click on|click|press|choose|select|tap) )+", "");
    }

    public static bool IsAsking(string said) => Regex.IsMatch(Plain(said),
        "^(what('s| is| does)? (this|that|the) (dialog|popup|pop up|alert|message|box)( say| saying)?|read (me )?(this|that|the) (dialog|popup|pop up|alert|message|box))$");

    /// The one button meant, by its whole name or its first words. Null when unsure: nothing is pressed.
    public static int? Pick(string said, IReadOnlyList<string> buttons)
    {
        var wanted = Plain(said);
        var names = buttons.Select(Plain).ToList();
        var exact = names.IndexOf(wanted);
        if (exact >= 0) return exact;
        var starting = Enumerable.Range(0, names.Count).Where(i => wanted.Length >= 4 && names[i].StartsWith(wanted + " ")).ToList();
        return starting.Count == 1 ? starting[0] : null;
    }
}
