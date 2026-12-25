// Guard mode: covers every screen while you are away, watches by camera, and tells you who came.
// Faces are found on this PC; only the alerts you set up leave it. It can always be escaped with Ctrl+Alt+Del.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using OpenClick.Core;
using Windows.Security.Credentials.UI;
using Screen = System.Windows.Forms.Screen;

namespace OpenClick;

public partial class MainWindow
{
    [DllImport("kernel32.dll")] private static extern uint SetThreadExecutionState(uint flags);

    private bool guarding, watching, silentGuard, takingMessage, looking;
    private readonly List<Window> covers = [];
    private readonly List<string> visitorWords = [];
    private readonly DispatcherTimer watch = new() { Interval = TimeSpan.FromSeconds(1) };
    private GuardCamera? eye;
    private Presence presence = new();
    private CancellationTokenSource? countdown;
    private TextBlock? coverLine;
    private readonly List<GuardGreeter> greeters = [];
    private int visitors, touches;
    private bool onPower, touchPending;
    private DateTime lastTouch, lastAlert;
    private CancellationTokenSource? alerting;
    private int sent, unsent;
    private Process? watchdog;

    private static string Photos => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenClick", "Guard");

    private void SetUpGuard()
    {
        watch.Tick += (_, _) => GuardTick();
        hooks.Touched += () => Later(Touch);
        // Signing in to Windows proves it is you, however the lock happened.
        SessionSwitchEventHandler signedIn = (_, e) => { if (e.Reason == SessionSwitchReason.SessionUnlock) Later(() => { if (guarding) Welcome(); }); };
        SystemEvents.SessionSwitch += signedIn;
        // A screen plugged in while guarding is covered too.
        EventHandler screens = (_, _) => Later(() => { if (watching) { Uncover(); Cover(); } });
        SystemEvents.DisplaySettingsChanged += screens;
        // After sleep the microphone is gone; listen again.
        PowerModeChangedEventHandler woke = (_, e) => { if (e.Mode == PowerModes.Resume) Later(() => { StopWake(); Reconcile(); }); };
        SystemEvents.PowerModeChanged += woke;
        Application.Current.Exit += (_, _) => SystemEvents.PowerModeChanged -= woke;
        Application.Current.Exit += (_, _) => SystemEvents.DisplaySettingsChanged -= screens;
        Application.Current.Exit += (_, _) => SystemEvents.SessionSwitch -= signedIn;
        ClearOldPhotos();
    }

    private async Task StartGuard(bool silent)
    {
        if (!hooks.Ready) { Answer("I can't watch the keyboard and mouse, so I'm not guarding."); return; }
        (guarding, silentGuard, visitors, touches, sent, unsent, lastAlert) = (true, silent, 0, 0, 0, 0, default);
        visitorWords.Clear();
        var cancel = countdown = new CancellationTokenSource();
        try
        {
            var camera = new GuardCamera();
            eye = camera;
            await camera.Open();
            if (cancel.IsCancellationRequested) { camera.Dispose(); return; }
            _ = GuardSay($"{(silent ? "Silent guard" : "Guard mode")} starts in ten seconds. {(AlertAddress == null ? "I'll keep photos; no alerts are set up." : "I'll email you alerts.")} To stop, say stop guarding.");
            var ring = new GuardCountdownWindow();
            try
            {
                ring.Show();
                for (var left = 10; left > 0; left--)
                {
                    ring.Count(left);
                    System.Media.SystemSounds.Asterisk.Play();
                    await Task.Delay(1000, cancel.Token);
                }
            }
            finally { ring.Close(); }
            Arm();
        }
        catch (OperationCanceledException) { }
        catch (Exception)
        {
            EndGuard();
            Answer("I can't use the camera, so I'm not guarding. Allow camera access for desktop apps in Windows Settings.");
        }
    }

    private void Arm()
    {
        voice.Stop();
        tour.Close();
        guide.Stop();
        CameraShot.Close();
        _ = TalkEnd(false);
        Hide();   // the settings page would stop a visitor's message being heard
        watching = hooks.Guarding = true;
        presence = new();
        lastTouch = default;
        onPower = OnPower();
        ClearOldPhotos();
        Cover();
        watchdog = Watchdog.Start(AlertAddress);
        SetThreadExecutionState(0x80000003);   // keep the PC and its screen awake
        watch.Start();
    }

    private void Uncover()
    {
        var was = watching;
        watching = false;   // or the covers refuse to close
        foreach (var window in covers) window.Close();
        covers.Clear();
        coverLine = null;
        greeters.Clear();
        watching = was;
    }

    private void Cover()
    {
        coverLine = null;
        foreach (var screen in Screen.AllScreens)
        {
            var panel = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
            if (!silentGuard)
            {
                var greeter = new GuardGreeter(GuardText.Greeting(OwnerName));
                greeters.Add(greeter);
                coverLine ??= greeter.Line;
                panel.Children.Add(greeter);
            }
            var unlock = new Button { Content = "Owner: unlock", Margin = new(0, 24, 0, 0), HorizontalAlignment = HorizontalAlignment.Center, Opacity = silentGuard ? 0.25 : 0.7 };
            unlock.Click += (_, _) => Unlock();
            panel.Children.Add(unlock);
            var window = new Window { WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false, Topmost = true, Title = "OpenClick Guard",
                Background = silentGuard ? Brushes.Black : new RadialGradientBrush(Color.FromRgb(36, 18, 46), Colors.Black),
                // Shrinks rather than cuts off on a small screen.
                Content = new Viewbox { StretchDirection = StretchDirection.DownOnly, Child = panel },
            };
            window.Closing += Stay;
            var bounds = screen.Bounds;
            // Physical pixels, so every screen is covered whatever its scaling.
            window.SourceInitialized += (s, _) => Native.SetWindowPos(new WindowInteropHelper((Window)s!).Handle, new IntPtr(-1), bounds.X, bounds.Y, bounds.Width, bounds.Height, 0x0040);
            covers.Add(window);
            window.Show();
            Native.SetWindowPos(new WindowInteropHelper(window).Handle, new IntPtr(-1), bounds.X, bounds.Y, bounds.Width, bounds.Height, 0x0040);
        }
        covers.FirstOrDefault()?.Activate();
    }

    private void Stay(object? sender, CancelEventArgs e) => e.Cancel = watching;

    private async Task GuardSay(string text)
    {
        if (coverLine != null) coverLine.Text = text;
        if (!silentGuard) await Speak(text, TalkMode.Talkative, force: true, system: true);   // visitors always hear the system voice
    }

    private async void GuardTick()
    {
        if (!watching) return;
        foreach (var greeter in greeters) greeter.Update(touches);
        _ = GuardListen();
        // Task Manager must be usable: step out of its way.
        var topmost = FrontProcess() != "taskmgr";
        foreach (var window in covers) if (window.Topmost != topmost) window.Topmost = topmost;
        // The charger is watched even while the sign-in box is open.
        var power = OnPower();
        if (onPower && !power) Intruder();
        onPower = power;
        if (hooks.Unlocking) return;
        if (looking || eye == null) return;
        looking = true;
        try
        {
            var face = await eye.SeesFace();
            if (watching && presence.Look(face, DateTime.UtcNow))
            {
                visitors++;
                if (silentGuard) Report("Someone is at your PC.", SavePhoto());
                else await Greet();
            }
        }
        catch (Exception) { }   // a missed look; touches are still noticed
        finally { looking = false; }
    }

    /// Listens for "Hey Click" while guarding, whatever the hands-free setting; that setting is not changed.
    private async Task GuardListen()
    {
        if (hooks.Unlocking || voice.Speaking) { StopWake(); return; }
        if (talkStart != default || ending || (waking && !wake.Ended)) return;
        waking = true;
        try { await wake.Start(heard => Later(() => _ = GuardWoken(heard)), GuardText.Returns); }
        catch (Exception) { }   // no speech on this PC: "Owner: unlock" still works
    }

    private async Task GuardWoken(string heard)
    {
        if (!waking || !watching || hooks.Unlocking) return;
        StopWake();
        Trace("heard", "(guarding) " + heard);   // only with the log switched on
        if (GuardCommand.IsReturn(heard)) { Unlock(); return; }
        if (Conversation.IsStop(heard) || Conversation.IsMicOff(heard)) return;
        if (!silentGuard) System.Media.SystemSounds.Asterisk.Play();
        await TakeWords();
    }

    private async Task TakeWords()
    {
        if (!watching || hooks.Unlocking || talkStart != default) return;
        takingMessage = byButton = speech.AutoStop = true;
        TalkStart();
        try { await listening; }
        catch (Exception) { await TalkEnd(false); takingMessage = false; }
    }

    private async Task Greet()
    {
        SavePhoto();
        await GuardSay(GuardText.Greeting(OwnerName));
        StopWake();
        await TakeWords();
    }

    private void Visitor(string said)
    {
        if (said.Length > 0) Trace("heard", "(guarding) " + said);
        if (GuardCommand.IsReturn(said)) { Unlock(); return; }
        if (!watching || silentGuard || !GuardText.IsMessage(said)) return;
        visitorWords.Add(said);
        _ = GuardSay("Thank you. I've noted that.");
        // Straight away, as a visitor may leave at once. Their words are only ever the text of the email.
        _ = SendAlert("A visitor left a message:\n\n" + said, SavePhoto(), "I've sent your message.");
    }

    /// A moment's grace: reaching for "Owner: unlock" is not an intruder.
    private async void Touch()
    {
        if (!watching || touchPending || hooks.Unlocking) return;
        touchPending = true;
        await Task.Delay(2000);
        touchPending = false;
        if (watching && !hooks.Unlocking) Intruder();
    }

    private void Intruder()
    {
        if ((DateTime.UtcNow - lastTouch).TotalSeconds < 20) return;
        lastTouch = DateTime.UtcNow;
        touches++;
        var photo = SavePhoto();
        if (!silentGuard) _ = GuardSay(GuardText.Warning(AlertAddress != null));
        Report("Someone touched your PC.", photo);
    }

    private static string OwnerName
    {
        get
        {
            var name = new System.Text.StringBuilder(256);
            var size = (uint)name.Capacity;
            // 3 = the display name; local accounts often have none.
            return GuardText.FirstName(Native.GetUserNameEx(3, name, ref size) ? name.ToString() : Environment.UserName);
        }
    }

    private string? AlertAddress => Outlook.Installed ? GuardText.Address(settings.GuardAlertTo) : null;

    /// Sent after a moment, so unlocking it yourself sends nothing; at most one a minute.
    private async void Report(string what, string? photo)
    {
        if (alerting != null || (DateTime.UtcNow - lastAlert).TotalSeconds < 60) return;
        var waiting = alerting = new CancellationTokenSource();
        try { await Task.Delay(10_000, waiting.Token); }
        catch (OperationCanceledException) { return; }
        alerting = null;
        lastAlert = DateTime.UtcNow;
        await SendAlert(what, photo, "I've let the owner know.");
    }

    /// Only a send that worked is announced.
    private async Task SendAlert(string body, string? photo, string told)
    {
        if (AlertAddress is not { } to) return;
        if (!await Task.Run(() => Outlook.Send(to, "OpenClick Guard", body, photo))) { unsent++; return; }
        sent++;
        if (watching && !silentGuard && !hooks.Unlocking && talkStart == default) await GuardSay(told);
    }

    private string? SavePhoto()
    {
        if (eye?.Last is not { } jpeg) return null;
        try
        {
            Directory.CreateDirectory(Photos);
            var file = Path.Combine(Photos, $"guard-{DateTime.Now:yyyy-MM-dd-HH.mm.ss}.jpg");
            File.WriteAllBytes(file, jpeg);
            return file;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    private static void ClearOldPhotos()
    {
        try
        {
            if (!Directory.Exists(Photos)) return;
            foreach (var file in Directory.GetFiles(Photos, "guard-*.jpg"))
                if (DateTime.Now - File.GetCreationTime(file) > TimeSpan.FromDays(3)) File.Delete(file);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    private static bool OnPower() => System.Windows.Forms.SystemInformation.PowerStatus.PowerLineStatus != System.Windows.Forms.PowerLineStatus.Offline;

    /// Windows Hello or PIN; without it, lock Windows and let signing in end the guard.
    private async void Unlock()
    {
        if (!guarding) return;
        if (!watching) { EndGuard(); Answer("Okay, not guarding."); return; }   // still counting down: you're right there
        if (hooks.Unlocking) return;
        hooks.Unlocking = true;
        _ = TalkEnd(false);
        voice.Stop();
        try
        {
            if (await UserConsentVerifier.CheckAvailabilityAsync() != UserConsentVerifierAvailability.Available) { LockWorkStation(); return; }
            var owner = new WindowInteropHelper(covers[0]).Handle;
            var asked = UserConsentVerifierInterop.RequestVerificationForWindowAsync(owner, "Stop guarding this PC").AsTask();
            // A sign-in box left open must not blind the guard.
            if (await Task.WhenAny(asked, Task.Delay(30_000)) == asked && await asked == UserConsentVerificationResult.Verified) { Welcome(); return; }
            lastTouch = default;
            Intruder();
        }
        catch (Exception) { LockWorkStation(); }
        finally { hooks.Unlocking = false; }
    }

    private void Welcome()
    {
        if (!watching) { EndGuard(); return; }
        var summary = GuardText.Summary(visitors, touches, visitorWords.Count, sent, unsent);
        var detail = string.Join("\n", visitorWords.Select(m => $"“{m}”"));
        if (visitors + touches > 0) detail += (detail.Length > 0 ? "\n" : "") + "Photos: " + Photos;
        if (unsent > 0) detail += (detail.Length > 0 ? "\n" : "") + "Check that classic Outlook is open and signed in.";
        EndGuard();
        Note(detail.Length > 0 ? summary + "\n" + detail : summary);
        ShowHome();
        _ = Speak(summary, settings.Talk);
    }

    private void EndGuard()
    {
        countdown?.Cancel();
        alerting?.Cancel();
        alerting = null;
        watch.Stop();
        StopWake();
        Watchdog.Dismiss(watchdog);
        watchdog = null;
        guarding = watching = takingMessage = hooks.Guarding = hooks.Unlocking = false;
        Uncover();
        eye?.Dispose();
        eye = null;
        SetThreadExecutionState(0x80000000);
    }
}
