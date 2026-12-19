// Ported from the Mac app's AppLog: an opt-in troubleshooting log on this PC. Never keys or screenshots. Two files of 1 MB at most.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public static class AppLog
{
    public const int Limit = 1_000_000;

    public static string Clean(string text)
    {
        if (Regex.IsMatch(text, @"\b(pass ?word|passcode|otp|cvv|pin)\b", RegexOptions.IgnoreCase)) return "[mentions a password or code, not kept]";
        // Also the agent's "Step 3: type …" lines.
        if (Regex.IsMatch(text, @"^\s*(Step \d+: )?((please|now|and)\s+)?type\b", RegexOptions.IgnoreCase)) return "type [dictated words, not kept]";
        return Regex.Replace(text, @"\b(sk|key|AIza)[-_A-Za-z0-9]{12,}", "[key]").Replace("\r", "").Replace('\n', ' ');
    }

    public static void Write(string file, string kind, string text)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            if (File.Exists(file) && new FileInfo(file).Length > Limit) File.Move(file, file + ".old", overwrite: true);
            // What you dictate isn't kept, wherever "type" sits in the sentence.
            var kept = kind == "heard" && Dictation.Text(text) != null ? "type [dictated words, not kept]" : Clean(text);
            File.AppendAllText(file, $"{DateTime.UtcNow:yyyy-MM-ddTHH:mm:ssZ} {kind}: {kept}\n");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // a log must not stop anything
    }

    public static void Delete(string file)
    {
        try { File.Delete(file); File.Delete(file + ".old"); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
