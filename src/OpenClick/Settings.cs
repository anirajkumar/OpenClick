// %APPDATA%\OpenClick\settings.json. API keys are encrypted with DPAPI for this Windows user only.
using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using OpenClick.Core;

namespace OpenClick;

internal sealed class Settings
{
    public ProviderKind Provider { get; set; } = ProviderKind.Claude;
    public Dictionary<ProviderKind, string> Models { get; set; } = [];
    public Dictionary<ProviderKind, string> Keys { get; set; } = [];
    public string CustomUrl { get; set; } = "";
    public bool SetupDone { get; set; }
    public int SetupSeen { get; set; }
    public TalkMode Talk { get; set; } = TalkMode.Normal;
    public bool RememberRecent { get; set; }
    public bool Alerts { get; set; }
    public bool HandsFree { get; set; }
    public string SpeechLanguage { get; set; } = "";
    public CloudVoiceProvider VoiceProvider { get; set; }
    public string VoiceId { get; set; } = "";
    /// Empty: Windows recognises your speech. Otherwise a language code sent to the cloud service.
    public CloudVoiceProvider InputService { get; set; }
    public string CloudLanguage { get; set; } = "";
    public Dictionary<string, string> Secrets { get; set; } = [];
    public string GuardAlertTo { get; set; } = "";
    public bool Remote { get; set; }
    public bool RemoteHttps { get; set; } = true;   // a new name, so everyone gets HTTPS once
    public bool RemoteScreen { get; set; }
    public bool Mascot3D { get; set; } = true;
    public bool Floating { get; set; }
    public double? MascotX { get; set; }
    public double? MascotY { get; set; }
    public bool Bar { get; set; } = true;   // older versions' on/off, read once
    public bool PauseOnCalls { get; set; } = true;
    public int ReminderSeconds { get; set; } = 20;
    public BarMode? BarChoice { get; set; }
    public BarMode BarShows() => BarChoice ?? (Bar ? BarMode.Always : BarMode.Hidden);
    public bool KeepLog { get; set; }
    public MailProvider Mail { get; set; }
    public string MailAccounts { get; set; } = "";
    public bool GuidePoints { get; set; } = true;
    public bool AskFirst { get; set; } = true;
    public bool EyeTracking { get; set; }
    public static string GazeFile => InFolder("gaze.json");
    /// The floating bar: its look, size, hidden parts and (for the two that float freely) where you put it.
    public string HudStyle { get; set; } = "aura";
    public bool HudBig { get; set; }
    public string HudHidden { get; set; } = "";
    public double? HudX { get; set; }
    public double? HudY { get; set; }
    /// Off: OpenClick shows in your own screenshots and recordings.
    public bool HideFromSharing { get; set; }
    /// The day the day-ahead card was last shown.
    public string DayShown { get; set; } = "";
    public static string VoiceFolder => InFolder("supertonic-3");
    /// "", "female" or "male": the system voice unless one is chosen.
    public string OfflineVoice { get; set; } = "";
    public bool OfflineAgreed { get; set; }
    public string PrivateApps { get; set; } = PrivacyRules.Usual;
    public string PrivateTitles { get; set; } = "";
    public string Speed { get; set; } = "balanced";

    /// Capturing and clicking read these.
    public void Apply() => (Desktop.HideApps, Desktop.HideTitles, Desktop.Speed) = (PrivacyRules.List(PrivateApps), PrivacyRules.List(PrivateTitles), Speed);
    public int Countdown { get; set; } = 10;
    public bool AllowControl { get; set; } = true;
    public string Pointer { get; set; } = "standard";

    private static string InFolder(string name) =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "OpenClick", name);

    private static string Path_ => InFolder("settings.json");
    public static string ChoicesFile => InFolder("whatsapp-choices.json");
    public static string LogFile => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenClick", "openclick.log");
    public static string UnfinishedFile => InFolder("unfinished.json");
    public static string CareFile => InFolder("wellbeing.json");
    public static string DayFile => InFolder("today.json");
    public static string AgendaFile => InFolder("agenda.json");
    public static string PinsFile => InFolder("pins.json");
    public static string UsageFile => InFolder("usage.json");
    public static string MemoryFile => InFolder("memory.json");
    public static string ModelsFile => InFolder("models.json");
    public static string ModelsFolder => InFolder("3D Models");
    public string DiagramBackground { get; set; } = "studio";

    /// Set when the file exists but can't be read: it is then never written over.
    [JsonIgnore]
    public static bool Unreadable { get; private set; }

    public static Settings Load()
    {
        Unreadable = false;
        try
        {
            var text = File.ReadAllText(Path_);
            var settings = JsonSerializer.Deserialize<Settings>(text) ?? new();
            // Versions up to 0.17.0 also wrote the key unprotected, under "Current": write the file again without it.
            if (text.Contains("\"Current\":")) settings.Save();
            settings.Apply();
            return settings;
        }
        catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException) { }
        catch (JsonException)
        {
            // Damaged: kept aside, not thrown away.
            try { File.Move(Path_, Path_ + ".damaged", overwrite: true); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Unreadable = true; }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Unreadable = true; }
        var fresh = new Settings();
        fresh.Apply();
        return fresh;
    }

    public void Save()
    {
        Apply();
        if (Unreadable) return;
        Directory.CreateDirectory(Path.GetDirectoryName(Path_)!);
        File.WriteAllText(Path_ + ".tmp", JsonSerializer.Serialize(this));
        File.Move(Path_ + ".tmp", Path_, overwrite: true);
    }

    public void SetKey(ProviderKind provider, string key) =>
        Keys[provider] = Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(key), null, DataProtectionScope.CurrentUser));

    public void SetSecret(string name, string value) =>
        Secrets[name] = Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(value), null, DataProtectionScope.CurrentUser));

    public string Secret(string name) => Secrets.TryGetValue(name, out var stored) ? Unprotect(stored) : "";

    public string Key(ProviderKind provider) => Keys.TryGetValue(provider, out var stored) ? Unprotect(stored) : "";

    private static string Unprotect(string stored)
    {
        try { return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(stored), null, DataProtectionScope.CurrentUser)); }
        catch (Exception e) when (e is CryptographicException or FormatException) { return ""; }
    }

    public string Model(ProviderKind provider) =>
        Models.TryGetValue(provider, out var model) && model.Length > 0 ? model : provider.DefaultModel();

    // Never saved: it holds the key unprotected.
    [JsonIgnore]
    public ModelSettings Current => new(Provider, Model(Provider), Key(Provider), CustomUrl);
}
