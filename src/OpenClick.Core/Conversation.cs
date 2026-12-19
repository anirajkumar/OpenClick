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

    public static readonly string[] MicOffPhrases = ["microphone off", "turn off the mic", "mic off"];
    public static readonly string[] StopPhrases = ["stop listening", "go to sleep", "stop hands free", "that's all"];

    /// Turns the microphone off altogether; "stop listening" only ends the conversation.
    public static bool IsMicOff(string said) =>
        Regex.IsMatch(Regex.Replace(said.ToLowerInvariant(), "[^a-z0-9]+", " "), @"\b(microphone off|turn off the mic|turn off the microphone|turn the microphone off|mic off)\b");

    public static bool IsStop(string said) =>
        Regex.IsMatch(Regex.Replace(said.ToLowerInvariant(), "[^a-z0-9]+", " "), @"\b(stop listening|go to sleep|stop hands free|that s all|thats all)\b");

    /// The command in a sentence heard during a conversation: a repeated or leftover wake word goes.
    public static string Command(string said) =>
        WakeWord.Strip(Regex.Replace(said, $@"^\s*({string.Join('|', WakePhrases)})\b[ ,.!?]*", "", RegexOptions.IgnoreCase)).Trim();
}
