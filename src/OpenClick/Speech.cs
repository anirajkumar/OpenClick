// Hold-to-talk with Windows' own dictation.
using System;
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

    public async Task Start()
    {
        Dispose();
        heard.Clear();
        guess = "";
        var next = new SpeechRecognizer();
        recognizer = next;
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
        await next.ContinuousRecognitionSession.StartAsync();
    }

    /// Ends listening and returns what was said.
    public async Task<string> Stop()
    {
        if (recognizer == null) return "";
        await recognizer.ContinuousRecognitionSession.StopAsync();   // flushes the last phrase
        var text = (heard.ToString() + guess).Trim();
        Dispose();
        return text;
    }

    public void Dispose()
    {
        recognizer?.Dispose();
        recognizer = null;
    }
}
