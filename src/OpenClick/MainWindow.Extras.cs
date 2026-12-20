// Cloud voices, cloud transcription and the phone remote.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    private readonly PhoneRemote remote = new();
    private readonly List<string> recent = [];

    private static string VoiceKeyName(CloudVoiceProvider provider) => provider.ToString().ToLowerInvariant();

    private string VoiceIdFor(CloudVoiceProvider p) => settings.VoiceId.Length > 0 ? settings.VoiceId : CloudSpeech.DefaultVoice(p);

    private void ApplyVoices()
    {
        var provider = settings.VoiceProvider;
        var key = settings.Secret(VoiceKeyName(provider));
        if (provider == CloudVoiceProvider.Windows || key.Length == 0) { voice.Cloud = null; return; }
        var id = VoiceIdFor(provider);
        voice.Cloud = line => Cloud.Speak(provider, line, id, key);
        _ = Cloud.SaveOfflineLines(provider, id, key);
    }

    /// The chosen service; without a choice, the first one with a saved key.
    private CloudVoiceProvider InputProvider() => settings.InputService != CloudVoiceProvider.Windows ? settings.InputService
        : new[] { CloudVoiceProvider.Cartesia, CloudVoiceProvider.ElevenLabs, CloudVoiceProvider.OpenAI }
            .FirstOrDefault(p => settings.Secret(VoiceKeyName(p)).Length > 0, CloudVoiceProvider.Cartesia);

    /// Null when Windows should listen. A missing key is reported, not silently replaced by Windows.
    private Func<byte[], Task<string>>? Transcriber()
    {
        var language = settings.CloudLanguage;
        if (language.Length == 0) return null;
        var provider = InputProvider();
        var key = settings.Secret(VoiceKeyName(provider));
        return wav => Cloud.Transcribe(provider, wav, language, key);
    }

    private void InputChoiceChanged(object sender, SelectionChangedEventArgs e)
    {
        InputKey.Password = "";
        if (InputChoice.SelectedItem is CloudVoiceProvider provider)
            InputKeyNote.Text = settings.Secret(VoiceKeyName(provider)).Length > 0 ? "A key is saved. Leave empty to keep it." : "Paste your key. It is stored encrypted.";
    }

    private void FillExtras()
    {
        if (VoiceService.Items.Count == 0)
            foreach (var provider in Enum.GetValues<CloudVoiceProvider>()) VoiceService.Items.Add(provider);
        VoiceService.SelectedItem = settings.VoiceProvider;
        if (InputChoice.Items.Count == 0)
            foreach (var provider in Enum.GetValues<CloudVoiceProvider>().Where(p => p != CloudVoiceProvider.Windows)) InputChoice.Items.Add(provider);
        InputChoice.SelectedItem = InputProvider();
        VoiceIdBox.Text = settings.VoiceId;
        CloudInput.ItemsSource = new[]
        {
            Tuple.Create("", "Windows (stays with Microsoft)"), Tuple.Create("en", "English, by a cloud service"),
            Tuple.Create("hi", "Hindi, by a cloud service"), Tuple.Create("te", "Telugu, by a cloud service"),
        };
        CloudInput.SelectedValue = settings.CloudLanguage;
        AlertTo.Text = settings.GuardAlertTo;
        AlertNote.Text = Outlook.Installed ? "" : NoOutlook;
        AlertTest.IsEnabled = Outlook.Installed;
        RemoteBox.IsChecked = settings.Remote;
        SecureBox.IsChecked = settings.RemoteHttps;
        ScreenBox.IsChecked = settings.RemoteScreen;
        RemoteLink.Text = remote.Link ?? "";
        VoiceServiceChanged(this, null!);
        InputChoiceChanged(this, null!);
    }

    private void VoiceServiceChanged(object sender, SelectionChangedEventArgs e)
    {
        var provider = VoiceService.SelectedItem as CloudVoiceProvider? ?? CloudVoiceProvider.Windows;
        VoiceKey.IsEnabled = VoiceIdBox.IsEnabled = provider != CloudVoiceProvider.Windows;
        VoiceKey.Password = "";
        if (e != null) VoiceIdBox.Text = provider == settings.VoiceProvider ? settings.VoiceId : "";   // an ID belongs to one service
        VoiceKeyNote.Text = provider == CloudVoiceProvider.Windows ? "Pick a service to add its key."
            : settings.Secret(VoiceKeyName(provider)).Length > 0 ? "A key is saved. Leave empty to keep it." : "Paste your key. It is stored encrypted.";
    }

    private void SaveExtras()
    {
        var provider = VoiceService.SelectedItem as CloudVoiceProvider? ?? CloudVoiceProvider.Windows;
        settings.VoiceProvider = provider;
        settings.VoiceId = VoiceIdBox.Text.Trim();
        var key = VoiceKey.Password.Trim();
        if (provider != CloudVoiceProvider.Windows && key.Length > 0) settings.SetSecret(VoiceKeyName(provider), key);
        settings.GuardAlertTo = AlertTo.Text.Trim();
        settings.CloudLanguage = CloudInput.SelectedValue as string ?? "";
        settings.InputService = InputChoice.SelectedItem as CloudVoiceProvider? ?? CloudVoiceProvider.Windows;
        var inputKey = InputKey.Password.Trim();
        if (inputKey.Length > 0) settings.SetSecret(VoiceKeyName(settings.InputService), inputKey);
        InputKey.Password = "";
        VoiceKey.Password = "";
    }

    private const string NoOutlook = "Alerts can't be sent: classic desktop Outlook isn't installed (the new Outlook doesn't work for this).";

    private async void TestAlertClicked(object sender, RoutedEventArgs e)
    {
        if (GuardText.Address(AlertTo.Text) is not { } to) { AlertNote.Text = "Type one email address first."; return; }
        settings.GuardAlertTo = to;
        settings.Save();
        AlertTest.IsEnabled = false;
        AlertNote.Text = "Sending…";
        var sent = await Task.Run(() => Outlook.Send(to, "OpenClick test alert", "This is a test of Guard mode alerts.", null));
        AlertNote.Text = sent ? "Outlook accepted it. Check that it arrives." : "Not sent. Open classic Outlook, sign in, answer any prompt it shows, and try again.";
        AlertTest.IsEnabled = true;
    }

    private void Recorded(string line)
    {
        recent.Add(line.ReplaceLineEndings(" "));
        if (recent.Count > 12) recent.RemoveAt(0);
    }

    private void StartRemote()
    {
        remote.Handle = request => Dispatcher.InvokeAsync(() => FromPhone(request)).Task.Unwrap();
        if (settings.Remote) RestartRemote();
    }

    private void RestartRemote()
    {
        if (settings.Secret("remote").Length == 0)
        {
            settings.SetSecret("remote", Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant());
            settings.Save();
        }
        remote.Token = settings.Secret("remote");
        var problem = remote.Start(settings.RemoteHttps);
        RemoteLink.Text = problem ?? remote.Link;
        if (problem != null) Note("Error: " + problem);
    }

    private void RemoteChanged(object sender, RoutedEventArgs e)   // applies at once
    {
        settings.Remote = RemoteBox.IsChecked == true;
        settings.RemoteHttps = SecureBox.IsChecked == true;
        settings.RemoteScreen = ScreenBox.IsChecked == true;
        settings.Save();
        if (settings.Remote) RestartRemote();
        else { remote.Stop(); RemoteLink.Text = ""; }
    }

    private void CopyLinkClicked(object sender, RoutedEventArgs e)
    {
        if (remote.Link is { } link) Clipboard.SetText(link);
    }

    private void NewLinkClicked(object sender, RoutedEventArgs e)
    {
        settings.Secrets.Remove("remote");
        settings.Save();
        if (settings.Remote) RestartRemote();
    }

    private async Task<(string, string, byte[])> FromPhone(RemoteRequest request)
    {
        static (string, string, byte[]) Text(string text, string status = "200 OK") => (status, "text/plain; charset=utf-8", Encoding.UTF8.GetBytes(text));
        var body = Encoding.UTF8.GetString(request.Body).Trim();
        if (guarding) return Text("Guard mode is on. Unlock it on the PC.");
        switch (request.Method, request.Path)
        {
            case ("GET", "/status"):
                return Text((running != null ? "Working" : "Ready") + "\n" + string.Join("\n", recent));
            case ("GET", "/screen"):
                if (!settings.RemoteScreen) return Text("Turn on “Let the phone see my screen” in OpenClick's Settings on your PC.", "503 Service Unavailable");
                if (!settings.RemoteHttps) return Text("Turn on HTTPS in OpenClick's Settings on your PC.", "503 Service Unavailable");
                try { return ("200 OK", "image/jpeg", Convert.FromBase64String(new Desktop().Capture().Base64Jpeg)); }
                catch (ApiException e) { return Text(e.Message, "503 Service Unavailable"); }
            case ("POST", "/command"):
                if (body.Length > 0) _ = Run(body.Length > 1000 ? body[..1000] : body);
                return Text("Sent.");
            case ("POST", "/voice"):
                var hear = Transcriber();
                if (hear == null) return Text("Use your phone keyboard's microphone, or choose a cloud voice input on the PC.");
                try
                {
                    var heard = await hear(request.Body);
                    if (heard.Length > 0) Trace("heard", heard);
                    if (heard.Length > 0) _ = Run(heard.Length > 1000 ? heard[..1000] : heard);
                    return Text(heard.Length > 0 ? "Heard: " + heard : "I didn't catch that.");
                }
                catch (ApiException e) { return Text(e.Message, "503 Service Unavailable"); }
            case ("POST", "/mouse"):
                if (settings.AllowControl && PointerCommand.Parse(body) is { } point) Point(point);
                return Text("");
            case ("POST", "/stop"):
                var busy = running != null;
                Stop("Stopped from your phone.");
                voice.Stop();
                var listened = handsFree.IsEnabled;
                if (listened) SetHandsFree(false);
                return Text((busy ? "Stopped the task." : "No task was running.") + (listened ? " Your PC stopped listening." : ""));
            case ("POST", "/start"):
                if (settings.HandsFree) SetHandsFree(true);
                return Text(settings.HandsFree ? "Listening again. Say “Hey Click”." : "Ready. Hands-free is off, so type or tap the mic.");
            default:
                return Text("", "404 Not Found");
        }
    }

    /// The phone as a trackpad. Like the real mouse, it stops a running task.
    private void Point(PointerCommand command)
    {
        Stop("You took the mouse, so I stopped.");
        try
        {
            switch (command.Kind)
            {
                case 'm':
                    Native.GetCursorPos(out var now);
                    Native.SetCursorPos(now.X + command.X, now.Y + command.Y);
                    break;
                case 's': Desktop.Wheel(-command.Y); break;
                case 'r': Desktop.Click(0x08, 0x10); break;
                default:
                    for (var i = 0; i < (command.Kind == 'd' ? 2 : 1); i++) Desktop.Click(0x02, 0x04);
                    break;
            }
        }
        catch (ToolException e) { Note("Error: " + e.Message); }
    }
}
