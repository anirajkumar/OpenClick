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

    /// While a reply is spoken: free speech, so you can talk over it. What it hears includes its own voice from the speakers;
    /// BargeIn tells the two apart. Words are passed on as they are heard, not only when you stop.
    public async Task StartDictation(Action<string> heard)
    {
        Dispose();
        Ended = false;
        var next = recognizer = new SpeechRecognizer(SpeechRecognizer.SystemSpeechLanguage);
        try
        {
            next.Constraints.Add(new SpeechRecognitionTopicConstraint(SpeechRecognitionScenario.Dictation, "dictation"));
            if ((await next.CompileConstraintsAsync()).Status != SpeechRecognitionResultStatus.Success) { Ended = true; return; }
            next.ContinuousRecognitionSession.AutoStopSilenceTimeout = TimeSpan.FromHours(1);
            next.ContinuousRecognitionSession.ResultGenerated += (_, e) => { if (e.Result.Text.Length > 0) heard(e.Result.Text); };
            next.HypothesisGenerated += (_, e) => { if (e.Hypothesis.Text.Length > 0) heard(e.Hypothesis.Text); };
            next.ContinuousRecognitionSession.Completed += (_, _) => Ended = true;
            if (recognizer == next) await next.ContinuousRecognitionSession.StartAsync();
        }
        catch (Exception) { Ended = true; }   // no online speech recognition: it simply can't be talked over
    }

    private async Task Listen(SpeechRecognizer next, Action<string> heard, string[] also)
    {
        next.Constraints.Add(new SpeechRecognitionListConstraint(Conversation.WakePhrases.Concat(also)));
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
