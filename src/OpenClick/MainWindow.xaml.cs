using System;
using System.Windows.Threading;
using System.Collections.Generic;
using System.Globalization;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Media;
using System.Windows.Controls;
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
    private readonly List<FollowUp.Talk> talks = [];   // in memory only
    private Task listening = Task.CompletedTask;
    private DateTime talkStart;
    private readonly Voice voice = new();
    private readonly Follower follower = new();
    private readonly TourOverlay tour;
    private readonly DiagramWindow models;
    private bool mouseStops, asked;
    private readonly PowerGate power = new();
    private readonly OfflineOverlay offline;
    private readonly GuideWindow guide;
    private readonly Calendar calendar;
    private readonly Watcher watcher;
    // Kept in memory only: a task stopped partway, and the lesson last taught.
    private (string Task, List<string> Done)? interrupted;
    private string? lesson;
    private readonly Messages messages = new();
    private (DirectMessage Message, DateTime At)? wrongChat;   // waiting for the full name
    private string lastReply = "";
    private string lastAnswered = "";
    private (DateTime? When, DateTime At, bool Sticky)? pendingReminder;   // waiting for what to remind about
    private (MessageRequest Request, DateTime At)? pending;   // waiting for the words of a message

    public MainWindow()
    {
        InitializeComponent();
        ShowEarlier();
        Overlay.DarkTitleBar(this);
        // Small screens at high scaling can be shorter than the usual window.
        var area = SystemParameters.WorkArea;
        MinHeight = Math.Min(MinHeight, area.Height);
        Height = Math.Min(Height, area.Height);
        // A short window shrinks the mascot, then hides it and the chips; the activity list keeps the rest.
        SizeChanged += (_, e) =>
        {
            var height = e.NewSize.Height;
            var size = height >= 700 ? 150 : height >= 620 ? 110 : height >= 560 ? 80 : 0;
            Hero.Visibility = size == 0 ? Visibility.Collapsed : Visibility.Visible;
            Face.Width = Face.Height = size;
            Hero.Height = size + 20;
            Chips.Visibility = Wave.Visibility = height >= 640 ? Visibility.Visible : Visibility.Collapsed;
        };
        for (var i = 0; i < 13; i++)
            Wave.Children.Add(new System.Windows.Shapes.Rectangle { Width = 3, Height = 4, RadiusX = 1.5, RadiusY = 1.5, Margin = new(2, 0, 2, 0), Fill = (Brush)FindResource("Brand") });
        look.Tick += (_, _) => Look();
        look.Start();
        hud.Tapped += Tap;
        hud.Moved += HudMoved;
        StartDay();
        hud.ContextMenu = BarMenu();
        Loaded += (_, _) => Render();
        IsVisibleChanged += (_, _) => Later(Render);
        StateChanged += (_, _) => { Later(Render); GiveFocusBack(); };
        Face.Use(settings.Mascot3D);
        ShowMode();
        tour = new(voice);
        reminderClock.Tick += (_, _) => ClearReminder();
        StartPins();
        _ = Saved();   // an old unfinished task is deleted
        if (Settings.Unreadable) Note("Error: your settings file couldn't be read, so nothing will be saved over it. Close whatever has it open and restart.");
        ticker.Tick += (_, _) => Render();
        calendar = new(Remind);
        calendar.Alerts(Settings.Load().Alerts);
        watcher = new(Remind);
        guide = new(Follow, mark => tour.Show(new ScreenTour("", [mark]), settings.Talk, quiet: true), () => tour.Close(),
            line => _ = Speak(line, settings.Talk), topic => { if (running == null) _ = Run("Show me how to do this: " + topic); }, voice.Stop,
            () => settings.GuidePoints, on => { settings.GuidePoints = on; settings.Save(); });
        offline = new(line => _ = Speak(line, settings.Talk));
        models = new(line => _ = Speak(line, settings.Talk, force: true), voice.Stop, () => settings.DiagramBackground, chosen => { settings.DiagramBackground = chosen; settings.Save(); });
        foreach (var mode in Enum.GetValues<TalkMode>()) VoiceMode.Items.Add(mode);
        foreach (var mail in Enum.GetValues<MailProvider>()) MailApp.Items.Add(mail);
        foreach (var kind in Enum.GetValues<ProviderKind>()) Provider.Items.Add(kind);

        // Hooks call back inside Windows' input path, so only post work and return.
        hooks.EscapePressed += () => Later(() => { talk.End(); CameraShot.Close(); pendingReminder = null; askedTimer = null; _ = TalkEnd(false); pending = null; wrongChat = null; messages.Forget(); voice.Stop(); guide.Stop(); tour.Close(); power.Cancel(); DialogReader.Forget(); Drawings.Clear(); Stop("Stopped with Esc."); });
        hooks.MouseTaken += () => Later(() => { if (!mouseStops) return; if (steering != null) PauseTask("You moved the mouse, so I paused."); else Stop("You took the mouse, so I stopped."); });
        hooks.Acted += () => Later(guide.Acted);
        hooks.TalkStarted += () => Later(() => { speech.AutoStop = false; TalkStart(); });
        hooks.DictateStarted += () => Later(() => { speech.AutoStop = false; DictateStart(); });
        hooks.TalkEnded += () => Later(() => _ = TalkEnd(true));
        hooks.TalkCancelled += () => Later(() => _ = TalkEnd(false));
        speech.Heard += text => Later(() =>
        {
            // "Open Notepad and …": open it while you are still talking.
            if (running == null && !guarding && !dictating && talkStart != default && EarlyStart.App(text) is { } app && app != openedEarly)
            {
                openedEarly = app;
                _ = System.Threading.Tasks.Task.Run(() => Desktop.OpenEarly(app));
            }
            if (running != null || talkStart == default) return;
            hud.Say("“" + text + "”");
            if (!byButton) return;
            Hint.Text = "Listening… " + text;
            // Like the Mac's tap to talk: a pause after you speak sends it.
            quiet.Stop();
            // A visitor's message keeps the longer wait.
            quiet.Interval = TimeSpan.FromSeconds(guarding ? 2 : SpeechPause.BeforeSending(KeptType() + text));
            quiet.Start();
        });
        quiet.Tick += (_, _) => _ = TalkEnd(true);
        speech.Ended += () => Later(() => _ = TalkEnd(true));
        handsFree.Tick += (_, _) => Reconcile();
        SetUpGuard();
        ApplyVoices();
        ApplyOffline();
        ApplyHud();
        StartRemote();
        if (settings.HandsFree) SetHandsFree(true);
        if (!hooks.Ready) Note("Windows would not let OpenClick watch for Esc and the mouse, so it will not run tasks.");

        // Also once after upgrading to the step-by-step setup; everything saved is filled in.
        if (!settings.SetupDone || settings.SetupSeen < 2) RunSetup();
    }

    private void Later(Action action) => Dispatcher.BeginInvoke(action);

    protected override void OnClosing(CancelEventArgs e)
    {
        e.Cancel = true;   // stays in the tray
        Hide();
    }

    private FloatingMascot? mascot;
    private string? due;
    private DateTime? timerEnd;
    private int timerSeconds;
    private DateTime? askedTimer;   // waiting for how long
    private readonly DispatcherTimer ticker = new() { Interval = TimeSpan.FromMilliseconds(33) };
    private readonly DispatcherTimer reminderClock = new() { Interval = TimeSpan.FromSeconds(60) };

    /// A due reminder: said by this window's mascot, or in a bubble if the window is minimised or closed.
    private Task spokenReminder = Task.CompletedTask;

    private async void Remind(string text)
    {
        var dueAt = DateTime.Now;
        // Private: it waits until you are back.
        while (guarding) await Task.Delay(3000);
        // Not over the screen a task is working on.
        while (running != null) await Task.Delay(3000);
        // One held back (guarding, or a task running) still says when it was due.
        if (DateTime.Now - dueAt > TimeSpan.FromMinutes(1)) text += $" (due at {dueAt:h:mm tt})";
        due = (due == null ? "Hey Boss! " : due + "\n") + text;
        if (IsVisible && WindowState != WindowState.Minimized)
        {
            Setup.Visibility = Visibility.Collapsed;
            Home.Visibility = Visibility.Visible;
            Topmost = true;
        }
        Render();
        Face.Jump();
        mascot?.Jump();
        reminderClock.Stop();
        reminderClock.Interval = TimeSpan.FromSeconds(settings.ReminderSeconds);
        reminderClock.Start();
        if (settings.Talk == TalkMode.Silent) return;
        System.Media.SystemSounds.Exclamation.Play();
        await Task.Delay(800);
        // Reminders close together are read one after the other, never over each other.
        spokenReminder = spokenReminder.ContinueWith(_ => Speak("Hey Boss! " + text, TalkMode.Talkative), TaskScheduler.Default).Unwrap();
    }

    private void ReminderClicked(object sender, RoutedEventArgs e) => Acknowledge(false);

    private void ClearReminder()
    {
        reminderClock.Stop();
        due = null;
        Topmost = false;
        Render();
    }

    private void StartTimer(int seconds)
    {
        timerSeconds = seconds;
        timerEnd = DateTime.UtcNow.AddSeconds(seconds);
        Render();
    }

    /// The countdown and a due reminder sit under this window's mascot, or in the bubble while the window is away.
    private void Render()
    {
        var left = timerEnd - DateTime.UtcNow;
        if (left <= TimeSpan.Zero)
        {
            timerEnd = null;
            left = null;
            Remind($"Time's up! Your {Agenda.Length(timerSeconds)} timer is done.");
        }
        var clock = left is { } l ? Agenda.Clock(l) : null;
        var away = !IsVisible || WindowState == WindowState.Minimized;
        TimerText.Text = clock ?? "";
        TimerText.Visibility = clock == null ? Visibility.Collapsed : Visibility.Visible;
        var shown = due ?? PinText();
        Reminder.Text = shown ?? "";
        Reminder.Visibility = shown == null ? Visibility.Collapsed : Visibility.Visible;
        var words = string.Join("\n", new[] { shown, clock }.Where(t => t != null));
        var bubbled = away ? words : "";
        if (settings.Floating || bubbled.Length > 0)
        {
            if (mascot == null)
            {
                mascot = new FloatingMascot(settings.MascotX is { } x && settings.MascotY is { } y ? new System.Windows.Point(x, y) : null, settings.Mascot3D,
                    Tap, () => Acknowledge(false), at => { (settings.MascotX, settings.MascotY) = (at.X, at.Y); settings.Save(); });
                mascot.Show();
            }
            mascot.Say(bubbled);
        }
        else
        {
            mascot?.Close();
            mascot = null;
        }
        // Keeps drawing, and catches the window being minimised or brought back.
        ticker.IsEnabled = due != null || timerEnd != null;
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
        VoiceMode.SelectedItem = settings.Talk;
        Recent.IsChecked = settings.RememberRecent;
        MailApp.SelectedItem = settings.Mail;
        MailAccounts.Text = settings.MailAccounts;
        KeepLog.IsChecked = settings.KeepLog;
        PauseCalls.IsChecked = settings.PauseOnCalls;
        Alerts.IsChecked = settings.Alerts;
        ReminderStay.ItemsSource = new[] { 10, 20, 30, 60 };
        ReminderStay.SelectedItem = settings.ReminderSeconds;
        AskFirst.IsChecked = settings.AskFirst;
        SpeedChoice.ItemsSource = ActionSpeed.Names;
        SpeedChoice.SelectedItem = settings.Speed;
        PrivateApps.Text = settings.PrivateApps;
        PrivateTitles.Text = settings.PrivateTitles;
        AllowControl.IsChecked = settings.AllowControl;
        EyeBox.IsChecked = settings.EyeTracking;
        SyncLogin();
        SyncOffline();
        SyncHud();
        (settings.Mascot3D ? Mascot3DChoice : Mascot2DChoice).IsChecked = true;
        FloatingBox.IsChecked = settings.Floating;
        BarChoice.ItemsSource = Enum.GetValues<BarMode>().Select(b => b.Title()).ToArray();
        BarChoice.SelectedIndex = (int)settings.BarShows();
        FillExtras();
        Countdown.ItemsSource = new[] { 3, 5, 10, 15, 20, 30 };
        Countdown.SelectedItem = settings.Countdown;
        PointerChoice.ItemsSource = new[] { "sensitive", "standard", "assistive" };
        PointerChoice.SelectedItem = settings.Pointer;
        Fill();
        FillCare();
        step = null;
        StepTitle.Visibility = StepWelcome.Visibility = StepPrivacy.Visibility = StepMic.Visibility = StepVoice.Visibility = StepReady.Visibility = Visibility.Collapsed;
        NextButton.Content = "Save and continue";
        ShowPage(0);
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
        if (step is { } at) { NextStep(at); return; }
        ShowPage(0);   // any problem is shown there
        if (!SaveAI()) return;
        SaveRest();
    }

    /// The provider, key and model from the form; false, with the problem shown, if they will not do.
    private bool SaveAI()
    {
        var p = Chosen;
        var key = Key.Password.Trim();
        if (p.NeedsKey() && key.Length == 0 && settings.Key(p).Length == 0) { Problem.Text = "Paste your API key first."; return false; }
        if (p == ProviderKind.Custom && Providers.CustomEndpoint(CustomUrl.Text) == null)
        { Problem.Text = "The address must start with https:// (http:// only for localhost)."; return false; }
        if (Model.Text.Trim().Length == 0) { Problem.Text = "Type a model name."; return false; }

        // A custom key belongs to one server: a new address must not receive the old key.
        if (p == ProviderKind.Custom && CustomUrl.Text.Trim() != settings.CustomUrl) settings.Keys.Remove(p);
        settings.Provider = p;
        settings.Models[p] = Model.Text.Trim() == p.DefaultModel() ? "" : Model.Text.Trim();
        if (p == ProviderKind.Custom) settings.CustomUrl = CustomUrl.Text.Trim();
        if (key.Length > 0) settings.SetKey(p, key);
        settings.Save();   // quitting partway through setup must not lose the key
        Key.Password = "";
        return true;
    }

    private void SaveRest()
    {
        settings.SetupDone = true;
        settings.Talk = VoiceMode.SelectedItem is TalkMode mode ? mode : TalkMode.Normal;
        settings.RememberRecent = Recent.IsChecked == true;
        settings.PauseOnCalls = PauseCalls.IsChecked == true;
        settings.Mail = MailApp.SelectedItem as MailProvider? ?? MailProvider.Mail;
        settings.MailAccounts = MailAccounts.Text;
        settings.Alerts = Alerts.IsChecked == true;
        settings.ReminderSeconds = ReminderStay.SelectedItem as int? ?? 20;
        settings.Mascot3D = Mascot3DChoice.IsChecked == true;
        settings.Floating = FloatingBox.IsChecked == true;
        settings.BarChoice = (BarMode)Math.Max(0, BarChoice.SelectedIndex);
        Face.Use(settings.Mascot3D);
        mascot?.Close();
        mascot = null;
        settings.AskFirst = AskFirst.IsChecked == true;
        settings.Speed = SpeedChoice.SelectedItem as string ?? "balanced";
        settings.PrivateApps = PrivateApps.Text;
        settings.PrivateTitles = PrivateTitles.Text;
        settings.AllowControl = AllowControl.IsChecked == true;
        settings.Countdown = Countdown.SelectedItem as int? ?? 10;
        settings.Pointer = PointerChoice.SelectedItem as string ?? "standard";
        SaveExtras();
        settings.Save();
        ApplyVoices();
        ShowMode();
        Render();
        calendar.Alerts(settings.Alerts);
        Key.Password = "";
        ShowHome();
    }

    private void ForgetContactsClicked(object sender, RoutedEventArgs e) { Messages.ForgetNames(); messages.Forget(); }

    private int page;

    private void PageClicked(object sender, RoutedEventArgs e)
    {
        if (step is not { } at) ShowPage((page + 1) % 5);
        else if (at == 0) FinishSetup();
        else ShowStep(at == 1 ? 2 : at - 1);
    }

    private int? step;   // the first-run setup, while it is showing

    public void RunSetup()
    {
        ShowSettings();
        SetupHandsFree.IsChecked = settings.HandsFree;
        SetupFloating.IsChecked = settings.Floating;
        ShowStep(0);
    }

    private void RunSetupClicked(object sender, RoutedEventArgs e) => RunSetup();

    private void ShowStep(int next)
    {
        step = next;
        StepWelcome.Visibility = next == 0 ? Visibility.Visible : Visibility.Collapsed;
        PageAI.Visibility = next == 1 ? Visibility.Visible : Visibility.Collapsed;
        StepPrivacy.Visibility = next == 2 ? Visibility.Visible : Visibility.Collapsed;
        StepMic.Visibility = next == 3 ? Visibility.Visible : Visibility.Collapsed;
        StepVoice.Visibility = next == 4 ? Visibility.Visible : Visibility.Collapsed;
        StepReady.Visibility = next == 5 ? Visibility.Visible : Visibility.Collapsed;
        PageMore.Visibility = PageSafety.Visibility = PageCare.Visibility = PageExtras.Visibility = Visibility.Collapsed;
        NextButton.Content = next == 0 ? "Get started" : next == 2 ? "I understand" : next == 5 ? "Done" : "Continue";
        StepTitle.Visibility = next == 0 ? Visibility.Collapsed : Visibility.Visible;
        StepTitle.Text = $"Step {next} of 5";
        PageButton.Content = next == 0 ? "Skip setup" : next == 1 ? "Skip: add a key later" : "‹ Back";
        if (next == 3) _ = CheckMicrophone();
        if (next == 4)
        {
            // WPF binds to properties, so give it ones named like the tuple's.
            SpeechLanguage.ItemsSource = Speech.Languages().Select(l => Tuple.Create(l.Tag, l.Name)).ToList();
            SpeechLanguage.SelectedValue = settings.SpeechLanguage;
        }
    }

    private void LanguageChanged(object sender, SelectionChangedEventArgs e)
    {
        if (SpeechLanguage.SelectedValue is not string tag) return;
        speech.Language = settings.SpeechLanguage = tag;
        settings.Save();
    }

    private void SoundSettingsClicked(object sender, RoutedEventArgs e) =>
        Process.Start(new ProcessStartInfo("ms-settings:sound") { UseShellExecute = true });

    private void CheckMicClicked(object sender, RoutedEventArgs e) => _ = CheckMicrophone();

    private void MicSettingsClicked(object sender, RoutedEventArgs e) =>
        Process.Start(new ProcessStartInfo("ms-settings:privacy-microphone") { UseShellExecute = true });

    /// Listens for a few seconds and shows what arrived, so voice is proven to work before you rely on it.
    private async void TestVoiceClicked(object sender, RoutedEventArgs e)
    {
        TestVoice.IsEnabled = false;
        TestVoice.Content = "Listening… say something";
        using var test = new Speech { Language = settings.SpeechLanguage, Cloud = Transcriber(), AutoStop = false };
        test.Heard += text => Later(() => TestResult.Text = "Hearing: " + text);
        try
        {
            await test.Start();
            await Task.Delay(6000);
            var heard = await test.Stop();
            TestResult.Text = (heard.Length > 0 ? $"✓ It works. I heard: “{heard}”" : "✗ " + MicProblem.NothingHeard(test.Complaint))
                + "\n" + await test.Describe();
        }
        catch (Exception error) { TestResult.Text = MicProblem.Explain(await Speech.Microphones(), (uint)error.HResult, error.Message) + "\n" + await test.Describe(); }
        TestVoice.Content = "🎤 Test my voice";
        TestVoice.IsEnabled = true;
    }

    private async Task CheckMicrophone() =>
        SetupMic.Text = await Speech.Microphones() is 0 ? "No microphone found. Plug one in to talk." : "Microphone: ready when you are.";

    private void TestReplyClicked(object sender, RoutedEventArgs e) => _ = Speak("Hi, I'm Clicky. Ready when you are.", TalkMode.Normal, force: true);

    private void NextStep(int at)
    {
        if (at == 1 && !SaveAI()) return;
        if (at < 5) { ShowStep(at + 1); return; }
        FinishSetup();
    }

    private void FinishSetup()
    {
        step = null;
        StepTitle.Visibility = StepReady.Visibility = StepWelcome.Visibility = StepPrivacy.Visibility = StepMic.Visibility = StepVoice.Visibility = Visibility.Collapsed;
        NextButton.Content = "Save and continue";
        settings.SetupDone = true;
        settings.SetupSeen = 2;
        settings.HandsFree = SetupHandsFree.IsChecked == true;
        settings.Floating = SetupFloating.IsChecked == true;
        settings.Save();
        SetHandsFree(settings.HandsFree);
        ShowHome();
        Render();
    }

    private void ShowPage(int next)
    {
        page = next;
        PageAI.Visibility = page == 0 ? Visibility.Visible : Visibility.Collapsed;
        PageMore.Visibility = page == 1 ? Visibility.Visible : Visibility.Collapsed;
        PageSafety.Visibility = page == 2 ? Visibility.Visible : Visibility.Collapsed;
        PageCare.Visibility = page == 3 ? Visibility.Visible : Visibility.Collapsed;
        PageExtras.Visibility = page == 4 ? Visibility.Visible : Visibility.Collapsed;
        PageUsage.Visibility = page == 5 ? Visibility.Visible : Visibility.Collapsed;
        PageButton.Content = page == 0 ? "Voice, memory and speech ›" : page == 1 ? "Safety ›" : page == 2 ? "Wellbeing ›" : page == 3 ? "Computer use ›" : page == 5 ? "Cloud voices and phone ›" : "‹ Back to your AI";
        if (page == 3) ShowForm(false);
        if (page is 3 or 5) FillCare();
    }

    private static string? OwnModel(string task)
    {
        try { return Directory.Exists(Settings.ModelsFolder) ? ModelFile.Match(task, Directory.GetFiles(Settings.ModelsFolder)) : null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    private void SettingsClicked(object sender, RoutedEventArgs e) => ShowSettings();

    private void SpeechSettingsClicked(object sender, RoutedEventArgs e) =>
        Process.Start(new ProcessStartInfo("ms-settings:privacy-speech") { UseShellExecute = true });

    private void GoClicked(object sender, RoutedEventArgs e)
    {
        if (Setup.Visibility == Visibility.Visible) return;
        var typed = Command.Text.Trim();
        if (running != null && (steering == null || typed.Length == 0)) { Stop("Stopped."); return; }
        var task = Command.Text.Trim();
        if (task.Length == 0) return;
        Command.Clear();
        Trace("heard", task);
        _ = Run(task);
    }

    private const string SendGlyph = "\uE74A", StopGlyph = "\uE71A";
    private readonly DispatcherTimer look = new() { Interval = TimeSpan.FromMilliseconds(50) };
    private string phase = "Ready";

    /// The status pill, the mascot's mood, the rings and the waveform follow what is going on.
    private void Look()
    {
        var listens = talkStart != default;
        var busy = running != null;
        var (text, colour) = busy ? ("Working… Esc to stop", Colors.Orange)
            : listens ? ("Listening", Color.FromRgb(0xFF, 0x59, 0x80))
            : waking ? ("Listening for “Hey Click”", Colors.MediumPurple)
            : phase == "Finished" ? (phase, Colors.LimeGreen) : phase == "Stopped" ? (phase, Colors.Gold) : (phase, Colors.Gray);
        var mood = due != null ? "happy" : busy ? "working" : listens ? "listening" : phase == "Finished" ? "happy" : phase == "Stopped" ? "sad" : "idle";
        if (IsVisible && WindowState != WindowState.Minimized)
        {
            Status.Text = text;
            Dot.Fill = new SolidColorBrush(colour);
            Face.Mood = mood;
            mascot?.Update(mood, listens, busy);
        }
        var away = !guarding && (!IsVisible || WindowState == WindowState.Minimized);
        var bar = settings.BarShows();
        var idle = bar == BarMode.Auto && !listens && !talk.Awake ? null : listens ? "Listening…" : waking ? "Say “Hey Click”…" : settings.HandsFree ? "Paused · tap to resume" : "Tap to start listening";
        var showing = IsVisible && WindowState != WindowState.Minimized;
        hud.Update(away && bar != BarMode.Hidden && !tucked, idle, listens ? Color.FromRgb(0xFF, 0x59, 0x80) : busy ? Colors.Orange : Color.FromRgb(0xFF, 0x8C, 0x33), listens, busy, voice.Speaking, voice.SoFar,
            busy ? 1 : listens ? 0 : phase == "Finished" ? 3 : null, busy || phase == "Finished" ? hudAsk : null, FullScreenNow());
        if (settings.HideFromSharing && Environment.TickCount64 - sharedAt > 2000) { sharedAt = Environment.TickCount64; Overlay.Reapply(); }
        // Hidden or minimised: nothing here is seen, so none of it is animated.
        if (!showing) return;
        var t = Environment.TickCount64 / 1000.0;
        foreach (var (ring, offset) in new[] { (Ring1, 0.0), (Ring2, 0.5) })
        {
            var p = (t * .7 + offset) % 1;
            var size = Face.Width * (.8 + p * .6);
            ring.Width = ring.Height = size;
            ring.Opacity = busy || listens ? (1 - p) * .6 : 0;
        }
        Wave.Opacity = listens ? 1 : .25;
        for (var i = 0; i < Wave.Children.Count; i++)
            ((FrameworkElement)Wave.Children[i]).Height = listens ? 5 + Math.Abs(Math.Sin(t * 7 + i * .8)) * 12 : 4;
    }

    /// A click on the floating bar or mascot: stop what it is saying, or start and send what you say.
    private void Tap()
    {
        if (running != null) { Stop("Stopped."); return; }
        if (voice.Speaking) { voice.Stop(); return; }
        if (settings.HandsFree && !handsFree.IsEnabled) { SetHandsFree(true); return; }
        MicClicked(this, new RoutedEventArgs());
    }

    public bool Floating => settings.Floating;

    public void ToggleFloating()
    {
        settings.Floating = !settings.Floating;
        settings.Save();
        FloatingBox.IsChecked = settings.Floating;
        Render();
    }

    private void ShowMode()
    {
        SilentMode.IsChecked = settings.Talk == TalkMode.Silent;
        NormalMode.IsChecked = settings.Talk == TalkMode.Normal;
        TalkativeMode.IsChecked = settings.Talk == TalkMode.Talkative;
    }

    private void ModeClicked(object sender, RoutedEventArgs e)
    {
        settings.Talk = sender == SilentMode ? TalkMode.Silent : sender == TalkativeMode ? TalkMode.Talkative : TalkMode.Normal;
        settings.Save();
        if (settings.Talk == TalkMode.Silent) voice.Stop();
    }

    private void ChipClicked(object sender, RoutedEventArgs e) => _ = Run((string)((Button)sender).Content);

    private void CommandChanged(object sender, TextChangedEventArgs e) =>
        Placeholder.Visibility = Command.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;

    private void Note(string line)
    {
        var (icon, colour) = line.StartsWith("Task:") || line.StartsWith("You:") ? ("\uE77B", Color.FromRgb(0xFF, 0x8C, 0x33))
            : line.StartsWith("Step") ? ("\uE8B0", Color.FromRgb(0x4D, 0xA3, 0xFF))
            : line.StartsWith("Done") ? ("\uE73E", Color.FromRgb(0x4C, 0xD9, 0x64))
            : line.StartsWith("Error") ? ("\uE7BA", Color.FromRgb(0xFF, 0x6B, 0x6B))
            : ("\uE734", Color.FromRgb(0xFF, 0x59, 0x80));
        var row = new DockPanel { Margin = new(0, 0, 0, 8) };
        row.Children.Add(new Border
        {
            Width = 20, Height = 20, CornerRadius = new(10), Margin = new(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Top,
            Background = new SolidColorBrush(Color.FromArgb(0x30, colour.R, colour.G, colour.B)),
            Child = new TextBlock
            {
                Text = icon, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"), FontSize = 10,
                Foreground = new SolidColorBrush(colour), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            },
        });
        // Read-only boxes, so a line can still be selected and copied.
        Recorded(line);
        row.Children.Add(new TextBox { Text = line, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, FontSize = 12, Background = Brushes.Transparent, BorderThickness = new(0), Padding = new(0) });
        Log.Children.Add(row);
        if (Log.Children.Count > 200) Log.Children.RemoveAt(0);
        EmptyLog.Visibility = EarlierPanel.Visibility = Visibility.Collapsed;
        LogScroll.ScrollToEnd();
    }

    private async Task Quit()
    {
        Note("Goodbye, boss!");
        hud.Say("Goodbye, boss!", 4);
        // Never wait long on a voice: you asked it to go.
        await Task.WhenAny(Speak("Goodbye, boss!", settings.Talk), Task.Delay(4000));
        Application.Current.Shutdown();
    }

    private async Task Run(string task)
    {
        // "OK type …" goes in as it is, before anything in it can be taken for a request ("remind me", "every hour").
        if (!guarding && running == null && pending == null && messages.Checking == null && wrongChat == null && !power.IsWaiting(DateTime.Now)
            && Dictation.Begins(WakeWord.Strip(task)) && Dictation.Text(WakeWord.Strip(task), lastSaid) is { } typed)
        {
            Own(task);
            if (!new[] { "cancel", "never mind", "nevermind", "forget it" }.Contains(typed.ToLowerInvariant().Trim(' ', '.', ',', '!', '?'))) await TypeSaid(typed);
            return;
        }
        // Its own window, also while it works.
        if (!guarding && OwnWindowOrder.Parse(task) is { } order)
        {
            Own(task);
            var visible = IsVisible && WindowState != WindowState.Minimized;
            if (order == OwnWindow.Show) ShowHome();
            else if (visible) { var front = Native.GetForegroundWindow(); if (front != IntPtr.Zero && !Desktop.IsOwn(front)) previousFront = front; WindowState = WindowState.Minimized; }
            else Answer("I'm already tucked away.");
            return;
        }
        task = FastCommand.SplitGlued(task);   // every spoken, typed or phone command enters here
        if (!guarding && ScreenDrawing.IsClear(task)) { Drawings.Clear(); hud.Say("Cleared.", 2); return; }
        if (!guarding && running is { IsCancellationRequested: false }) { Steer(task); return; }
        // A task that was just stopped gets a moment to finish before the next one starts.
        for (var i = 0; i < 30 && running is { IsCancellationRequested: true }; i++) await System.Threading.Tasks.Task.Delay(100);
        if (running != null) return;
        task = WakeWord.Strip(task);
        // "Yes" to "Did you mean Garden Bench?" opens it.
        if (AppMatch.Accepted(task, lastAnswered) is { } opening) { task = opening; lastAnswered = ""; }
        // "What's my day like": the card again.
        if (!guarding && DayAhead.IsRequest(task)) { ShowDay(); return; }
        hudAsk = task;
        if (task.Length == 0) return;
        if (settings.EyeTracking && GazePhrase.Parse(task) is { } gaze) { Own(task); _ = LookAndAct(gaze); return; }
        // While guarding, nothing but "unlock" is obeyed.
        if (guarding) { if (GuardCommand.Parse(task) == GuardAsk.Stop) Unlock(); return; }
        if (GuardCommand.Parse(task) is GuardAsk.Start or GuardAsk.StartSilent) { Own(task); _ = StartGuard(GuardCommand.Parse(task) == GuardAsk.StartSilent); return; }
        if ((due != null || PinText() != null) && Agenda.Acknowledgement(task) is { } all) { Own(task); Acknowledge(all); return; }
        if (BarModes.Parse(task) is { } shows) { Own(task); SetBar(shows); Answer(shows.Reply()); return; }
        if (GuardCommand.Parse(task) == GuardAsk.Stop) { Own(task); Answer("Welcome back. I wasn't in Guard mode, so I have nothing to report."); return; }
        if (SelfQuit.Matches(task)) { await Quit(); return; }
        var corrected = Correction.Task(task, lastSaid);
        if (corrected == null && Dictation.Text(task, lastSaid) is { } words) { Own(task); power.Cancel(); pending = null; await TypeSaid(words); return; }
        lastSaid = corrected ?? task;
        if (CameraShot.IsOpen && Camera.IsClose(task)) { Own(task); CameraShot.Close(); Answer("Camera closed."); return; }
        // "Is this the right one?" about the open WhatsApp chat.
        if (messages.Checking is { } toCheck)
        {
            if (DirectMessage.IsYes(task)) { Own(task); Hide(); Answer(await messages.Send(lastReply, settings.AllowControl)); return; }
            messages.Forget();
            if (MessageRequest.IsCancel(task))
            {
                Own(task);
                if (task.Trim().StartsWith("no", StringComparison.OrdinalIgnoreCase) && !task.Contains("never", StringComparison.OrdinalIgnoreCase))
                {
                    wrongChat = (toCheck, DateTime.UtcNow);
                    Answer("Okay, nothing sent. Who should it go to? Say the full name.");
                }
                else Answer("Okay, I won't send anything.");
                return;
            }
        }
        if (wrongChat is { } wrong)
        {
            wrongChat = null;
            if (DateTime.UtcNow - wrong.At < TimeSpan.FromSeconds(90))
            {
                Own(task);
                if (MessageRequest.IsCancel(task)) Answer("Okay, I won't send anything.");
                else _ = Deliver(messages.Start(wrong.Message with { To = task.Trim().TrimEnd('.', '!', '?') }));
                return;
            }
        }
        // The words for a message asked for a moment ago.
        if (pending is { } ask)
        {
            pending = null;
            if (DateTime.UtcNow - ask.At < TimeSpan.FromSeconds(90))
            {
                if (MessageRequest.IsCancel(task)) { Own(task); Answer("Okay, I won't send anything."); return; }
                if (ask.Request.IsDirect) { Own(task); _ = Deliver(messages.Start(new DirectMessage(ask.Request.To, task))); return; }
                task = ask.Request.Task(task);
            }
        }
        // A dialog was just read out: the name of one of its buttons presses it.
        if (DialogReader.Answer(task) is { } done) { Own(task); Answer(done); return; }
        if (DialogChoice.IsAsking(task)) { Own(task); _ = ReadDialog(); return; }
        // A yes or no to "Should I shut down?" comes first. Only the user's own words reach here.
        if (power.IsWaiting(DateTime.UtcNow))
        {
            var answer = PowerGate.Read(task, power.Waiting);
            if (answer != PowerAnswer.Other)
            {
                voice.Stop();
                Note("You: " + task);
                if (answer == PowerAnswer.No) { power.Cancel(); Answer("Cancelled."); }
                else if (power.Confirm(DateTime.UtcNow) is { } waiting) _ = DoPower(waiting);
                return;
            }
        }
        if (guide.IsOpen && Tutorial.Command(task) is { } move) { Own(task); guide.Perform(move); return; }
        if (corrected != null) task = corrected;   // goes straight to the AI, past the fixed commands
        var done_ = new List<string>();
        string? note = null;
        if (lesson != null && Tutorial.IsLetMeTry(task)) { task = "Guide me: " + lesson; lesson = null; }
        else if (Tutorial.IsResume(task) && (interrupted ?? Saved()) is { } left)
        {
            (task, done_, interrupted) = (left.Task, left.Done, null);
            note = Tutorial.ResumeNote(done_);
        }
        else if (Tutorial.IsResume(task)) { Own(task); Answer("There's nothing to resume."); return; }
        var teaching = Tutorial.IsDemo(task);
        // A lesson or guide comes before every shortcut; so does a resumed task, or they would redo what is done.
        var messaging = MessageRequest.IsMessaging(task) || task.StartsWith("Find a chat in WhatsApp.");   // its words must not set off a camera, drawing or tour
        var mail = !teaching && !Tutorial.Matches(task) && EmailSettings.IsMailRequest(task);   // goes to the agent
        messaging |= mail;
        var whatsApp = !teaching && !Tutorial.Matches(task) && WhatsAppRequest.Matches(task);   // the agent, with WhatsApp in front
        messaging |= whatsApp;
        var email = new EmailSettings(settings.Mail, EmailSettings.ParseAccounts(settings.MailAccounts));
        var plain = corrected == null && !teaching && !messaging && !Tutorial.Matches(task) && note == null;
        // After a question, "ok" is an answer; otherwise there is nothing to do.
        if (Talk.IsAcknowledgment(task) && !asked) return;
        voice.Stop();
        guide.Stop();
        tour.Close();
        Note("Task: " + task);

        // Handled on this PC: no model, nothing sent.
        if (note == null && EmailSettings.ProviderChange(task) is { } chosen)
        {
            settings.Mail = chosen;
            settings.Save();
            Answer($"Okay, I'll use {chosen} for email.");
            return;
        }
        if (note == null && email.OpenRequest(task) is { } inbox) { OpenMail(EmailSettings.Inbox(inbox.Provider, inbox.Account)); return; }
        if (note == null && !mail && FileSend.Parse(task) is { } send) { Own(task); _ = SendFile(send); return; }
        if (note == null && !mail && DirectMessage.Parse(task) is { } direct) { Own(task); _ = Deliver(messages.Start(direct)); return; }
        if (corrected == null && note == null && !mail && MessageRequest.Parse(task) is { } message)
        {
            power.Cancel();
            pending = (message, DateTime.UtcNow);
            Answer(message.Question);
            return;
        }
        if (plain && ClockQuestion.Parse(task) is { } asked_) { Answer(ClockQuestion.Answer(asked_, DateTime.Now)); ShowHome(); return; }
        if (plain && Help.Matches(task)) { Answer(Help.Text, speak: false); ShowHome(); return; }
        if (plain && Wellbeing.Parse(task) is { } care) { Answer(watcher.Perform(care)); ShowHome(); return; }
        var item = plain ? Agenda.Parse(task, DateTime.Now) : null;
        if (pendingReminder is { } asking)
        {
            pendingReminder = null;
            if (item == null && plain && DateTime.UtcNow - asking.At < TimeSpan.FromSeconds(90))
            {
                if (MessageRequest.IsCancel(task)) { Answer("Okay, no reminder."); return; }
                item = Agenda.Answer(task, asking.When, DateTime.Now);
                if (asking.Sticky) item = item with { Kind = AgendaKind.Sticky };
            }
        }
        if (askedTimer is { } when)
        {
            askedTimer = null;
            if (item == null && plain && DateTime.UtcNow - when < TimeSpan.FromSeconds(90)
                && Agenda.Parse("set a timer for " + task, DateTime.Now) is { From: > 0 } length) item = length;
        }
        if (item?.Kind == AgendaKind.CancelTimer)
        {
            Answer(timerEnd == null ? "No timer is running." : "Timer cancelled.");
            timerEnd = null;
            Render();
            return;
        }
        if (item?.Kind == AgendaKind.Timer)
        {
            if (item.From is < 1 or > 86_400) { askedTimer = DateTime.UtcNow; Answer("For how long? Say, 2 minutes."); }
            else { StartTimer(item.From); Answer("Timer started."); }
            ShowHome();
            return;
        }
        if (item != null)
        {
            if (item.Kind == AgendaKind.AskWhat) pendingReminder = (item.When, DateTime.UtcNow, false);
            if (item.Kind == AgendaKind.AskSticky) { pendingReminder = (item.When, DateTime.UtcNow, true); Answer("What should I pin for you?"); ShowHome(); return; }
            if (item.Kind == AgendaKind.Sticky) { Answer(Pin(item)); ShowHome(); return; }
            _ = DoAgenda(item);
            return;
        }
        if (plain && UsageQuestion.Parse(task) is { } usage) { AnswerUsage(usage); return; }
        if (PcCommands.Parse(task) is { } system)
        {
            _ = RunSystem(system);
            return;
        }
        power.Cancel();   // anything else withdraws a waiting shut down
        // A stray "yes go ahead" with nothing asked: no screenshot, no AI.
        if (!asked && !FollowUp.IsAsking(talks.LastOrDefault(), DateTime.Now) && PowerGate.Read(task, null) == PowerAnswer.Yes)
        {
            Answer("I'm not waiting on anything. Tell me what to do.");
            return;
        }
        if (Talk.SwitchRequest(task) is { } mode)
        {
            settings.Talk = mode;
            ShowMode();
            settings.Save();
            Answer($"{mode} mode.");
            return;
        }
        // The user's own model is shown with a saved explanation; without one the AI writes it below, if there is a key.
        var own = plain && !Camera.Matches(task) ? OwnModel(task) : null;
        var library = new DiagramLibrary(Settings.ModelsFile);
        var saved = own != null ? library.Explanation(own) : plain && !Camera.Matches(task) ? library.Find(task) : null;
        if (own != null && saved == null && settings.Current.Provider.NeedsKey() && settings.Current.ApiKey.Length == 0)
            saved = new Diagram(System.Globalization.CultureInfo.CurrentCulture.TextInfo.ToTitleCase(Path.GetFileNameWithoutExtension(own)), "Your own 3D model.", []);
        if (saved != null)
        {
            models.Show(saved, model: own);
            Keep(task, $"I showed the saved 3D model of {saved.Title}. {saved.Summary}");
            Answer(saved.Summary);
            return;
        }
        var memory = Store.Read<Memory>(Settings.MemoryFile) ?? new();
        if (memory.Command(task) is { } said)
        {
            Store.Write(Settings.MemoryFile, memory);
            if (said == "I've forgotten everything.") { Unfinished.Clear(Settings.UnfinishedFile); interrupted = null; lesson = null; pending = null; watcher.Clear(); messages.Forget(); Messages.ForgetNames(); wrongChat = null; AppLog.Delete(Settings.LogFile); lastSaid = null; File.Delete(Settings.ModelsFile); talks.Clear(); }
            Answer(said);
            return;
        }

        if (!messaging && Camera.IsOpeningOnly(task))
        {
            try { await CameraShot.Open(CancellationToken.None); Answer("I can see you. Show me and ask, and say close the camera when you're done."); }
            catch (ApiException e) { Answer(e.Message); }
            return;
        }

        partly = [];
        if (plain && !Camera.Matches(task) && !Diagram.Matches(task) && !ScreenTour.Matches(task) && await RunInstant(task)) return;
        if (partly.Count > 0) (done_, note) = (partly, Tutorial.ResumeNote(partly));

        var current = settings.Current;
        if (current.Provider.NeedsKey() && current.ApiKey.Length == 0) { ShowSettings(); Problem.Text = "Add your AI provider key first."; return; }
        if (!hooks.Ready) { Note("Cannot run: Esc and mouse stopping are not available."); return; }

        if (whatsApp && note == null)
        {
            try { Process.Start(new ProcessStartInfo("whatsapp:") { UseShellExecute = true }); }
            catch (System.ComponentModel.Win32Exception) { Answer("I couldn't open WhatsApp."); return; }
        }

        CompactMemory(current);

        var cancel = running = new CancellationTokenSource();
        Note("Task: " + task);
        Go.Content = StopGlyph;
        keepOffDisk = Dictation.Text(task) != null;
        openedEarly = null;
        string reply;
        var speak = true;
        var acting = false;
        try
        {
            Hide();   // give focus back to the app you were in
            hud.Say("Working… press Esc to stop");
            await Task.Delay(350, cancel.Token);
            var client = new ModelClient(current) { Used = Count };
            void Progress(string line) => Later(() => { if (line.StartsWith("Step ")) { done_.Add(line); if (acting && !keepOffDisk) new Unfinished(task, done_, DateTime.Now).Save(Settings.UnfinishedFile); } Trace("did", line); Note(line); if (!cancel.IsCancellationRequested) hud.Say(line + "  ·  Esc to stop"); });
            Task<string> Send(string body) => client.Send(body, Progress, cancel.Token);
            var context = FollowUp.Note(talks, DateTime.Now);
            if (talks.Count > 0 && DateTime.Now - talks[^1].At < TimeSpan.FromMinutes(10) && settings.Talk == TalkMode.Talkative && FollowUp.Matches(task)) _ = Speak("I see, let me look.", settings.Talk);
            var facts = memory.Context(settings.RememberRecent);
            if (facts.Length > 0) facts = "\n\n" + facts;

            string[]? frames = null;
            if (!messaging && (Camera.Matches(task) || (CameraShot.IsOpen && Camera.IsAboutView(task))))
            {
                hud.Say("Taking a photo… press Esc to cancel");
                // A moment to get ready when the camera has only just opened.
                frames = await CameraShot.Take(Camera.WantsVideo(task) ? 4 : 1, CameraShot.IsOpen ? 0 : 3, cancel.Token);
                hud.Say("Looking… press Esc to stop");
            }
            var photo = frames?[0];

            if (photo != null && !Diagram.Matches(task))
            {
                var about = context.Length > 0 ? "\n\nJust talked about: " + context : "";
                reply = SpokenReply.ForUser(Protocol.ParseResponse(await Send(Camera.RequestBody(task + about + facts, frames!))).Text);
                cancel.Token.ThrowIfCancellationRequested();
                if (reply.Length == 0) throw new ApiException("I couldn't make out the photo. Please try again.");
                Keep(task, reply);   // the words are kept for follow-ups; the photo is not
            }
            else if (photo == null && Tutorial.Matches(task) && !Diagram.Matches(task))
            {
                Chirp.Start(settings.Talk);
                var text = Protocol.ParseResponse(await Send(Tutorial.RequestBody(task + facts))).Text;
                cancel.Token.ThrowIfCancellationRequested();
                var written = Tutorial.Parse(text) ?? throw new ApiException("I couldn't write that guide. Please try again.");
                reply = written.Title + "\n" + string.Join("\n", written.Steps.Select((s, i) => $"{i + 1}. {s.Title}"));
                Keep(task, reply);
                speak = false;   // the guide speaks each step
                Chirp.Stop();
                guide.Show(written);
            }
            else if (photo == null && plain && ScreenTour.Matches(task))
            {
                var shot = new Desktop().Look(1);
                var text = Protocol.ParseResponse(await Send(ScreenTour.RequestBody(task + (context.Length > 0 ? "\n\nJust talked about: " + context : "") + facts, shot.Base64Jpeg))).Text;
                cancel.Token.ThrowIfCancellationRequested();
                var marks = ScreenTour.Parse(text, shot.Scaling) ?? throw new ApiException("I couldn't work out what to mark. Please try again.");
                tour.Show(marks, settings.Talk);
                reply = marks.Summary;
                speak = false;   // each mark is spoken as it appears
            }
            else if (!teaching && !messaging && note == null && Diagram.Matches(task))
            {
                // A failure is reported, never handed to the screen agent, which would search the web instead.
                Chirp.Start(settings.Talk);
                var image = photo ?? (Diagram.NeedsScreen(task) ? new Desktop().Capture().Base64Jpeg : null);
                var about = context.Length > 0 ? "\n\nJust talked about: " + context : "";
                var text = Protocol.ParseResponse(await Send(Diagram.RequestBody(task + about + facts, image))).Text;
                cancel.Token.ThrowIfCancellationRequested();
                var diagram = Diagram.Parse(text) ?? throw new ApiException("I couldn't turn that into a 3D model. Please try again.");
                models.Show(diagram, model: OwnModel(task));
                new DiagramLibrary(Settings.ModelsFile).Add(diagram, task);
                Keep(task, $"I drew a 3D model of {diagram.Title} with these parts: {string.Join(", ", diagram.Parts.Select(p => p.Name))}.");
                reply = diagram.Summary;
            }
            else
            {
                guide.Close();   // the screen agent must not work around it
                models.Close();   // it floats on top and would be in the way of clicks
                (interrupted, lesson, acting) = (null, teaching ? task : null, true);
                if (!keepOffDisk) new Unfinished(task, done_, DateTime.Now).Save(Settings.UnfinishedFile);
                var steer = steering = new Steering();
                StopWake();   // start again listening for "stop" and "wait"
                hooks.ResetMouse();
                mouseStops = true;
                hooks.Tolerance = SafetyRules.Tolerance(settings.Pointer) * VisualTreeHelper.GetDpi(this).DpiScaleX;
                var desktop = new Desktop { AllowControl = settings.AllowControl, Halted = () => steer.Paused != null };
                desktop.Pointer += clicked => Later(() => { if (running == cancel && !cancel.IsCancellationRequested) follower.Ride(clicked); });
                var agent = new Agent(desktop, (body, _) => Send(body), current.Model, Progress, talkative: settings.Talk == TalkMode.Talkative,
                    approve: settings.AskFirst && settings.AllowControl ? Approve : null,
                    teach: teaching ? Teach : null,
                    approveOpen: settings.AskFirst ? (open, stop) => open.Name == "open_url" && SafetyRules.MayLeak(open.Target, task + " " + steer.Said)
                        ? Ask($"Open {SafetyRules.Host(open.Target)} with details in the address?", stop) : System.Threading.Tasks.Task.FromResult(true) : null,
                    steering: steer);
                reply = await Task.Run(() => agent.Run(task + (note ?? "") + (mail ? "\n\n" + email.Prompt : "") + (whatsApp ? "\n\n" + WhatsAppRequest.Rules : "") + facts, context, cancel.Token), cancel.Token);
                Keep(task, reply);
                if (steer.Paused != null)   // waited too long: keep it for "resume"
                {
                    interrupted = (task, done_);
                    acting = false;
                }
            }
            if (settings.RememberRecent)
            {
                memory = Store.Read<Memory>(Settings.MemoryFile) ?? new();   // the daily summary may have changed it
                memory.Record(task, reply, UsageLog.Day(DateTime.Now));
                Store.Write(Settings.MemoryFile, memory);
            }
        }
        catch (OperationCanceledException)
        {
            reply = stopReason;
            speak = false;
            if (acting)
            {
                interrupted = (task, done_);
                reply += " Say or type “resume” to carry on.";
            }
        }
        catch (Exception e)
        {
            reply = e.Message;
            // A task that failed part way can be carried on, not started again.
            if (acting && !cancel.IsCancellationRequested && e is ApiException or System.Net.Http.HttpRequestException)
            {
                interrupted = (task, done_);
                reply += " Say or type “resume” to carry on.";
            }
        }
        if (acting && !cancel.IsCancellationRequested) Unfinished.Clear(Settings.UnfinishedFile);
        Chirp.Stop();
        follower.Hide();
        PauseCard.Close();
        mouseStops = false;
        if (steering != null) StopWake();
        steering = null;
        running = null;
        var stopped = cancel.IsCancellationRequested;
        cancel.Dispose();
        Go.Content = SendGlyph;
        phase = stopped ? "Stopped" : "Finished";
        Render();
        lastReply = reply;
        Answer(reply, speak);
    }

    /// One look at the screen for a guide that is following along. Nothing is clicked.
    private async Task<Progress?> Follow(string question, CancellationToken cancel)
    {
        var current = settings.Current;
        if (running != null || (current.Provider.NeedsKey() && current.ApiKey.Length == 0)) return null;
        tour.Close();
        var shot = new Desktop().Look(1);
        var client = new ModelClient(current) { Used = Count };
        var reply = await client.Send(Tutorial.FollowBody(question, shot.Base64Jpeg), _ => { }, cancel);
        return Tutorial.ReadProgress(Protocol.ParseResponse(reply).Text, shot.Scaling);
    }

    /// Says a lesson's step and circles its target, then waits until it has been heard or read.
    private Task Teach(string sentence, (int X, int Y)? at, CancellationToken cancel) => Dispatcher.InvokeAsync(async () =>
    {
        var line = sentence.Length == 0 ? "Now the next action." : sentence.Length > 300 ? sentence[..300] : sentence;
        if (at is { } p) tour.Show(new ScreenTour("", [new Mark(p.X - 24, p.Y - 24, 48, 48, "Showing you", line)]), settings.Talk, quiet: true);
        try
        {
            hud.Say(line + "  ·  Esc to stop");
            var speaking = Speak(line, settings.Talk);
            await Task.Delay(TimeSpan.FromSeconds(Math.Max(1.5, line.Split(' ').Length * 0.3)), cancel);
            await speaking.WaitAsync(cancel);
        }
        finally { tour.Close(); }
    }).Task.Unwrap();

    private async Task<bool> Approve(ComputerAction action, Scaling scaling, CancellationToken cancel)
    {
        if (Safety.Question(action, scaling) is not { } question) return true;
        if (!await Ask(question, cancel)) return false;
        // The screen may have changed while the card was up: the yes was for what was there.
        if (Safety.Question(action, scaling) == question) return true;
        Later(() => Note("Not done: the screen changed while waiting."));
        return false;
    }

    private async Task<bool> Ask(string question, CancellationToken cancel)
    {
        return await Dispatcher.InvokeAsync(async () =>
        {
            Note(question);
            _ = Speak(question, settings.Talk);
            // Reaching for the card is not taking over; Esc still stops.
            Native.GetCursorPos(out var before);
            mouseStops = false;
            try
            {
                var yes = await Safety.Approve(question, Math.Clamp(settings.Countdown, 3, 30), cancel);
                Note(yes ? "Approved." : "Not approved.");
                Native.SetCursorPos(before.X, before.Y);
                await Task.Delay(150, cancel);
                return yes;
            }
            finally { hooks.ResetMouse(); mouseStops = true; }
        }).Task.Unwrap();
    }

    private async Task RunSystem(SystemCommand command)
    {
        if (!command.NeedsConfirmation())
        {
            power.Cancel();
            await DoSystem(command);
            return;
        }
        power.Ask(command, DateTime.UtcNow);
        var what = command == SystemCommand.ShutDown ? "shut down" : command == SystemCommand.Restart ? "restart" : "sign you out";
        // Spoken aloud, but never heard back: the microphone only opens on Right Ctrl, which stops speech first.
        Answer($"Should I {what}? You have thirty seconds to answer.");
        ShowHome();
    }

    private readonly object counting = new();

    private void Count(string model, string reply)
    {
        lock (counting)
        {
            try
            {
                var log = Store.Read<UsageLog>(Settings.UsageFile) ?? new();
                log.Add(reply, model, DateTime.Now);
                Store.Write(Settings.UsageFile, log);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // a lost count must not stop the task
        }
    }

    private void AnswerUsage(UsageQuestion question)
    {
        var reply = question.Answer(Store.Read<UsageLog>(Settings.UsageFile) ?? new(), settings.Current.Provider.ToString(),
            settings.Current.Model, DateTime.Now, CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek);
        Answer(reply, speak: false);
        _ = Speak(reply.Split('\n')[0], settings.Talk);
        ShowHome();
    }

    private async Task DoAgenda(Agenda item)
    {
        // A timed reminder is no use with alerts off.
        if (item.Kind is AgendaKind.Remind or AgendaKind.Event && item.When != null && !settings.Alerts)
        {
            settings.Alerts = true;
            settings.Save();
            calendar.Alerts(true);
        }
        try
        {
            var reply = await calendar.Perform(item);
            if (item.Kind == AgendaKind.Reminders && pins.Count > 0) reply += " Sticky: " + string.Join(", ", pins.Select(p => p.Title)) + ".";
            Answer(reply);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Answer("I couldn't save that: " + e.Message); }
        ShowHome();
    }

    private async Task SendFile(FileSend send)
    {
        if (await Messages.Newest(send) is not { } file)
        {
            Answer($"I couldn't find that {send.Kind} in your Desktop, Documents, Downloads or Pictures.");
            return;
        }
        await Deliver(messages.Start(new DirectMessage(send.To, ""), file));
    }

    private static (string Task, List<string> Done)? Saved() =>
        Unfinished.Load(Settings.UnfinishedFile, DateTime.Now) is { } saved ? (saved.Task, saved.Done) : null;

    private bool compacting;

    /// Once a day, on the first request: fold earlier days into a short summary. A failure just tries again later.
    private async void CompactMemory(ModelSettings current)
    {
        var today = UsageLog.Day(DateTime.Now);
        if (compacting || !settings.RememberRecent || Store.Read<Memory>(Settings.MemoryFile)?.ToCompact(today) is not { } history) return;
        compacting = true;
        try
        {
            var client = new ModelClient(current) { Used = Count };
            var notes = Protocol.ParseResponse(await client.Send(Memory.CompactRequest(history), _ => { }, CancellationToken.None)).Text;
            // Forgotten or switched off meanwhile: leave it alone.
            if (notes.Length > 0 && settings.RememberRecent && Store.Read<Memory>(Settings.MemoryFile) is { } memory && memory.ToCompact(today) == history)
            {
                memory.Compacted(notes, memory.Foldable(today));
                Store.Write(Settings.MemoryFile, memory);
            }
        }
        catch (Exception) { }
        finally { compacting = false; }
    }

    private Task Deliver(Messages.Outcome outcome)
    {
        if (outcome.Task is { } task && running == null) return Run(task);
        Answer(outcome.Say!);
        return Task.CompletedTask;
    }

    private Task Speak(string line, TalkMode mode, bool force = false, bool system = false)
    {
        Trace("said", line);
        return voice.Say(line, mode, force, system);
    }

    private void Trace(string kind, string text)
    {
        if (settings.KeepLog) AppLog.Write(Settings.LogFile, kind, text);
    }

    private void KeepLogClicked(object sender, RoutedEventArgs e)   // applies at once
    {
        settings.KeepLog = KeepLog.IsChecked == true;
        settings.Save();
    }

    private void ShowLogClicked(object sender, RoutedEventArgs e)
    {
        if (File.Exists(Settings.LogFile)) Process.Start("explorer.exe", $"/select,\"{Settings.LogFile}\"");
        else Problem.Text = LogNote.Text = "There is no log yet.";
    }

    private void DeleteLogClicked(object sender, RoutedEventArgs e)
    {
        AppLog.Delete(Settings.LogFile);
        LogNote.Text = "Log deleted.";
    }

    private void OpenMail(string? url)
    {
        try
        {
            Process.Start(new ProcessStartInfo(url ?? "outlookmail:") { UseShellExecute = true });
            Answer("Opening your email.");
        }
        catch (System.ComponentModel.Win32Exception) { Answer("I couldn't open your mail app."); }
        ShowHome();
    }

    private void Own(string said)
    {
        voice.Stop();
        Note("You: " + said);
    }

    private async Task ReadDialog() => Answer(await DialogReader.Ask() ?? "I don't see a dialog.");

    /// After a shut down, restart or sign out, an app may hold it up with a question: read it out and ask.
    private async Task DoPower(SystemCommand command)
    {
        await DoSystem(command);
        // ponytail: Windows may close OpenClick first; delaying that needs a session-ending handler.
        for (var i = 0; i < 5; i++)
        {
            await Task.Delay(3000);
            if (await DialogReader.Ask() is { } question) { Answer(question); return; }
        }
    }

    private async Task DoSystem(SystemCommand command)
    {
        try { Answer(await SystemControl.Run(command)); }
        catch (Exception e) { Answer("Windows would not do that: " + e.Message); }
    }

    private void Keep(string task, string reply) { talks.Add(new(task, reply, DateTime.Now)); if (talks.Count > 5) talks.RemoveAt(0); }

    private void Answer(string reply, bool speak = true)
    {
        Note(reply);
        lastAnswered = reply;
        hud.Say(reply, 8);
        if (speak) _ = Speak(reply, settings.Talk);
        asked = reply.TrimEnd().EndsWith('?');
        if (asked) ShowHome();   // it is asking you something
    }

    public bool IsSetUp => settings.SetupDone && settings.SetupSeen >= 2;

    /// The switches show what Windows really has, including a choice made in Windows Settings or Task Manager.
    private void SyncLogin()
    {
        LoginBox.IsChecked = SetupLogin.IsChecked = LoginItem.On;
        LoginNote.Text = LoginItem.Registered && LoginItem.Blocked ? "Windows has this turned off in Settings > Apps > Startup. Turn it on there." : "Starts in the tray when you sign in to Windows. Off by default.";
    }

    private void LoginClicked(object sender, RoutedEventArgs e) => ChangeLogin(LoginBox.IsChecked == true);
    private void SetupLoginClicked(object sender, RoutedEventArgs e) => ChangeLogin(SetupLogin.IsChecked == true);

    private void ChangeLogin(bool on)
    {
        try
        {
            if (on) LoginItem.Set(true);
            if (on && LoginItem.Blocked) LoginItem.OpenWindowsSettings();   // never override the user's choice there
            else if (!on) LoginItem.Set(false);
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or System.Security.SecurityException) { LoginNote.Text = "Windows would not allow that."; }
        SyncLogin();
    }

    private IEyeSource? gazeEye;
    private GazeModel? gazeModel;

    private async void EyeClicked(object sender, RoutedEventArgs e)
    {
        if (EyeBox.IsChecked != true) { settings.EyeTracking = false; settings.Save(); gazeEye?.Dispose(); gazeEye = null; return; }
        gazeEye = EyeSource.Create();
        if (gazeEye == null)
        {
            EyeBox.IsChecked = false;
            EyeNote.Text = "Needs a face-landmark model that isn't included in this version, so it can't be turned on yet.";
            return;
        }
        try
        {
            await gazeEye.Start();
            Hide();
            var samples = await GazeCalibration.Run(gazeEye, CancellationToken.None);
            var model = samples == null ? null : GazeModel.Learn(samples);
            if (model == null || model.Error > GazeModel.LargestError)
            {
                EyeBox.IsChecked = false;
                EyeNote.Text = samples == null ? "Calibration cancelled." : "I couldn't tell where you look well enough. Sit steady in good light and try again.";
                return;
            }
            gazeModel = model;
            Store.Write(Settings.GazeFile, model);
            settings.EyeTracking = true;
            settings.Save();
            EyeNote.Text = $"On. Typically off by about {model.Error:0} pixels.";
        }
        catch (Exception ex) { EyeBox.IsChecked = false; EyeNote.Text = "The camera could not start: " + ex.Message; }
        finally { gazeEye?.Dispose(); gazeEye = null; ShowSettings(); }
    }

    /// "Open this" / "click this": the camera was on since "Hey Click".
    private async Task LookAndAct(GazeCommand command)
    {
        try
        {
            gazeModel ??= Store.Read<GazeModel>(Settings.GazeFile);
            gazeEye ??= EyeSource.Create();
            if (gazeModel == null || gazeEye == null) { Answer("Eye tracking isn't set up. Turn it on in Settings."); return; }
            if (!settings.AllowControl) { Answer("Turn on mouse and keyboard control first."); return; }
            await gazeEye.Start();
            await Task.Delay(300);
            var spot = GazeModel.Median(gazeEye.Recent(1.5).Select(f => gazeModel.Point(f)).OfType<GazePoint>().ToList());
            if (gazeEye.Recent(1.5).Count < 3 || spot == null) { Answer("I can't see your eyes."); return; }
            var things = await Task.Run(() => Gaze.Near(spot.Value, gazeModel.Reach));
            if (GazeModel.Pick(spot.Value, things.Select(t => t.Frame).ToList(), gazeModel.Reach) is not { } index) { Answer("I couldn't find anything to press there."); return; }
            var thing = things[index];
            await GazeRing.Show(thing.Frame);
            // The same rules as any click: Send, Delete and Pay ask first.
            if (settings.AskFirst && SafetyRules.IsConsequential(thing.Name) && !await Ask($"Click “{(thing.Name.Length > 60 ? thing.Name[..60] : thing.Name)}”?", CancellationToken.None)) { Answer("Okay, not done."); return; }
            if (thing.Pressable && !(command == GazeCommand.Open && thing.InExplorer)) ((InvokePattern)thing.Element.GetCurrentPattern(InvokePattern.Pattern)).Invoke();
            else
            {
                Native.SetCursorPos((int)(thing.Frame.X + thing.Frame.Width / 2), (int)(thing.Frame.Y + thing.Frame.Height / 2));
                for (var i = 0; i < (command == GazeCommand.Open && thing.InExplorer ? 2 : 1); i++) { Desktop.Click(0x02, 0x04); await Task.Delay(60); }
            }
        }
        catch (Exception ex) when (ex is ElementNotAvailableException or InvalidOperationException or System.Runtime.InteropServices.COMException or ApiException)
        { Answer("I couldn't press that."); }
        finally { gazeEye?.Dispose(); gazeEye = null; }
    }

    private Steering? steering;   // set while a task works the screen
    private bool keepOffDisk;   // dictated words are never saved
    private string? openedEarly;

    /// What you say or type while a task runs.
    private void Steer(string said)
    {
        if (Safety.Decline is { } decline && SafetyRules.IsNo(said)) { decline(); return; }
        var control = Steering.Parse(said);
        if (control == TaskControl.Stop) { Stop("Stopped."); return; }
        if (steering == null || said.Trim().Length == 0) return;
        if (control == TaskControl.Pause) { PauseTask("Paused."); return; }
        if (control == TaskControl.Resume) { ResumeTask(); return; }
        if (Talk.IsAcknowledgment(said)) return;
        if (Dictation.Text(said) != null) { keepOffDisk = true; Unfinished.Clear(Settings.UnfinishedFile); }
        if (steering.Paused != null) { steering.ChangeAndResume(WakeWord.Strip(said)); ResumeTask(); }
        else steering.Change(WakeWord.Strip(said));
        Note("You added: " + (keepOffDisk ? "something to type" : said));
        hud.Say("Okay, changing that.", 3);
    }

    private void PauseTask(string why)
    {
        if (steering == null || steering.Paused != null) return;
        steering.Pause(why);
        follower.Hide();
        hud.Say(why, 5);
        PauseCard.Show(why, ResumeTask, () => Stop("Stopped."));
    }

    private void ResumeTask()
    {
        hooks.ResetMouse();
        steering?.Resume();
        PauseCard.Close();
    }

    private void Stop(string reason)
    {
        if (running == null || running.IsCancellationRequested) return;
        stopReason = reason;
        running.Cancel();
        hud.Say(reason, 5);
    }

    private readonly DispatcherTimer quiet = new() { Interval = TimeSpan.FromSeconds(2) };
    private bool byButton;
    private string? hint;   // the text under the box when not listening

    private string fixPage = "";

    /// A button that opens the very Windows setting that is stopping voice.
    private void OfferFix(uint error)
    {
        (fixPage, var label) = error == 0x80045509 ? ("ms-settings:privacy-speech", "Turn on voice: open Windows settings")
            : error == 0x80070005 ? ("ms-settings:privacy-microphone", "Allow the microphone: open Windows settings")
            : ("", "");
        VoiceFix.Content = label;
        VoiceFix.Visibility = fixPage.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (fixPage.Length > 0) ShowHome();
    }

    private void VoiceFixClicked(object sender, RoutedEventArgs e)
    {
        VoiceFix.Visibility = Visibility.Collapsed;
        Process.Start(new ProcessStartInfo(fixPage) { UseShellExecute = true });
        Hint.Text = "Switch it on there, come back and click 🎤 Talk.";
    }

    private async void MicClicked(object sender, RoutedEventArgs e)
    {
        if (talkStart != default) { await TalkEnd(true); return; }
        hint ??= Hint.Text;
        if (running != null && steering == null) { Hint.Text = "I'm busy. Press Esc to stop first."; return; }
        byButton = true;
        speech.AutoStop = true;
        VoiceFix.Visibility = Visibility.Collapsed;
        MicButton.Content = "■ Send";
        Hint.Text = "Listening… say it, then pause or click Send.";
        TalkStart();
        // Report a missing microphone now, not after you have spoken into nothing.
        try { await listening; }
        catch (Exception) { await TalkEnd(true); }
    }

    private void TalkStart()
    {
        if (talkStart != default || running != null && steering == null || (IsVisible && Setup.Visibility == Visibility.Visible)) return;
        if (guarding && !takingMessage) return;
        StopWake();
        voice.Stop();   // or the microphone would hear it
        if (!conversing) tucked = false;
        if (!conversing) tour.Close();   // a conversation must not close what you are looking at
        talkStart = DateTime.Now;
        hud.Say(KeptType().Length > 0 ? "Go ahead, I'll type it." : "Listening…");
        speech.Language = settings.SpeechLanguage;
        speech.Cloud = Transcriber();
        listening = speech.Start();
    }

    private async Task TalkEnd(bool use)
    {
        if (talkStart == default) return;
        var held = DateTime.Now - talkStart;
        talkStart = default;
        quiet.Stop();
        var hands = conversing;
        var dictated = dictating;
        dictating = false;
        conversing = byButton = false;
        MicButton.Content = "🎤 Talk";

        if (hint != null) Hint.Text = hint;
        hint ??= Hint.Text;
        try
        {
            ending = true;   // or a new recording would throw this one away
            string text;
            try
            {
                await listening;
                text = await speech.Stop(use && held >= TimeSpan.FromMilliseconds(400));
            }
            finally { ending = false; }
            if (!use || held < TimeSpan.FromMilliseconds(400)) { hud.Clear(); return; }
            if (guarding) { takingMessage = false; hud.Clear(); Visitor(text); return; }
            if (text.Length > 0) Trace("heard", text);   // on arrival, so nothing is dropped without a trace
            if (hands)
            {
                if (text.Length == 0) return;
                talk.Touch(DateTime.UtcNow);
                if (Conversation.IsMicOff(text)) { MicOff(); return; }
                if (Conversation.IsStop(text)) { Hush(); Answer("Okay, going quiet."); return; }
                text = Conversation.Command(text);
                if (text.Length == 0) return;
                // "OK type" and a pause for thought: the words come next, so wait for them instead of asking the AI what "type" means.
                text = KeptType() + text;
                typeKept = null;
                if (Dictation.IsBare(text)) { typeKept = ("type", DateTime.UtcNow); Hint.Text = "Go ahead, I'll type it."; return; }
            }
            if (text.Length == 0)
            {
                Hint.Text = speech.Problem ?? MicProblem.NothingHeard(speech.Complaint);
                Note("Error: " + Hint.Text + " " + await speech.Describe());
                hud.Say(Hint.Text, 4);
                return;
            }
            hud.Clear();   // whatever Run says replaces "Listening…"
            if (dictated) { await TypeDictation(text); return; }
            await Run(text);
        }
        catch (Exception e)
        {
            speech.Dispose();
            if (guarding) { takingMessage = false; return; }   // no settings or errors on a guarded screen
            var message = MicProblem.Explain(await Speech.Microphones(), (uint)e.HResult, e.Message);
            Hint.Text = message;
            Note(message);
            hud.Say(message, 8);
            OfferFix((uint)e.HResult);
        }
    }
}
