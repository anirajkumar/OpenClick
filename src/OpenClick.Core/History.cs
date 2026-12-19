// Past conversations, read back from the log so you can look at them and delete them.
using System.Globalization;

namespace OpenClick.Core;

/// `Ask` is what you asked, or null for something OpenClick said on its own.
public record PastTalk(int Id, DateTime Date, string? Ask, List<string> Replies, List<string> Lines);

public static class History
{
    private static string[] Files(string file) => [file + ".old", file];

    private static string[] Read(string file)
    {
        try { return File.Exists(file) ? File.ReadAllLines(file) : []; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }

    /// Oldest first. A talk starts with something heard, or after two quiet minutes.
    public static List<PastTalk> Talks(string file)
    {
        var talks = new List<PastTalk>();
        var last = DateTime.MinValue;
        foreach (var line in Files(file).SelectMany(Read))
        {
            var parts = line.Split(' ', 3);
            if (parts.Length != 3 || !parts[1].EndsWith(':')
                || !DateTime.TryParse(parts[0], CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var date)) continue;
            string kind = parts[1][..^1], text = parts[2];
            if (kind == "heard" || talks.Count == 0 || (date - last).TotalSeconds > 120)
                talks.Add(new(talks.Count, date, kind == "heard" ? text : null, [], []));
            // What it said is what you read back; its steps are only kept for deleting.
            if (kind == "said") talks[^1].Replies.Add(text);
            talks[^1].Lines.Add(line);
            last = date;
        }
        return talks;
    }

    /// Removes these talks from the log files themselves. False if a file couldn't be rewritten.
    public static bool Delete(IEnumerable<PastTalk> talks, string file)
    {
        var gone = talks.SelectMany(t => t.Lines).ToHashSet();
        var all = true;
        foreach (var path in Files(file).Where(File.Exists))
            try
            {
                File.WriteAllLines(path + ".tmp", File.ReadAllLines(path).Where(l => !gone.Contains(l)));
                File.Move(path + ".tmp", path, overwrite: true);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { all = false; }
        return all;
    }
}

/// A reply that only announces the next step ("I'll wait for the results") hasn't finished the task.
public static class UnfinishedReply
{
    public static bool Matches(string text)
    {
        var t = text.ToLowerInvariant().Replace('’', '\'');
        return !t.Contains('?') && System.Text.RegularExpressions.Regex.IsMatch(t,
            @"\b(i'll|i will|let me|i'm going to)( \w+)? (wait|check|try|look|scroll|search|open|take)\b");
    }
}
