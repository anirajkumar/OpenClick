// Spoken replies with Windows' own offline voices, and the chirps while a drawing is worked out.
using System;
using System.IO;
using System.Linq;
using System.Media;
using System.Threading.Tasks;
using OpenClick.Core;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Media.SpeechSynthesis;

namespace OpenClick;

internal sealed class Voice
{
    private MediaPlayer? player;
    private SpeechSynthesizer? synthesizer;
    private TaskCompletionSource? done;
    private int turn;
    private string? saying;
    private TaskCompletionSource? piece;

    /// The offline voices; null when not in use. 'Choice' says which voice and language to read in right now.
    public LocalVoiceEngine? Engine { get; set; }
    public Func<(int Sid, string? Chosen)?>? OfflineChoice { get; set; }

    /// The whole line being spoken, to tell its own voice from yours when you talk over it.
    public string? Saying => Speaking ? saying : null;

    /// The words said so far, following the playback; null when nothing is being spoken.
    public string? SoFar
    {
        get
        {
            if (!Speaking || saying == null) return null;
            var session = player?.PlaybackSession;
            var length = session?.NaturalDuration ?? TimeSpan.Zero;
            return Ticker.SoFar(saying, length > TimeSpan.Zero ? session!.Position / length : 0);
        }
    }

    /// The chosen cloud voice; null audio, or a failure, falls back to Windows.
    public Func<string, Task<byte[]?>>? Cloud { get; set; }

    public bool Speaking => done is { Task.IsCompleted: false };

    /// Completes when the line has been spoken or stopped. A missing voice is silent, not an error.
    public async Task Say(string text, TalkMode mode, bool force = false, bool system = false)
    {
        Stop();
        var line = Talk.Spoken(text, mode);
        if ((mode == TalkMode.Silent && !force) || line.Length == 0) return;
        var mine = turn;
        var finished = done = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        try
        {
            // The offline voice, sentence by sentence. Not for what the licence rules out, languages it lacks, or visitors.
            if (!system && Engine != null && OfflineChoice?.Invoke() is { } pick && !LocalVoiceRules.LooksMedical(line)
                && LocalVoiceRules.Language(line, pick.Chosen) is { } language)
            {
                var rest = await SayOffline(line, pick.Sid, language, mine);
                if (mine != turn) return;
                if (rest == null) { finished.TrySetResult(); return; }
                line = rest;   // a sentence went wrong or took too long: the system voice reads from there
            }
            byte[]? audio = null;
            try { if (Cloud != null) audio = await Cloud(line); }
            catch (Exception e) when (e is ApiException or IOException or UnauthorizedAccessException) { }
            if (mine != turn) return;
            Windows.Storage.Streams.IRandomAccessStream stream;
            string kind;
            if (audio != null)
            {
                stream = new MemoryStream(audio).AsRandomAccessStream();
                kind = audio.AsSpan().StartsWith("RIFF"u8) ? "audio/wav" : "audio/mpeg";
            }
            else
            {
                synthesizer ??= new SpeechSynthesizer();
                var spoken = await synthesizer.SynthesizeTextToStreamAsync(line);
                (stream, kind) = (spoken, spoken.ContentType);
            }
            if (mine != turn) return;
            if (player == null)
            {
                player = new MediaPlayer();
                player.MediaEnded += (_, _) => (piece ?? done)?.TrySetResult();
                player.MediaFailed += (_, _) => (piece ?? done)?.TrySetResult();
            }
            player.Source = MediaSource.CreateFromStream(stream, kind);
            player.Play();
            saying = line;
            await finished.Task;
        }
        catch (Exception) { finished.TrySetResult(); }
    }

    /// Reads the line with the offline voice, making the next sentence while one plays. Null when all was read;
    /// otherwise the rest, for the system voice.
    private async Task<string?> SayOffline(string line, int sid, string language, int mine)
    {
        var pieces = LocalVoiceRules.Pieces(line);
        if (pieces.Count == 0) return null;
        var next = Engine!.Make(pieces[0], language, sid);
        for (var i = 0; i < pieces.Count; i++)
        {
            var audio = await next;
            if (mine != turn) return null;
            if (audio == null) return string.Join(" ", pieces.Skip(i));
            next = i + 1 < pieces.Count ? Engine.Make(pieces[i + 1], language, sid) : Task.FromResult<byte[]?>(null);
            if (player == null)
            {
                player = new MediaPlayer();
                player.MediaEnded += (_, _) => (piece ?? done)?.TrySetResult();
                player.MediaFailed += (_, _) => (piece ?? done)?.TrySetResult();
            }
            var playing = piece = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            player.Source = MediaSource.CreateFromStream(new MemoryStream(audio).AsRandomAccessStream(), "audio/wav");
            player.Play();
            saying = pieces[i];
            await playing.Task;
            if (mine != turn) return null;
        }
        piece = null;
        return null;
    }

    public void Stop()
    {
        turn++;
        saying = null;
        if (player != null) player.Source = null;
        piece?.TrySetResult();
        piece = null;
        done?.TrySetResult();
    }
}

internal static class Chirp
{
    private static SoundPlayer? player;

    public static void Start(TalkMode mode)
    {
        if (mode == TalkMode.Silent) return;
        player = new SoundPlayer(new MemoryStream(Wav()));
        player.PlayLooping();
    }

    public static void Stop()
    {
        player?.Stop();
        player?.Dispose();
        player = null;
    }

    private static byte[] Wav(int rate = 22_050)
    {
        // Twenty quick blips: a pitch, and how far it slides while it sounds. 0 is a rest.
        (double Pitch, double Slide)[] blips =
            [(1568, 1), (2093, 1), (0, 1), (1047, 2), (2637, 1), (1760, 1), (0, 1), (3136, 0.5), (1319, 1), (1319, 1),
             (2349, 1), (0, 1), (880, 3), (2093, 1), (2794, 1), (1175, 1), (0, 1), (1976, 1.5), (2637, 1), (0, 1)];
        int step = rate * 7 / 100, sounding = rate * 5 / 100;
        var samples = new short[step * blips.Length];
        for (var index = 0; index < blips.Length; index++)
        {
            var (pitch, slide) = blips[index];
            var phase = 0.0;
            for (var i = 0; pitch > 0 && i < sounding; i++)
            {
                var progress = (double)i / sounding;
                phase += pitch * (1 + (slide - 1) * progress) / rate;
                var square = phase % 1 < 0.5 ? 1.0 : -1.0;   // 8-bit flavour
                samples[index * step + i] = (short)(square * Math.Min(1, Math.Min(progress * 20, (1 - progress) * 5)) * 0.05 * 32767);
            }
        }
        var data = new MemoryStream();
        using var writer = new BinaryWriter(data);
        writer.Write("RIFF"u8); writer.Write(36 + samples.Length * 2); writer.Write("WAVEfmt "u8);
        writer.Write(16); writer.Write((short)1); writer.Write((short)1);
        writer.Write(rate); writer.Write(rate * 2); writer.Write((short)2); writer.Write((short)16);
        writer.Write("data"u8); writer.Write(samples.Length * 2);
        foreach (var sample in samples) writer.Write(sample);
        writer.Flush();
        return data.ToArray();
    }
}
