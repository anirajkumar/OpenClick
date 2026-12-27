// Which installed app was meant, when the name was run together, spelled out or misheard; and talking over a reply. Ported from the Mac's AppMatch.swift and BargeIn.swift. Pure.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

/// How a word sounds, roughly: its consonants. "Purchase" and "perch" come out one letter apart.
public static class Sounds
{
    public static string Squash(string text) => new(text.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());

    public static string Skeleton(string text)
    {
        var s = Squash(text);
        foreach (var (from, to) in new[] { ("ch", "x"), ("sh", "s"), ("ph", "f"), ("ck", "k"), ("q", "k"), ("c", "k"), ("z", "s") }) s = s.Replace(from, to);
        var kept = new System.Text.StringBuilder();
        foreach (var letter in s)
            if (!"aeiouyhw".Contains(letter) && (kept.Length == 0 || kept[^1] != letter)) kept.Append(letter);
        return kept.ToString();
    }

    /// How many letters have to be added, dropped or changed.
    public static int Distance(string a, string b)
    {
        var row = Enumerable.Range(0, b.Length + 1).ToArray();
        for (var i = 0; i < a.Length; i++)
        {
            var corner = row[0];
            row[0] = i + 1;
            for (var j = 0; j < b.Length; j++)
            {
                var next = Math.Min(Math.Min(row[j + 1] + 1, row[j] + 1), corner + (a[i] == b[j] ? 0 : 1));
                corner = row[j + 1];
                row[j + 1] = next;
            }
        }
        return row[b.Length];
    }
}

public record AppFound(int Index, bool Sure);

public static class AppMatch
{
    /// Is this window the named app's? Edge puts an invisible character inside its own name, so only letters and digits count.
    public static bool IsWindowOf(string app, string process, string title)
    {
        static string Plain(string s) => Regex.Replace(s.ToLowerInvariant(), @"[^\p{L}\p{N}]", "");
        var name = Plain(app);
        return name.Length > 0 && (Plain(process) == name || Plain(title).EndsWith(name));
    }

    /// "My recently developed Tree Perch app" is Tree Perch.
    public static string Bare(string said)
    {
        var s = Regex.Replace(said.ToLowerInvariant(), @"^((the|my|our|a|new|newly|recently|just|own|latest|developed|built|made|created|installed) )+(?=\S)", "");
        return Regex.Replace(s, @"(?<=\S)( app| application|\.exe)$", "").Trim();
    }

    public static AppFound? Find(string said, IReadOnlyList<string> names)
    {
        var lowered = names.Select(n => n.ToLowerInvariant()).ToList();
        foreach (var name in new[] { Regex.Replace(said.ToLowerInvariant(), @"\.exe", "").Trim(), Bare(said) }.Where(n => n.Length > 0))
        {
            var exact = lowered.IndexOf(name);
            if (exact < 0 && Sounds.Squash(name).Length > 0) exact = Enumerable.Range(0, names.Count).Select(i => (int?)i).FirstOrDefault(i => Sounds.Squash(names[i!.Value]) == Sounds.Squash(name)) ?? -1;
            if (exact < 0) exact = lowered.FindIndex(l => l.Contains(name));
            if (exact >= 0) return new(exact, true);
        }
        // Every way it may have been meant: as heard, or without a word that only repeats or spells another.
        var words = Bare(said).Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var sounds = words.Select(Sounds.Skeleton).ToArray();
        var ways = new List<string[]> { words };
        if (words.Length > 2)
            for (var i = 0; i < words.Length; i++)
                if (Enumerable.Range(0, words.Length).Any(j => j != i && sounds[i].Length > 1 && sounds[j].Length > 1 && Sounds.Distance(sounds[i], sounds[j]) <= 1))
                    ways.Add(words.Where((_, k) => k != i).ToArray());
        // The only one that fits; copies of one app count once.
        int? Only(Func<string, bool> fits)
        {
            var found = Enumerable.Range(0, names.Count).Where(i => fits(names[i])).ToList();
            return found.Select(i => Sounds.Squash(names[i])).Distinct().Count() == 1 ? found[0] : null;
        }
        var heard = ways.Select(w => Sounds.Skeleton(string.Concat(w))).ToList();
        if (Only(n => { var own = Sounds.Skeleton(n); return own.Length >= 4 && heard.Contains(own); }) is { } same) return new(same, true);
        var spelled = ways.Select(w => Sounds.Squash(string.Concat(w))).ToList();
        return Only(name =>
        {
            var own = Sounds.Skeleton(name); var letters = Sounds.Squash(name);
            return own.Length >= 5 && heard.Any(h => Sounds.Distance(h, own) <= 1) || letters.Length >= 8 && spelled.Any(s => Sounds.Distance(s, letters) <= 2);
        }) is { } maybe ? new(maybe, false) : null;
    }

    public static string Question(string name, string closest) => $"I couldn't find an app called {name}. Did you mean {Spoken(closest)}?";

    /// "Yes" to that question, as the request it stands for.
    public static string? Accepted(string answer, string after)
    {
        var asked = after.LastIndexOf(". Did you mean ", StringComparison.Ordinal);
        if (!(DirectMessage.IsYes(answer) || answer.ToLowerInvariant().StartsWith("yes open")) || !after.StartsWith("I couldn't find an app called ") || !after.EndsWith('?') || asked < 0) return null;
        return "open " + after[(asked + ". Did you mean ".Length)..^1];
    }

    /// For the speech recogniser: "TreePerch" as it is said.
    public static string Spoken(string name) => Regex.Replace(name, @"(?<=[a-z])(?=[A-Z])", " ");
}

/// Talking over a reply. The microphone hears the reply from the speakers too, so what is heard is held against what is being said:
/// only words that aren't in it, or not in its order, are yours.
public static class BargeIn
{
    public enum Cut { Stop, Listen }

    /// 'talking': in a conversation, in a language the recogniser follows. Otherwise only "stop" and "Hey Click" count.
    public static Cut? Decide(string heard, string reply, bool talking)
    {
        if (WakeTail(heard, reply) != null) return Cut.Listen;
        if (IsInterrupt(heard, reply)) return Cut.Stop;
        if (!talking) return null;
        if (Yours(heard, reply, 3) != null) return Cut.Listen;
        if (Yours(heard, reply) is { } few && Steering.Parse(few) is { } order && order != TaskControl.Resume) return Cut.Stop;
        return null;
    }

    public static bool IsInterrupt(string heard, string reply)
    {
        var words = Regex.Split(heard.ToLowerInvariant(), @"[^\p{L}]+").Where(w => w.Length > 0).ToArray();
        return words.Length > 0 && words[^1] is "stop" or "quiet" && !reply.ToLowerInvariant().Contains(words[^1]);
    }

    /// Your own words in what was heard, or null when it is all echo.
    public static string? Yours(string heard, string reply, int least = 1)
    {
        if (WakeTail(heard, reply) is { } tail) return Yours(tail, reply, least) ?? "";
        var words = heard.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var echoes = Echo(words, reply);
        for (var start = 0; start < words.Length; start++)
        {
            if (echoes[start]) continue;
            var own = echoes.Skip(start).Count(e => !e);
            if (own >= least && (words.Length - start - own) * 4 <= own) return string.Join(" ", words.Skip(start));
        }
        return null;
    }

    private static string Flat(string text) => new(text.ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) ? c : ' ').ToArray());

    /// What follows "Hey Click", unless the reply says that itself.
    private static string? WakeTail(string heard, string reply)
    {
        var low = Flat(heard);
        if (low.Length != heard.Length || WakeWord.Last(low) is not { } found || WakeWord.Last(Flat(reply)) != null) return null;
        return heard[found.End..].Trim().Trim(heard.Where(char.IsPunctuation).Distinct().ToArray()).Trim();
    }

    private static readonly HashSet<string> Numbers = [.. "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million point percent dollars pounds euros rupees degrees oh am pm first second third half past quarter".Split(' ')];

    /// An echo is in the reply, and near another word that is near it there too. A word you happen to share isn't.
    private static bool[] Echo(string[] heard, string reply)
    {
        var said = Regex.Split(reply, @"[^\p{L}\p{N}'’]+").Select(Sounds.Squash).Where(s => s.Length > 0).ToArray();
        var counts = reply.Any(char.IsDigit);
        var sounds = said.Select(Sounds.Skeleton).ToArray();
        var words = heard.Select(Sounds.Squash).ToArray();
        var places = words.Select(word =>
        {
            var sound = Sounds.Skeleton(word);
            return Enumerable.Range(0, said.Length).Where(i =>
            {
                var own = said[i];
                if (own == word) return true;
                if (Math.Min(own.Length, word.Length) >= 4 && (own.StartsWith(word, StringComparison.Ordinal) || own.EndsWith(word, StringComparison.Ordinal) || word.StartsWith(own, StringComparison.Ordinal))) return true;
                // Misheard: names come back as whatever sounds like them.
                return sound.Length >= 2 && sound == sounds[i] || Math.Min(sound.Length, sounds[i].Length) >= 3 && Sounds.Distance(sound, sounds[i]) <= 1;
            }).ToList();
        }).ToArray();
        return Enumerable.Range(0, words.Length).Select(k =>
        {
            if (words[k].Length == 0 || counts && (Numbers.Contains(words[k]) || words[k].Any(char.IsDigit))) return true;
            return new[] { -2, -1, 1, 2 }.Any(step => k + step >= 0 && k + step < words.Length
                && places[k].Any(p => places[k + step].Any(q => step > 0 ? q - p is >= 1 and <= 3 : p - q is >= 1 and <= 3)));
        }).ToArray();
    }
}
