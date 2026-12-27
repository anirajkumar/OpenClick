// Instant commands, window arranging, typing and dictation: all on this PC, with no model.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using OpenClick.Core;
using Screen = System.Windows.Forms.Screen;

namespace OpenClick;

public partial class MainWindow
{
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr window, int how);
    [DllImport("user32.dll")] private static extern bool LockWorkStation();

    private static readonly string[] Browsers = ["chrome", "msedge", "firefox", "brave", "opera", "vivaldi"];
    private bool dictating;

    private static bool Ours(IntPtr window)
    {
        Native.GetWindowThreadProcessId(window, out var pid);
        return pid == Environment.ProcessId;
    }

    /// Keys and window moves belong to the app you were in, not to OpenClick.
    private async Task GiveBackFocus()
    {
        if (!Ours(Native.GetForegroundWindow())) return;
        Hide();
        await Task.Delay(300);
    }

    private (string Words, DateTime At)? typeKept;   // "type" heard alone: the message follows, within the quiet minute
    private string KeptType() => typeKept is { } k && DateTime.UtcNow - k.At < TimeSpan.FromSeconds(70) ? k.Words + " " : "";
    private string? lastSaid;   // for "type that"; never saved

    /// Plain typing into whatever has the focus: no Enter, and nothing goes to the model.
    private async Task TypeSaid(string words)
    {
        if (!settings.AllowControl) { Answer("To type for you, turn on mouse and keyboard control in Settings."); return; }
        try
        {
            await GiveBackFocus();
            await Desktop.TypeText(words.ReplaceLineEndings(" "), CancellationToken.None);
            Answer("Typed.", speak: false);
        }
        catch (ToolException e) { Answer(e.Message); }
    }

    /// True when the request was done here; false sends it on to the model.
    private async Task<bool> RunInstant(string task)
    {
        try
        {
            if (settings.AllowControl && InstantPlan.Parse(task) is { } steps) return await RunSteps(steps);
            if (WindowStep.Parse(task) is { } plan)
            {
                if (!settings.AllowControl) return false;
                await GiveBackFocus();
                foreach (var step in plan) await Place(step);
                Answer("Done.");
                return true;
            }
            if (FastCommand.Sequence(task) is not { } commands) return false;
            if (commands.Any(c => c.Kind is FastKind.Keys or FastKind.Minimize) && !settings.AllowControl) return false;
            var said = new List<string>();
            // These mean something else outside a browser: leave the whole request to the model, before doing any of it.
            if (commands.Any(c => c.Value is "ctrl+r" or "ctrl+d" or "ctrl+h" or "ctrl+shift+t" or "ctrl+shift+n"))
            {
                await GiveBackFocus();
                if (!Browsers.Contains(FrontProcess())) return false;
            }
            foreach (var command in commands) await Fast(command, said);
            Answer(said.Count > 0 ? string.Join(" ", said) : "Done.", speak: said.Count > 0);
            return true;
        }
        catch (AppQuestion q) { Answer(q.Message, speak: false); _ = Speak(q.Message, TalkMode.Normal); return true; }
        // No such app and the like: the model may still know what was meant.
        catch (Exception e) when (e is ToolException or System.ComponentModel.Win32Exception) { Note(e.Message); return false; }
    }

    private async Task Fast(FastCommand command, List<string> said)
    {
        if (command.Kind is FastKind.Keys or FastKind.Minimize) await GiveBackFocus();
        switch (command.Kind)
        {
            case FastKind.Keys:
                for (var i = 0; i < command.Times; i++) { Desktop.PressCombo(command.Value); await Task.Delay(120); }
                break;
            case FastKind.Minimize: ShowWindow(Native.GetForegroundWindow(), 6); break;
            case FastKind.Lock: LockWorkStation(); break;
            default:
                var name = command.Kind == FastKind.OpenApp ? "open_app" : command.Kind == FastKind.QuitApp ? "quit_app" : "open_url";
                said.Add(await new Desktop().Perform(new SystemAction(name, command.Value, command.App), CancellationToken.None));
                break;
        }
        // Opening an app already waited until it was in front; a page gets time to appear.
        await Task.Delay(command.Kind switch { FastKind.OpenApp => 100, FastKind.OpenUrl => 450, _ => 150 });
    }

    /// What was done on this PC before the model had to take over.
    private List<string> partly = [];

    private async Task<bool> RunSteps(List<InstantStep> steps)
    {
        var done = new List<string>();
        try
        {
            foreach (var step in steps)
            {
                if (step.Command is { } command)
                {
                    var before = Native.GetForegroundWindow();
                    await Fast(command, []);
                    // A page opens in the browser: wait for it to come forward.
                    if (command.Kind == FastKind.OpenUrl)
                        for (var i = 0; i < 30 && Native.GetForegroundWindow() == before; i++) await Task.Delay(100);
                }
                else
                {
                    await GiveBackFocus();
                    var name = step.Click!;
                    if (!await Task.Run(() => Desktop.ClickNamed(name))) { partly = done; return false; }
                    await Task.Delay(300);
                }
                done.Add($"Step {done.Count + 1}: {(step.Click is { } c ? "click " + c : step.Command!.Kind + " " + step.Command.Value)}");
            }
        }
        catch (Exception e) when (e is ToolException or System.ComponentModel.Win32Exception) { partly = done; throw; }
        Answer("Done.", speak: false);
        return true;
    }

    private static string FrontProcess()
    {
        Native.GetWindowThreadProcessId(Native.GetForegroundWindow(), out var pid);
        try { return Process.GetProcessById((int)pid).ProcessName.ToLowerInvariant(); }
        catch (ArgumentException) { return ""; }
    }

    private static async Task Place(WindowStep step)
    {
        var before = Native.GetForegroundWindow();
        switch (step.Kind)
        {
            case PlaceKind.NewWindow: Desktop.PressCombo("ctrl+n"); break;
            case PlaceKind.Url: await new Desktop().Perform(new SystemAction("open_url", step.Target), CancellationToken.None); break;
            case PlaceKind.App: await new Desktop().Perform(new SystemAction("open_app", step.Target), CancellationToken.None); break;
            case PlaceKind.Folder:
                var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                var folder = step.Target switch
                {
                    "home" => home,
                    "desktop" => Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
                    "documents" => Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                    "pictures" => Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
                    "music" => Environment.GetFolderPath(Environment.SpecialFolder.MyMusic),
                    "videos" or "movies" => Environment.GetFolderPath(Environment.SpecialFolder.MyVideos),
                    _ => Path.Combine(home, "Downloads"),
                };
                Process.Start(new ProcessStartInfo(folder) { UseShellExecute = true });
                break;
        }
        // ponytail: a window that opens in an already-front app is placed after a fixed wait.
        if (step.Kind == PlaceKind.App && Desktop.InFront(step.Target)) await Task.Delay(100);
        else if (step.Kind != PlaceKind.Current)
        {
            for (var i = 0; i < 30 && Native.GetForegroundWindow() == before; i++) await Task.Delay(100);
            await Task.Delay(500);
        }
        if (step.Slot is not { } slot) return;
        var window = Native.GetForegroundWindow();
        if (window == IntPtr.Zero || Ours(window)) return;
        if (slot == Slot.Full) { ShowWindow(window, 3); return; }
        ShowWindow(window, 9);
        var area = Screen.FromHandle(window).WorkingArea;
        var (x, y, w, h) = WindowStep.Frame(slot, area.X, area.Y, area.Width, area.Height);
        Native.SetWindowPos(window, IntPtr.Zero, x, y, w, h, 0x0004);
        await Task.Delay(200);
    }

    /// Hold Shift and Right Ctrl: what you say is typed into whatever has the focus.
    private void DictateStart()
    {
        if (!settings.AllowControl || running != null) return;
        TalkStart();
        dictating = talkStart != default;
        if (dictating) hud.Say("Dictating…");
    }

    private async Task TypeDictation(string text)
    {
        hud.Clear();
        try
        {
            if (Ours(Native.GetForegroundWindow())) { Command.Text = text; return; }
            await Desktop.TypeText(text + " ", CancellationToken.None);
        }
        catch (ToolException e) { Note("Error: " + e.Message); }
    }
}
