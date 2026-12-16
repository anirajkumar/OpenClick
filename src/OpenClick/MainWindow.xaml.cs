using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow : Window
{
    private Settings settings = Settings.Load();
    private readonly Hud hud = new();
    private readonly InputHooks hooks = new();
    private readonly Speech speech = new();
    private CancellationTokenSource? running;
    private string stopReason = "Stopped.";
    private string earlier = "";
    private DateTime earlierAt;
    private Task listening = Task.CompletedTask;
    private DateTime talkStart;

    public MainWindow()
    {
        InitializeComponent();
        foreach (var kind in Enum.GetValues<ProviderKind>()) Provider.Items.Add(kind);
        SourceInitialized += (_, _) => Native.SetWindowDisplayAffinity(new WindowInteropHelper(this).Handle, 0x11);

        // Hooks call back inside Windows' input path, so only post work and return.
        hooks.EscapePressed += () => Later(() => Stop("Stopped with Esc."));
        hooks.MouseTaken += () => Later(() => Stop("You took the mouse, so I stopped."));
        hooks.TalkStarted += () => Later(TalkStart);
        hooks.TalkEnded += () => Later(() => _ = TalkEnd(true));
        hooks.TalkCancelled += () => Later(() => _ = TalkEnd(false));
        speech.Heard += text => Later(() => { if (running == null) hud.Say("Listening… " + text); });
        if (!hooks.Ready) Note("Windows would not let OpenClick watch for Esc and the mouse, so it will not run tasks.");

        if (!settings.SetupDone) ShowSettings();
    }

    private void Later(Action action) => Dispatcher.BeginInvoke(action);

    protected override void OnClosing(CancelEventArgs e)
    {
        e.Cancel = true;   // stays in the tray
        Hide();
    }

    public void ShowHome()
    {
        Setup.Visibility = Visibility.Collapsed;
        Home.Visibility = Visibility.Visible;
        Show();
        WindowState = WindowState.Normal;
        Activate();
        Command.Focus();
    }

    public void ShowSettings()
    {
        Stop("Stopped.");
        settings = Settings.Load();
        Provider.SelectedItem = settings.Provider;
        CustomUrl.Text = settings.CustomUrl;
        Fill();
        Home.Visibility = Visibility.Collapsed;
        Setup.Visibility = Visibility.Visible;
        Show();
        Activate();
    }

    private ProviderKind Chosen => Provider.SelectedItem is ProviderKind p ? p : ProviderKind.Claude;

    private void Fill()
    {
        var p = Chosen;
        CustomRow.Visibility = p == ProviderKind.Custom ? Visibility.Visible : Visibility.Collapsed;
        KeyLabel.Visibility = Key.Visibility = KeyNote.Visibility = p == ProviderKind.Ollama ? Visibility.Collapsed : Visibility.Visible;
        Key.Password = "";
        KeyNote.Text = settings.Keys.ContainsKey(p) ? "A key is saved. Leave empty to keep it."
            : p == ProviderKind.Custom ? "Leave empty if your server needs none." : "Paste your key. It is stored encrypted for your Windows user.";
        Model.Text = settings.Model(p);
        ModelNote.Text = p is ProviderKind.OpenRouter or ProviderKind.Custom ? "Type the model's name. It must understand pictures and tools."
            : p == ProviderKind.Claude ? "Claude is the best tested." : "Newer and less tested than Claude.";
        Privacy.Text = p == ProviderKind.Ollama
            ? "Your screen stays on your PC: Ollama runs here."
            : $"Screenshots, the front window's title and your request go to {(p == ProviderKind.Custom ? "your server" : p)}, only while a task runs.";
        Problem.Text = "";
    }

    private void ProviderChanged(object sender, SelectionChangedEventArgs e) => Fill();

    private void SaveClicked(object sender, RoutedEventArgs e)
    {
        var p = Chosen;
        var key = Key.Password.Trim();
        if (p.NeedsKey() && key.Length == 0 && settings.Key(p).Length == 0) { Problem.Text = "Paste your API key first."; return; }
        if (p == ProviderKind.Custom && Providers.CustomEndpoint(CustomUrl.Text) == null)
        { Problem.Text = "The address must start with https:// (http:// only for localhost)."; return; }
        if (Model.Text.Trim().Length == 0) { Problem.Text = "Type a model name."; return; }

        // A custom key belongs to one server: a new address must not receive the old key.
        if (p == ProviderKind.Custom && CustomUrl.Text.Trim() != settings.CustomUrl) settings.Keys.Remove(p);
        settings.Provider = p;
        settings.Models[p] = Model.Text.Trim() == p.DefaultModel() ? "" : Model.Text.Trim();
        if (p == ProviderKind.Custom) settings.CustomUrl = CustomUrl.Text.Trim();
        if (key.Length > 0) settings.SetKey(p, key);
        settings.SetupDone = true;
        settings.Save();
        Key.Password = "";
        ShowHome();
    }

    private void SettingsClicked(object sender, RoutedEventArgs e) => ShowSettings();

    private void SpeechSettingsClicked(object sender, RoutedEventArgs e) =>
        Process.Start(new ProcessStartInfo("ms-settings:privacy-speech") { UseShellExecute = true });

    private void GoClicked(object sender, RoutedEventArgs e)
    {
        if (Setup.Visibility == Visibility.Visible) return;
        var task = Command.Text.Trim();
        if (task.Length == 0) return;
        Command.Clear();
        _ = Run(task);
    }

    private void Note(string line)
    {
        Log.AppendText(line + Environment.NewLine);
        Log.ScrollToEnd();
    }

    private async Task Run(string task)
    {
        if (running != null) return;
        var current = settings.Current;
        if (current.Provider.NeedsKey() && current.ApiKey.Length == 0) { ShowSettings(); Problem.Text = "Add your AI provider key first."; return; }
        if (!hooks.Ready) { Note("Cannot run: Esc and mouse stopping are not available."); return; }

        var cancel = running = new CancellationTokenSource();
        Go.IsEnabled = false;
        Note("Task: " + task);
        string reply;
        try
        {
            Hide();   // give focus back to the app you were in
            hud.Say("Working… press Esc to stop");
            await Task.Delay(350, cancel.Token);
            hooks.ResetMouse();
            var client = new ModelClient(current);
            void Log_(string line) => Later(() => { Note(line); if (!cancel.IsCancellationRequested) hud.Say(line + "  ·  Esc to stop"); });
            var agent = new Agent(new Desktop(), (body, token) => client.Send(body, Log_, token), current.Model, Log_);
            var context = DateTime.Now - earlierAt < TimeSpan.FromMinutes(5) ? earlier : "";
            reply = await Task.Run(() => agent.Run(task, context, cancel.Token), cancel.Token);
            (earlier, earlierAt) = ($"I asked \"{task}\" and you replied \"{reply}\"", DateTime.Now);
        }
        catch (OperationCanceledException) { reply = stopReason; }
        catch (Exception e) { reply = e.Message; }
        running = null;
        cancel.Dispose();
        Go.IsEnabled = true;
        Note(reply);
        hud.Say(reply, 8);
        if (reply.TrimEnd().EndsWith('?')) ShowHome();   // it is asking you something
    }

    private void Stop(string reason)
    {
        if (running == null || running.IsCancellationRequested) return;
        stopReason = reason;
        running.Cancel();
        hud.Say(reason, 5);
    }

    private void TalkStart()
    {
        if (running != null || Setup.Visibility == Visibility.Visible) return;
        talkStart = DateTime.Now;
        hud.Say("Listening…");
        listening = speech.Start();
    }

    private async Task TalkEnd(bool use)
    {
        if (talkStart == default) return;
        var held = DateTime.Now - talkStart;
        talkStart = default;
        try
        {
            await listening;
            var text = await speech.Stop();
            if (!use || held < TimeSpan.FromMilliseconds(400)) { hud.Hide(); return; }
            if (text.Length == 0) { hud.Say("I didn't catch that. Hold Right Ctrl while you speak.", 4); return; }
            await Run(text);
        }
        catch (Exception e)
        {
            speech.Dispose();
            var off = (uint)e.HResult == 0x80045509;
            var message = off ? "Turn on Online speech recognition in Windows Settings (OpenClick Settings has a button)."
                              : "Speech did not work: " + e.Message;
            Note(message);
            hud.Say(message, 8);
        }
    }
}
