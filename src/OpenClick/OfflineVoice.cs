// The offline voices (Supertonic 3): a helper process that reads sentences, the engine that talks to it, and the voice files.
using System;
using System.Linq;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
using OpenClick.Core;

namespace OpenClick;

/// OpenClick itself never loads the speech libraries: this runs in its own process (the same program, started with --voice),
/// so the model's memory really comes back when it quits, and a crash can't take the app down. It opens no connections.
///   in:  one JSON line per sentence: {"text": "...", "language": "en", "voice": 0}
///   out: a 4-byte length (little endian), then a WAV file. Length 0 means it could not.
internal static class VoiceHelper
{
    public const string Argument = "--voice";

    [DllImport("ucrtbase.dll")] private static extern int _dup(int fd);
    [DllImport("ucrtbase.dll")] private static extern int _dup2(int from, int to);
    [DllImport("ucrtbase.dll")] private static extern IntPtr _get_osfhandle(int fd);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern bool SetDllDirectory(string folder);

    public static string RunnerFolder => Path.Combine(AppContext.BaseDirectory, "runner");
    public static bool RunnerThere => File.Exists(Path.Combine(RunnerFolder, "sherpa-onnx-c-api.dll"));

    public static int Run(string folder)
    {
        try
        {
            SetDllDirectory(RunnerFolder);
            NativeLibrary.SetDllImportResolver(typeof(Sherpa).Assembly, (name, _, _) =>
                name == "sherpa-onnx-c-api" ? NativeLibrary.Load(Path.Combine(RunnerFolder, "sherpa-onnx-c-api.dll")) : IntPtr.Zero);
            // The libraries may print to standard output, which carries the sound: keep that pipe for ourselves.
            Stream output;
            var keep = _dup(1);
            if (keep >= 0 && _dup2(2, 1) == 0) output = new FileStream(new SafeFileHandle(_get_osfhandle(keep), true), FileAccess.Write, 1);
            else output = Console.OpenStandardOutput();
            var tts = Load(folder);
            if (tts == IntPtr.Zero) return 1;
            var input = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
            while (true)
            {
                var read = input.ReadLineAsync();
                if (!read.Wait(LocalVoiceRules.IdleSeconds * 1000)) return 0;   // idle: give the memory back
                if (read.Result is not { } line) return 0;                      // OpenClick has gone
                var sound = Speak(tts, line) ?? [];
                output.Write(BitConverter.GetBytes(sound.Length));
                output.Write(sound);
                output.Flush();
            }
        }
        catch (Exception) { return 1; }
    }

    private static IntPtr Load(string folder)
    {
        var strings = new List<IntPtr>();
        IntPtr Text(string text) { var p = Marshal.StringToCoTaskMemUTF8(text); strings.Add(p); return p; }
        IntPtr File(string name) => Text(Path.Combine(folder, name));
        try
        {
            var config = new SherpaTtsConfig();
            config.Model.Supertonic = new()
            {
                DurationPredictor = File("duration_predictor.int8.onnx"), TextEncoder = File("text_encoder.int8.onnx"),
                VectorEstimator = File("vector_estimator.int8.onnx"), Vocoder = File("vocoder.int8.onnx"),
                TtsJson = File("tts.json"), UnicodeIndexer = File("unicode_indexer.bin"), VoiceStyle = File("voice.bin"),
            };
            config.Model.NumThreads = LocalVoiceRules.Threads;
            config.Model.Provider = Text("cpu");
            config.MaxNumSentences = 1;
            return Sherpa.SherpaOnnxCreateOfflineTts(ref config);
        }
        finally { foreach (var p in strings) Marshal.FreeCoTaskMem(p); }
    }

    private static byte[]? Speak(IntPtr tts, string line)
    {
        var strings = new List<IntPtr>();
        try
        {
            using var request = JsonDocument.Parse(line);
            var text = request.RootElement.GetProperty("text").GetString() ?? "";
            var language = request.RootElement.GetProperty("language").GetString() ?? "en";
            var extra = Marshal.StringToCoTaskMemUTF8(JsonSerializer.Serialize(new { lang = language }));
            var words = Marshal.StringToCoTaskMemUTF8(text);
            strings.Add(extra); strings.Add(words);
            var config = new SherpaGenerationConfig
            {
                Sid = request.RootElement.GetProperty("voice").GetInt32(), Speed = (float)LocalVoiceRules.Speed,
                NumSteps = LocalVoiceRules.Steps, SilenceScale = 0.2f, Extra = extra,
            };
            var audio = Sherpa.SherpaOnnxOfflineTtsGenerateWithConfig(tts, words, ref config, IntPtr.Zero, IntPtr.Zero);
            if (audio == IntPtr.Zero) return null;
            try
            {
                var made = Marshal.PtrToStructure<SherpaAudio>(audio);
                if (made.N <= 0 || made.Samples == IntPtr.Zero) return null;
                var samples = new float[made.N];
                Marshal.Copy(made.Samples, samples, 0, made.N);
                return LocalVoiceRules.Wav(samples, made.SampleRate);
            }
            finally { Sherpa.SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio); }
        }
        catch (Exception) { return null; }
        finally { foreach (var p in strings) Marshal.FreeCoTaskMem(p); }
    }
}

/// Loads at the first spoken reply, off the UI thread; the helper frees itself after 5 idle minutes.
internal sealed class LocalVoiceEngine : IDisposable
{
    private Process? helper;
    private readonly SemaphoreSlim one = new(1, 1);
    private bool loaded;

    /// One sentence as a WAV, or null when it could not be done in time (the system voice then reads it).
    public async Task<byte[]?> Make(string text, string language, int voice)
    {
        await one.WaitAsync();
        try
        {
            if (helper is not { HasExited: false }) { helper?.Dispose(); helper = Start(); loaded = false; }
            if (helper == null) return null;
            await helper.StandardInput.WriteLineAsync(LocalVoiceRules.Request(text, language, voice));
            await helper.StandardInput.FlushAsync();
            // The first sentence also loads the model.
            using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(loaded ? LocalVoiceRules.SentenceSeconds : 25));
            var stream = helper.StandardOutput.BaseStream;
            var size = new byte[4];
            await ReadAll(stream, size, limit.Token);
            var length = BitConverter.ToInt32(size);
            if (length <= 0 || length > 50_000_000) { loaded = true; return null; }
            var wav = new byte[length];
            await ReadAll(stream, wav, limit.Token);
            loaded = true;
            return wav;
        }
        catch (Exception)
        {
            Quit();   // too slow, or it died: start fresh next time
            return null;
        }
        finally { one.Release(); }
    }

    private static async Task ReadAll(Stream stream, byte[] buffer, CancellationToken cancel)
    {
        for (var done = 0; done < buffer.Length;)
        {
            var count = await stream.ReadAsync(buffer.AsMemory(done), cancel);
            if (count == 0) throw new EndOfStreamException();
            done += count;
        }
    }

    private static Process? Start()
    {
        if (!VoiceHelper.RunnerThere || !LocalVoiceModel.IsReady) return null;
        return Process.Start(new ProcessStartInfo(Environment.ProcessPath!, $"{VoiceHelper.Argument} \"{LocalVoiceModel.Folder}\"")
        {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardInputEncoding = new UTF8Encoding(false),
        });
    }

    public void Quit()
    {
        try { if (helper is { HasExited: false }) helper.Kill(true); } catch (Exception) { }
        helper?.Dispose();
        helper = null;
    }

    public void Dispose() => Quit();
}

/// The voice files: downloaded once, when asked for in Settings, and checked before use.
internal static class LocalVoiceModel
{
    public static string Folder => Settings.VoiceFolder;
    public static bool IsReady => Directory.Exists(Folder) && LocalVoiceRules.Complete(Directory.GetFiles(Folder).Select(Path.GetFileName)!);

    /// Null when it worked; otherwise what went wrong, in plain words.
    public static async Task<string?> Download(IProgress<double> progress, CancellationToken cancel)
    {
        var home = Path.GetDirectoryName(Folder)!;
        Directory.CreateDirectory(home);
        // The archive and the unpacked files are both there for a moment.
        if (new DriveInfo(Path.GetPathRoot(home)!).AvailableFreeSpace < 500_000_000) return "Not enough space: the voices need about 500 MB free while they install.";
        var archive = Path.Combine(home, "supertonic-3.download");
        var fresh = Path.Combine(home, "supertonic-3-new");
        try
        {
            using (var http = new HttpClient { Timeout = TimeSpan.FromMinutes(30) })
            using (var response = await http.GetAsync(LocalVoiceRules.ModelUrl, HttpCompletionOption.ResponseHeadersRead, cancel))
            {
                if (!response.IsSuccessStatusCode) return "Couldn't download the voices. Check your connection and try again.";
                var total = response.Content.Headers.ContentLength ?? 0;
                await using var source = await response.Content.ReadAsStreamAsync(cancel);
                await using var file = File.Create(archive);
                var buffer = new byte[81920];
                long done = 0;
                for (int count; (count = await source.ReadAsync(buffer, cancel)) > 0;)
                {
                    await file.WriteAsync(buffer.AsMemory(0, count), cancel);
                    done += count;
                    if (total > 0) progress.Report((double)done / total);
                }
            }
            string hash;
            await using (var check = File.OpenRead(archive)) hash = Convert.ToHexString(await SHA256.HashDataAsync(check, cancel));
            if (!LocalVoiceRules.Matches(hash)) return "The download wasn't the file OpenClick expects, so it was thrown away. Try again.";
            if (Directory.Exists(fresh)) Directory.Delete(fresh, true);
            Directory.CreateDirectory(fresh);
            // tar.exe comes with Windows 10 and 11 and reads .tar.bz2.
            var tar = Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "tar.exe"), $"-xjf \"{archive}\" -C \"{fresh}\" --strip-components 1")
            { UseShellExecute = false, CreateNoWindow = true, RedirectStandardError = true })!;
            await tar.WaitForExitAsync(cancel);
            if (tar.ExitCode != 0 || !LocalVoiceRules.Complete(Directory.GetFiles(fresh).Select(Path.GetFileName)!)) return "Couldn't unpack the voices. Is the disk full?";
            if (Directory.Exists(Folder)) Directory.Delete(Folder, true);
            Directory.Move(fresh, Folder);
            return null;
        }
        catch (OperationCanceledException) { return "Cancelled."; }
        catch (HttpRequestException) { return "Couldn't download the voices. Check your connection and try again."; }
        catch (IOException) { return "Couldn't save the voices. Is the disk full?"; }
        finally
        {
            try { File.Delete(archive); if (Directory.Exists(fresh)) Directory.Delete(fresh, true); } catch (IOException) { }
        }
    }

    public static void Remove() { try { if (Directory.Exists(Folder)) Directory.Delete(Folder, true); } catch (IOException) { } }
}
