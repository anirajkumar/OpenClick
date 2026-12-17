// Hold-to-talk with Windows' own dictation.
using System;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using Windows.Media.SpeechRecognition;

namespace OpenClick;

internal sealed class Speech : IDisposable
{
    private SpeechRecognizer? recognizer;
    private readonly StringBuilder heard = new();
    private string guess = "";

    public event Action<string>? Heard;
    /// Windows ended listening by itself, after a long silence.
    public event Action? Ended;

    /// A language tag such as "en-US"; empty is Windows' own speech language.
    public string Language { get; set; } = "";
    /// What Windows last complained about, if anything.
    public string? Complaint { get; private set; }

    public static (string Tag, string Name)[] Languages()
    {
        try { return SpeechRecognizer.SupportedTopicLanguages.Select(l => (l.LanguageTag, l.DisplayName)).ToArray(); }
        catch (Exception) { return []; }
    }

    /// The microphone Windows will use and the language it will listen for.
    private bool fellBack;

    public async Task<string> Describe()
    {
        var mic = "unknown";
        try
        {
            var id = Windows.Media.Devices.MediaDevice.GetDefaultAudioCaptureId(Windows.Media.Devices.AudioDeviceRole.Default);
            mic = (await Windows.Devices.Enumeration.DeviceInformation.CreateFromIdAsync(id)).Name;
        }
        catch (Exception) { }
        var language = Language.Length > 0 ? Language : SpeechRecognizer.SystemSpeechLanguage?.LanguageTag ?? "none";
        return fellBack ? $"Microphone: {mic}. {language} could not be used (its speech pack may be missing), so Windows' own language was used."
            : $"Microphone: {mic}. Speech language: {language}.";
    }

    public async Task Start()
    {
        Dispose();
        heard.Clear();
        guess = "";
        Complaint = null;
        fellBack = false;
        var chosen = Language;
        try { await Open(chosen); }
        // A language can be listed without its speech pack: listen in Windows' own rather than not at all.
        catch (Exception e) when (chosen.Length > 0 && (uint)e.HResult is not (0x80045509 or 0x80070005))
        {
            fellBack = true;
            await Open("");
        }
    }

    private async Task Open(string tag)
    {
        var next = SpeechRecognizer.SupportedTopicLanguages.FirstOrDefault(l => l.LanguageTag == tag) is { } language
            ? new SpeechRecognizer(language) : new SpeechRecognizer();
        recognizer = next;
        // Stopped or restarted while Windows was still loading: that is not an error.
        try { await Listen(next); }
        catch (Exception) when (recognizer != next) { }
    }

    private async Task Listen(SpeechRecognizer next)
    {
        var compiled = await next.CompileConstraintsAsync();
        if (compiled.Status != SpeechRecognitionResultStatus.Success)
            throw new InvalidOperationException($"Speech recognition is not available ({compiled.Status}).");
        next.HypothesisGenerated += (_, e) => { guess = e.Hypothesis.Text; Heard?.Invoke((heard + guess).Trim()); };
        next.ContinuousRecognitionSession.ResultGenerated += (_, e) =>
        {
            heard.Append(e.Result.Text).Append(' ');
            guess = "";
            Heard?.Invoke(heard.ToString().Trim());
        };
        next.RecognitionQualityDegrading += (_, e) => Complaint = e.Problem.ToString();
        next.ContinuousRecognitionSession.Completed += (_, e) =>
        {
            if (recognizer != next) return;
            // A timeout is ordinary silence, and Success or a cancel is us stopping it.
            if (e.Status is not (SpeechRecognitionResultStatus.Success or SpeechRecognitionResultStatus.UserCanceled or SpeechRecognitionResultStatus.TimeoutExceeded))
                Complaint = e.Status.ToString();
            Ended?.Invoke();
        };
        if (recognizer == next) await next.ContinuousRecognitionSession.StartAsync();
    }

    /// Ends listening and returns what was said.
    public async Task<string> Stop()
    {
        var current = recognizer;
        if (current == null) return "";
        // Windows ends the session itself after a long silence; stopping it again then throws.
        try { await current.ContinuousRecognitionSession.StopAsync(); }   // flushes the last phrase
        catch (InvalidOperationException) { }
        // A newer recording has started meanwhile: leave it alone.
        if (recognizer != current) return "";
        var text = (heard.ToString() + guess).Trim();
        Dispose();
        return text;
    }

    public static async Task<int?> Microphones()
    {
        try { return (await Windows.Devices.Enumeration.DeviceInformation.FindAllAsync(Windows.Devices.Enumeration.DeviceClass.AudioCapture)).Count; }
        catch (Exception) { return null; }
    }

    public void Dispose()
    {
        recognizer?.Dispose();
        recognizer = null;
    }
}
