// Optional Cartesia or ElevenLabs voices and transcription. Used only when picked in Settings with a key.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace OpenClick.Core;

public enum CloudVoiceProvider { Windows, Cartesia, ElevenLabs }

public static class CloudSpeech
{
    public static string DefaultVoice(CloudVoiceProvider p) =>
        p == CloudVoiceProvider.Cartesia ? "694f9389-aac1-45b6-b726-9d9369183238" : "21m00Tcm4TlvDq8ikWAM";

    public static readonly string[] OfflineLines = ["We're offline.", "We're back online.", "Sorry, we're offline.", "Wi-Fi is on.", "Wi-Fi is off.", "I couldn't change Wi-Fi."];

    public static string? OfflineFile(CloudVoiceProvider provider, string voice, string line) =>
        Array.IndexOf(OfflineLines, line) is var i and >= 0
            ? $"{provider}-{new string(voice.Where(c => char.IsLetterOrDigit(c) || c == '-').ToArray())}-{i}.audio" : null;

    /// Hindi or Telugu by their script, so the voice pronounces them; null is English.
    public static string? Language(string text) =>
        text.Any(c => c is >= '\u0C00' and <= '\u0C7F') ? "te" : text.Any(c => c is >= '\u0900' and <= '\u097F') ? "hi" : null;

    public static HttpRequestMessage? Speak(CloudVoiceProvider provider, string text, string voice, string key, string? language = null)
    {
        (voice, key) = (voice.Trim(), key.Trim());
        if (voice.Length == 0 || key.Length == 0 || provider == CloudVoiceProvider.Windows) return null;
        HttpRequestMessage request;
        JsonObject body;
        if (provider == CloudVoiceProvider.Cartesia)
        {
            request = new(HttpMethod.Post, "https://api.cartesia.ai/tts/bytes");
            request.Headers.Add("X-API-Key", key);
            request.Headers.Add("Cartesia-Version", "2026-08-14");
            body = new()
            {
                ["model_id"] = "sonic-3.6", ["transcript"] = text, ["voice"] = new JsonObject { ["id"] = voice },
                ["output_format"] = new JsonObject { ["container"] = "wav", ["encoding"] = "pcm_s16le", ["sample_rate"] = 44100 },
            };
            if (language != null) body["language"] = language;
        }
        else
        {
            // The voice ID is part of the address: nothing but letters and digits.
            if (!voice.All(char.IsAsciiLetterOrDigit)) return null;
            request = new(HttpMethod.Post, $"https://api.elevenlabs.io/v1/text-to-speech/{voice}?output_format=mp3_44100_64");
            request.Headers.Add("xi-api-key", key);
            body = new() { ["text"] = text, ["model_id"] = "eleven_flash_v2_5" };
        }
        request.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json");
        return request;
    }

    public static HttpRequestMessage? Transcribe(CloudVoiceProvider provider, byte[] wav, string language, string key)
    {
        key = key.Trim();
        if (key.Length == 0 || provider == CloudVoiceProvider.Windows) return null;
        var cartesia = provider == CloudVoiceProvider.Cartesia;
        var request = new HttpRequestMessage(HttpMethod.Post, cartesia ? "https://api.cartesia.ai/stt" : "https://api.elevenlabs.io/v1/speech-to-text");
        request.Headers.Add(cartesia ? "X-API-Key" : "xi-api-key", key);
        if (cartesia) request.Headers.Add("Cartesia-Version", "2026-08-14");
        var form = new MultipartFormDataContent();
        form.Add(new StringContent(cartesia ? "ink-whisper" : "scribe_v2"), cartesia ? "model" : "model_id");
        form.Add(new StringContent(language), cartesia ? "language" : "language_code");
        if (!cartesia) form.Add(new StringContent("false"), "tag_audio_events");
        var audio = new ByteArrayContent(wav);
        audio.Headers.ContentType = new MediaTypeHeaderValue("audio/wav");
        form.Add(audio, "file", "speech.wav");
        request.Content = form;
        return request;
    }

    public static string Transcript(string json)
    {
        try { return (JsonNode.Parse(json)?["text"]?.GetValue<string>() ?? "").Trim(); }
        catch (Exception e) when (e is JsonException or InvalidOperationException) { return ""; }
    }

    /// 16-bit mono WAV around raw samples.
    public static byte[] Wav(byte[] pcm, int rate)
    {
        var data = new MemoryStream();
        using var w = new BinaryWriter(data);
        w.Write("RIFF"u8); w.Write(36 + pcm.Length); w.Write("WAVEfmt "u8);
        w.Write(16); w.Write((short)1); w.Write((short)1);
        w.Write(rate); w.Write(rate * 2); w.Write((short)2); w.Write((short)16);
        w.Write("data"u8); w.Write(pcm.Length); w.Write(pcm);
        w.Flush();
        return data.ToArray();
    }

    /// How loud 16-bit samples are, 0 to 1.
    public static double Loudness(ReadOnlySpan<byte> pcm)
    {
        double sum = 0;
        for (var i = 0; i + 1 < pcm.Length; i += 2) { var s = BitConverter.ToInt16(pcm[i..]) / 32768.0; sum += s * s; }
        return pcm.Length < 2 ? 0 : Math.Sqrt(sum / (pcm.Length / 2));
    }
}
