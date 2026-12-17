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
    /// Windows ended listening by itself, after a long silence.
    public event Action? Ended;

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
        next.ContinuousRecognitionSession.Completed += (_, _) => { if (recognizer == next) Ended?.Invoke(); };
        await next.ContinuousRecognitionSession.StartAsync();
    }

    /// Ends listening and returns what was said.
    public async Task<string> Stop()
    {
        if (recognizer == null) return "";
        // Windows ends the session itself after a long silence; stopping it again then throws.
        try { await recognizer.ContinuousRecognitionSession.StopAsync(); }   // flushes the last phrase
        catch (InvalidOperationException) { }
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
