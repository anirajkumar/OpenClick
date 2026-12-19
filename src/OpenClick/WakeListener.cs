// Waits for "Hey Click". A fixed list of phrases is recognised by Windows on this PC, so nothing is sent anywhere.
using System;
using System.Linq;
using System.Threading.Tasks;
using OpenClick.Core;
using Windows.Globalization;
using Windows.Media.SpeechRecognition;

namespace OpenClick;

internal sealed class WakeListener : IDisposable
{
    private SpeechRecognizer? recognizer;

    /// True once Windows has ended the session by itself; start a new one.
    public bool Ended { get; private set; }

    public async Task Start(Action<string> heard, params string[] also)
    {
        Dispose();
        Ended = false;
        // "Hey Click" is English, whatever the PC's own speech language is.
        var english = SpeechRecognizer.SupportedGrammarLanguages.FirstOrDefault(l => l.LanguageTag.StartsWith("en", StringComparison.OrdinalIgnoreCase));
        var next = recognizer = new SpeechRecognizer(english ?? SpeechRecognizer.SystemSpeechLanguage);
        // Switched off while Windows was still loading: that is not an error.
        try { await Listen(next, heard, also); }
        catch (Exception) when (recognizer != next) { }
    }

    private async Task Listen(SpeechRecognizer next, Action<string> heard, string[] also)
    {
        next.Constraints.Add(new SpeechRecognitionListConstraint(Conversation.WakePhrases.Concat(Conversation.StopPhrases).Concat(Conversation.MicOffPhrases).Concat(also)));
        var compiled = await next.CompileConstraintsAsync();
        if (compiled.Status != SpeechRecognitionResultStatus.Success)
            throw new InvalidOperationException($"Windows could not load the wake phrase ({compiled.Status}).");
        next.ContinuousRecognitionSession.AutoStopSilenceTimeout = TimeSpan.FromHours(1);
        next.ContinuousRecognitionSession.ResultGenerated += (_, e) =>
        {
            if (e.Result.Confidence is SpeechRecognitionConfidence.High or SpeechRecognitionConfidence.Medium) heard(e.Result.Text);
        };
        next.ContinuousRecognitionSession.Completed += (_, _) => Ended = true;
        if (recognizer == next) await next.ContinuousRecognitionSession.StartAsync();
    }

    public void Dispose()
    {
        recognizer?.Dispose();
        recognizer = null;
    }
}
