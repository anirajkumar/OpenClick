// The "Hey Click" conversation, as in the Mac's VoiceCommandController: the wake phrase starts it, every
// sentence after that is a command, and a quiet minute or "stop listening" ends it.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public sealed class Conversation
{
    public static readonly string[] WakePhrases = ["hey click", "hey clicky", "hey clique", "hay click", "hi click", "hey openclick", "hey open click", "okay click", "ok click"];
    public static readonly TimeSpan IdleLimit = TimeSpan.FromSeconds(60);
    private DateTime last;

    public bool Awake { get; private set; }

    public void Wake(DateTime now) => (Awake, last) = (true, now);
    public void Touch(DateTime now) => last = now;
    public void End() => Awake = false;
    public bool Idle(DateTime now) => Awake && now - last > IdleLimit;

    /// "Stop listening" and "microphone off" count only as the whole thing said, so a sentence
    /// that merely mentions them (or a video playing nearby) does nothing.
    private static bool Whole(string said, string phrase)
    {
        var text = Regex.Replace(said.ToLowerInvariant(), "[^a-z0-9]+", " ").Trim();
        return Regex.IsMatch(text, $"^((ok|okay|please|now|and) )*({phrase})( (now|please|thanks|thank you|for now))*$");
    }

    /// Turns the microphone off altogether; "stop listening" only ends the conversation.
    public static bool IsMicOff(string said)
    {
        const string mic = "(mic|mike|microphone)";
        return Whole(Command(said), $"{mic} off|turn off (the |my )?{mic}|turn (the |my )?{mic} off");
    }

    public static bool IsStop(string said) => Whole(Command(said), "stop listening|go to sleep|stop hands free|that s all|thats all");

    /// The command in a sentence heard during a conversation: a repeated or leftover wake word goes.
    public static string Command(string said) =>
        WakeWord.Strip(Regex.Replace(said, $@"^\s*({string.Join('|', WakePhrases)})\b[ ,.!?]*", "", RegexOptions.IgnoreCase)).Trim();
}
