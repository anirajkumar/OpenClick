// Offline voices (Supertonic 3), ported from the Mac's LocalVoice.swift: which text they may read, and how it is cut up.
// Only these pure rules are here; the runner (sherpa-onnx) is a download the user has not approved yet.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public enum LocalVoice { Female, Male }

public static class LocalVoiceRules
{
    public const string Engine = "offline";
    public static readonly HashSet<string> Languages = new("ar bg cs da de el en es et fi fr hi hr hu id it ja ko lt lv nl pl pt ro ru sk sl sv tr uk vi".Split(' '));

    public static string Title(LocalVoice voice) => voice == LocalVoice.Female ? "Female" : "Male";
    /// The speaker number the model uses.
    public static int Number(LocalVoice voice) => voice == LocalVoice.Female ? 0 : 5;

    /// The language to read this in, or null when the system voice has to (Telugu, for example). 'chosen' is the language
    /// picked in Settings; without one, English unless the writing says otherwise.
    /// ponytail: Windows has no language detector in .NET, so this reads the script; Cyrillic is taken as Russian, and Latin
    /// scripts as English. Pick the language in Settings for others.
    public static string? Language(string text, string? chosen)
    {
        if (chosen != null) return Languages.Contains(chosen) ? chosen : null;
        var letters = text.Where(char.IsLetter).Where(c => c > 0x24F && !(c is >= (char)0x1E00 and <= (char)0x1EFF)).ToList();
        if (letters.Count == 0) return "en";
        var first = letters[0];
        string? found = first switch
        {
            >= (char)0x0900 and <= (char)0x097F => "hi",
            >= (char)0xAC00 and <= (char)0xD7AF => "ko",
            >= (char)0x3040 and <= (char)0x30FF => "ja",
            >= (char)0x0370 and <= (char)0x03FF => "el",
            >= (char)0x0600 and <= (char)0x06FF => "ar",
            >= (char)0x0400 and <= (char)0x04FF => "ru",
            _ => null,
        };
        return found != null && Languages.Contains(found) ? found : null;
    }

    /// The voices' licence rules out medical advice, so replies that look like it use the system voice.
    /// ponytail: English words only; a word list is a rough net, not a promise.
    public static bool LooksMedical(string text) => Regex.IsMatch(text,
        @"\b(\d+ ?(mg|mcg|ml)|dos(e|es|age)|symptoms?|diagnos\w+|medicines?|medications?|medical|prescri\w+|treatments?|therap(y|ies)|antibiotics?|tablets? (a|per|every|twice|once)|painkillers?|ibuprofen|paracetamol|aspirin|insulin|vaccin\w+|disease|infections?|fever|blood (pressure|sugar)|cancer|tumou?rs?|diabet\w+|pregnan\w+|surgery|overdose|see a doctor|your doctor)\b",
        RegexOptions.IgnoreCase);

    /// Sentence by sentence, so the first one is heard early. Very long ones are cut at a comma or space,
    /// and scraps ("Hi.") go with the sentence after them.
    public static List<string> Pieces(string text, int limit = 200)
    {
        var output = new List<string>();
        var current = new System.Text.StringBuilder();
        void Close()
        {
            var done = current.ToString().Trim();
            if (done.Any(char.IsLetterOrDigit)) output.Add(done);
            current.Clear();
        }
        for (var i = 0; i < text.Length; i++)
        {
            var letter = text[i];
            current.Append(letter);
            var spaceNext = i + 1 == text.Length || char.IsWhiteSpace(text[i + 1]);
            var ends = "。！？।".Contains(letter) || ".!?".Contains(letter) && spaceNext || letter is '\n' or '\r';
            if (ends && current.Length >= 12) { Close(); continue; }
            if (current.Length < limit) continue;
            var line = current.ToString();
            var cut = line.LastIndexOfAny([',', ';', ':', '،', '、']);
            if (cut < 0) cut = line.LastIndexOfAny([' ', '\t']);
            if (cut <= 40) { Close(); continue; }
            current.Clear().Append(line[(cut + 1)..]);
            var head = line[..(cut + 1)];
            var rest = current.ToString();
            current.Clear().Append(head);
            Close();
            current.Append(rest);
        }
        Close();
        return output;
    }
}
