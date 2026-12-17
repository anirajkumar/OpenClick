// Calls to the chosen voice service. The key goes only to that service.
using System;
using System.IO;
using System.Net.Http;
using System.Threading.Tasks;
using OpenClick.Core;

namespace OpenClick;

internal static class Cloud
{
    private static readonly HttpClient Http = new(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(20) };

    private static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenClick", "voices");

    public static async Task<string> Transcribe(CloudVoiceProvider provider, byte[] wav, string language, string key)
    {
        using var request = CloudSpeech.Transcribe(provider, wav, language, key) ?? throw new ApiException($"Add your {provider} key in Settings.");
        return CloudSpeech.Transcript(System.Text.Encoding.UTF8.GetString(await Fetch(provider, request)));
    }

    /// The audio for a line, or null to use Windows' voice. The offline lines are kept on disk.
    public static async Task<byte[]?> Speak(CloudVoiceProvider provider, string text, string voice, string key)
    {
        var file = CloudSpeech.OfflineFile(provider, voice, text) is { } name ? Path.Combine(Folder, name) : null;
        if (file != null && File.Exists(file)) return await File.ReadAllBytesAsync(file);
        using var request = CloudSpeech.Speak(provider, text, voice, key, CloudSpeech.Language(text));
        if (request == null) return null;
        var audio = await Fetch(provider, request);
        if (file != null) { Directory.CreateDirectory(Folder); await File.WriteAllBytesAsync(file, audio); }
        return audio;
    }

    /// Fetches the offline lines while there is still a connection.
    public static async Task SaveOfflineLines(CloudVoiceProvider provider, string voice, string key)
    {
        try
        {
            foreach (var line in CloudSpeech.OfflineLines) await Speak(provider, line, voice, key);
        }
        catch (Exception e) when (e is ApiException or IOException or UnauthorizedAccessException) { }
    }

    private static async Task<byte[]> Fetch(CloudVoiceProvider provider, HttpRequestMessage request)
    {
        try
        {
            using var response = await Http.SendAsync(request);
            if (!response.IsSuccessStatusCode) throw new ApiException($"{provider} refused the request ({(int)response.StatusCode}). Check your key and credit.");
            return await response.Content.ReadAsByteArrayAsync();
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { throw new ApiException($"Could not reach {provider}."); }
    }
}
