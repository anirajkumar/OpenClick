// Screen capture, mouse, keyboard and app launching.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using OpenClick.Core;
using Screen = System.Windows.Forms.Screen;

namespace OpenClick;

internal sealed class Desktop : IDesktop
{
    /// The agent moved (false) or clicked with (true) the pointer.
    public event Action<bool>? Pointer;

    /// Set from Settings: what is never captured or worked, and how fast the pointer goes.
    internal static List<string> HideApps = [], HideTitles = [];
    internal static string Speed = "balanced";

    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc each, IntPtr state);
    private delegate bool EnumProc(IntPtr window, IntPtr state);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out Edges value, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);
    [StructLayout(LayoutKind.Sequential)] private struct Edges { public int Left, Top, Right, Bottom; }

    /// The main screen first, then left to right.
    private static Screen[] Screens() => [.. Screen.AllScreens.OrderByDescending(s => s.Primary).ThenBy(s => s.Bounds.X)];

    /// The screen with the app in use.
    public Shot Capture()
    {
        var front = Native.GetForegroundWindow();
        Native.GetWindowThreadProcessId(front, out var pid);
        return Grab(front != IntPtr.Zero && pid != Environment.ProcessId ? Screen.FromHandle(front) : Screen.FromPoint(System.Windows.Forms.Cursor.Position));
    }

    public Shot Look(int number)
    {
        var all = Screens();
        return number >= 1 && number <= all.Length ? Grab(all[number - 1]) : throw new ToolException($"There is no screen {number}. There are {all.Length}.");
    }

    private static string ProcessName(uint pid)
    {
        try { return Process.GetProcessById((int)pid).ProcessName; } catch (ArgumentException) { return ""; }
    }

    private static string Title(IntPtr window)
    {
        var title = new StringBuilder(200);
        Native.GetWindowText(window, title, title.Capacity);
        return title.ToString();
    }

    /// Is a private window showing at this point?
    public static bool HidesPoint(int x, int y) => PrivacyRules.Covers(x, y, Windows());

    public static bool FrontIs(string process)
    {
        Native.GetWindowThreadProcessId(Native.GetForegroundWindow(), out var pid);
        return ProcessName(pid).Equals(process, StringComparison.OrdinalIgnoreCase);
    }

    /// Ours: UI Automation on our own windows from a worker thread waits for the UI thread, so it is never asked.
    public static bool IsOwn(IntPtr window)
    {
        Native.GetWindowThreadProcessId(window, out var pid);
        return pid == Environment.ProcessId;
    }

    /// Is another app filling the whole screen (a film, a presentation)? The taskbar, the desktop and we ourselves never count.
    public static bool FullScreenApp()
    {
        var window = Native.GetForegroundWindow();
        if (window == IntPtr.Zero || IsOwn(window)) return false;
        var name = new StringBuilder(64);
        Native.GetClassName(window, name, 64);
        if (name.ToString() is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd") return false;
        if (!Native.GetWindowRect(window, out var r)) return false;
        var b = Screen.FromHandle(window).Bounds;
        return FullScreen.Fills(new HudRect(b.X, b.Y, b.Width, b.Height), [new(new HudRect(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top), false)]);
    }

    public static bool IsOwnAt(double x, double y) => IsOwn(Native.GetAncestor(Native.WindowFromPoint(new Native.POINT { X = (int)x, Y = (int)y }), 2));

    private static bool Private(IntPtr window)
    {
        Native.GetWindowThreadProcessId(window, out var pid);
        return pid != Environment.ProcessId && PrivacyRules.IsPrivate(ProcessName(pid), Title(window), HideApps, HideTitles);
    }

    /// Front to back. Throws when they can't be listed, so that nothing is captured unchecked.
    private static List<SeenWindow> Windows()
    {
        var found = new List<SeenWindow>();
        if (HideApps.Count == 0 && HideTitles.Count == 0) return found;
        if (!EnumWindows((window, _) =>
        {
            if (!IsWindowVisible(window) || IsIconic(window)) return true;
            // Our own windows are left out of the picture; one must never count as covering a private app behind it.
            Native.GetWindowThreadProcessId(window, out var owner);
            if (owner == (uint)Environment.ProcessId) return true;
            if (DwmGetWindowAttribute(window, 14, out int cloaked, sizeof(int)) == 0 && cloaked != 0) return true;
            if (DwmGetWindowAttribute(window, 9, out Edges e, 16) != 0) return true;
            // Layered and click-through windows (overlays) don't hide what is behind them.
            var solid = ((long)Native.GetWindowLongPtr(window, -20) & 0x80020) == 0;
            found.Add(new(new Box(e.Left, e.Top, e.Right - e.Left, e.Bottom - e.Top), Private(window), solid));
            return true;
        }, IntPtr.Zero)) throw new ApiException("I couldn't check for private windows, so I didn't look at the screen.");
        return found;
    }

    private Shot Grab(Screen screen) => Overlay.ForAI(() => GrabNow(screen));

    private Shot GrabNow(Screen screen)
    {
        var bounds = screen.Bounds;
        var scaling = Scaling.For(bounds.Width, bounds.Height) with { OriginX = bounds.X, OriginY = bounds.Y };
        try
        {
            var before = Windows();
            using var full = new Bitmap(bounds.Width, bounds.Height);
            using (var g = Graphics.FromImage(full))
            {
                g.CopyFromScreen(bounds.Location, System.Drawing.Point.Empty, bounds.Size);
                // Black where a private window shows, before or after the picture was taken.
                foreach (var windows in new[] { before, Windows() })
                {
                    using var hidden = new Region(Rectangle.Empty);
                    foreach (var w in Enumerable.Reverse(windows))
                    {
                        var box = new Rectangle(w.Area.X - bounds.X, w.Area.Y - bounds.Y, w.Area.Width, w.Area.Height);
                        if (w.IsPrivate) { box.Inflate(2, 2); hidden.Union(box); }
                        else if (w.IsSolid) { box.Inflate(-12, -12); if (box.Width > 0 && box.Height > 0) hidden.Exclude(box); }
                    }
                    g.FillRegion(System.Drawing.Brushes.Black, hidden);
                }
            }
            using var small = new Bitmap(scaling.ImageWidth, scaling.ImageHeight);
            using (var g = Graphics.FromImage(small))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.DrawImage(full, 0, 0, small.Width, small.Height);
            }
            using var stream = new MemoryStream();
            using var quality = new EncoderParameters(1) { Param = { [0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 60L) } };
            small.Save(stream, ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid), quality);
            seen = bounds;
            return new(Convert.ToBase64String(stream.ToArray()), scaling);
        }
        catch (ExternalException) { throw new ApiException("Could not see the screen. Is the PC locked?"); }
    }

    private Rectangle seen;
    private byte[]? before;

    /// A tiny copy of the screen, only to tell whether it has changed. It is never kept or sent.
    private byte[]? Thumb()
    {
        if (seen.IsEmpty) return null;
        try
        {
            using var full = new Bitmap(seen.Width, seen.Height);
            using (var g = Graphics.FromImage(full)) Overlay.ForAI(() => { g.CopyFromScreen(seen.Location, System.Drawing.Point.Empty, seen.Size); return 0; });
            using var small = new Bitmap(full, 64, 36);
            var bytes = new byte[64 * 36];
            for (var i = 0; i < bytes.Length; i++) bytes[i] = (byte)(small.GetPixel(i % 64, i / 64).GetBrightness() * 255);
            return bytes;
        }
        catch (ExternalException) { return null; }
    }

    public async Task Settle(int leastMs, CancellationToken cancel)
    {
        if (leastMs <= 0 || before is not { } was) { await Task.Delay(leastMs, cancel); return; }
        var settle = new ScreenSettle(was);
        var clock = Stopwatch.StartNew();
        while (true)
        {
            await Task.Delay(40, cancel);
            if (Thumb() is not { } now) { await Task.Delay(leastMs, cancel); return; }
            if (settle.IsReady(now, clock.Elapsed.TotalSeconds, leastMs / 1000.0)) return;
        }
    }

    public void Draw(IReadOnlyList<ScreenDrawing> drawings) => System.Windows.Application.Current.Dispatcher.Invoke(() => Drawings.Show(drawings));

    public string Context()
    {
        var window = Native.GetForegroundWindow();
        var title = new StringBuilder(200);
        Native.GetWindowText(window, title, title.Capacity);
        Native.GetWindowThreadProcessId(window, out var pid);
        var name = "";
        try { name = Process.GetProcessById((int)pid).ProcessName; } catch (ArgumentException) { }
        var screens = Screens().Length;
        var more = screens > 1 ? $"; {screens} screens (look_at_screen shows another)" : "";
        if (Private(window)) return "Front app: (private)" + more;
        return $"Front app: {name}; window: {title}{more}";
    }

    // MARK: computer actions

    public bool AllowControl { get; init; } = true;
    /// True once you have paused it: a long move or typing stops partway.
    public Func<bool>? Halted { get; init; }

    private void CheckHalted()
    {
        if (Halted?.Invoke() == true) throw new ToolException("Not done: the user paused you partway.");
    }

    public async Task<string> Perform(ComputerAction action, Scaling scaling, CancellationToken cancel)
    {
        if (!AllowControl && action.Name is not ("screenshot" or "cursor_position" or "wait"))
            throw new ToolException("Mouse and keyboard control is off. The user can turn it on in Settings, under Safety.");
        (int X, int Y)? at = action.At is { } p ? scaling.ToScreen(p.X, p.Y) : null;
        Refuse(action, at, scaling);
        before = action.Name is "screenshot" or "wait" or "cursor_position" ? null : Thumb();
        switch (action.Name)
        {
            case "screenshot": break;
            case "cursor_position":
                Native.GetCursorPos(out var now);
                return $"Cursor at ({(now.X - scaling.OriginX) * scaling.ImageWidth / scaling.ScreenWidth}, {(now.Y - scaling.OriginY) * scaling.ImageHeight / scaling.ScreenHeight})";
            case "mouse_move": await Glide(at!.Value, cancel); break;
            case "left_click" or "double_click" or "triple_click" or "right_click" or "middle_click":
                if (at is { } target) { await Glide(target, cancel); await Task.Delay(ActionSpeed.Settle(Speed), cancel); }
                var (down, up) = action.Name switch { "right_click" => (0x08u, 0x10u), "middle_click" => (0x20u, 0x40u), _ => (0x02u, 0x04u) };
                var count = action.Name switch { "double_click" => 2, "triple_click" => 3, _ => 1 };
                Pointer?.Invoke(true);
                Overlay.StepAside();
                try { for (var i = 0; i < count; i++) { Mouse(down); Mouse(up); await Task.Delay(30, cancel); } }
                finally { Overlay.ComeBackSoon(); }
                break;
            case "left_click_drag":
                var from = scaling.ToScreen(action.From!.Value.X, action.From!.Value.Y);
                Move(from);
                Mouse(0x02);
                Pointer?.Invoke(true);
                try
                {
                    for (var step = 1; step <= 12; step++)
                    {
                        Move((from.X + (at!.Value.X - from.X) * step / 12, from.Y + (at.Value.Y - from.Y) * step / 12));
                        await Task.Delay(15, cancel);
                    }
                }
                finally { Mouse(0x04); }   // never leave the button held
                break;
            case "scroll":
                if (at is { } where) Move(where);
                var notches = action.Amount * 120;
                if (action.Direction is "up" or "down") Mouse(0x0800, data: action.Direction == "up" ? notches : -notches);
                else Mouse(0x1000, data: action.Direction == "right" ? notches : -notches);
                break;
            case "key": Press(KeyCombo.Parse(action.Text)); break;
            case "type": await Type(action.Text, cancel, CheckHalted); break;
            case "wait": await Task.Delay(TimeSpan.FromSeconds(action.Seconds), cancel); break;
        }
        await Task.Delay(40, cancel);
        return "";
    }

    private void Move((int X, int Y) to)
    {
        var all = System.Windows.Forms.SystemInformation.VirtualScreen;
        Mouse(0x0001 | 0x8000 | 0x4000,   // move, absolute, across every screen
              (int)Math.Ceiling((to.X - all.X) * 65535.0 / (all.Width - 1)),
              (int)Math.Ceiling((to.Y - all.Y) * 65535.0 / (all.Height - 1)));
        Pointer?.Invoke(false);
    }

    /// Travels there slowly when you chose to watch it.
    private async Task Glide((int X, int Y) to, CancellationToken cancel)
    {
        var steps = ActionSpeed.Glide(Speed) / 20;
        Native.GetCursorPos(out var from);
        for (var i = 1; i < steps; i++)
        {
            CheckHalted();
            Move((from.X + (to.X - from.X) * i / steps, from.Y + (to.Y - from.Y) * i / steps));
            await Task.Delay(20, cancel);
        }
        Move(to);
    }

    /// No clicks or typing into what you keep private.
    private static void Refuse(ComputerAction action, (int X, int Y)? at, Scaling scaling)
    {
        if (action.Name is "screenshot" or "wait" or "cursor_position" || HideApps.Count == 0 && HideTitles.Count == 0) return;
        var windows = Windows();
        bool Covered((int X, int Y) p) => PrivacyRules.Covers(p.X, p.Y, windows);
        var front = action.Name is "key" or "type" || at == null;
        var covered = action.Name == "left_click_drag" ? Covered(scaling.ToScreen(action.From!.Value.X, action.From!.Value.Y)) || Covered(at!.Value)
            : front ? Private(Native.GetForegroundWindow()) : Covered(at!.Value);
        if (covered) throw new ToolException(PrivacyRules.Refusal);
    }

    private static void Mouse(uint flags, int x = 0, int y = 0, int data = 0) =>
        Send(new Native.INPUT { type = 0, u = new() { mi = new() { dx = x, dy = y, mouseData = data, dwFlags = flags } } });

    private static Native.INPUT Key(ushort vk, bool up, ushort scan = 0, uint flags = 0)
    {
        if (vk is >= 0x21 and <= 0x2E or 0x5B) flags |= 0x0001;   // extended: arrows, Home, Delete, Windows…
        if (up) flags |= 0x0002;
        if (vk != 0) scan = Native.MapVirtualKey(vk, 0);
        return new() { type = 1, u = new() { ki = new() { wVk = vk, wScan = scan, dwFlags = flags } } };
    }

    internal static void PressCombo(string combo) => Press(KeyCombo.Parse(combo));

    internal static void Click(uint down, uint up) { Mouse(down); Mouse(up); }

    internal static void Wheel(int notches) => Mouse(0x0800, data: notches * 120);

    internal static void Paste() => Press([0x11, 0x56]);

    internal static void PressEnter() => Press([0x0D]);

    private static void Press(ushort[] keys) =>
        Send([.. keys.Select(k => Key(k, false)), .. keys.Reverse().Select(k => Key(k, true))]);

    internal static Task TypeText(string text, CancellationToken cancel) => Type(text, cancel);

    private static async Task Type(string text, CancellationToken cancel, Action? check = null)
    {
        var sent = 0;
        foreach (var c in text)
        {
            if (c == '\r') continue;
            check?.Invoke();
            if (c is '\n' or '\t') Press([c == '\n' ? (ushort)0x0D : (ushort)0x09]);
            else Send(Key(0, false, c, 0x0004), Key(0, true, c, 0x0004));   // unicode: any keyboard layout
            if (++sent % 16 == 0) await Task.Delay(12, cancel);   // and Esc stops long text
        }
    }

    private static void Send(params Native.INPUT[] inputs)
    {
        if (Native.SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Native.INPUT>()) != inputs.Length)
            throw new ToolException("Windows blocked the input. The window in front may be running as administrator.");
    }

    // MARK: apps

    /// Is the named app's window the one in front?
    public static bool InFront(string app)
    {
        var window = Native.GetForegroundWindow();
        Native.GetWindowThreadProcessId(window, out var pid);
        return window != IntPtr.Zero && AppMatch.IsWindowOf(app, ProcessName(pid), Title(window));
    }

    /// Returns once the app is in front: at once for one already there, so switching costs no fixed wait.
    private static async Task Arrive(string app, bool wasRunning, CancellationToken cancel)
    {
        // A Windows app that is only starting can take seconds to show its window.
        for (var i = 0; i < (wasRunning ? 50 : 250) && !InFront(app); i++) await Task.Delay(20, cancel);
        if (!wasRunning) await Task.Delay(300, cancel);   // it is still drawing its window
    }

    private static bool IsRunning(string app) => Windowed().Any(p => AppMatch.IsWindowOf(app, p.ProcessName, p.MainWindowTitle));

    public async Task<string> Perform(SystemAction action, CancellationToken cancel)
    {
        before = action.Name == "list_apps" ? null : Thumb();
        try
        {
            if (action.Name == "open_app")
            {
                var running = IsRunning(action.Target);
                var (reply, name) = OpenApp(action.Target);
                await Arrive(name, running, cancel);
                return reply;
            }
            return action.Name switch
            {
                "quit_app" => QuitApp(action.Target),
                "open_url" => OpenUrl(action.Target, action.App),
                _ => "Running apps: " + string.Join(", ", Windowed().Where(p => !Private(p.MainWindowHandle)).Select(p => p.ProcessName).Distinct().Order()),
            };
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or COMException or InvalidOperationException)
        {
            throw new ToolException(e.Message);
        }
    }

    private static (string Name, DateTime At)? early;

    /// Only on an exact name, or the only app ending in it.
    public static void OpenEarly(string spoken)
    {
        try
        {
            var apps = InstalledApps();
            if (EarlyStart.Pick(spoken, apps.Select(a => a.Name).ToList()) is not { } i) return;
            Process.Start("explorer.exe", $"\"shell:AppsFolder\\{apps[i].Path}\"");
            early = (spoken, DateTime.UtcNow);
        }
        catch (Exception e) when (e is ToolException or System.ComponentModel.Win32Exception) { }
    }

    /// Presses the one control in the front window with this name; false leaves it to the model.
    public static bool ClickNamed(string name)
    {
        var window = Native.GetForegroundWindow();
        if (window == IntPtr.Zero || IsOwn(window) || Private(window) || SafetyRules.IsConsequential(name)) return false;
        try
        {
            var found = System.Windows.Automation.AutomationElement.FromHandle(window).FindAll(System.Windows.Automation.TreeScope.Descendants,
                new System.Windows.Automation.PropertyCondition(System.Windows.Automation.AutomationElement.NameProperty, name, System.Windows.Automation.PropertyConditionFlags.IgnoreCase));
            var presses = found.Cast<System.Windows.Automation.AutomationElement>()
                .Select(e => e.TryGetCurrentPattern(System.Windows.Automation.InvokePattern.Pattern, out var p) && !SafetyRules.IsConsequential(e.Current.Name) ? (System.Windows.Automation.InvokePattern)p : null)
                .Where(p => p != null).ToList();
            if (presses.Count != 1) return false;
            presses[0]!.Invoke();
            return true;
        }
        catch (Exception e) when (e is System.Windows.Automation.ElementNotAvailableException or System.Windows.Automation.ElementNotEnabledException or InvalidOperationException or COMException) { return false; }
    }

    private static (string Reply, string Name) OpenApp(string name)
    {
        // Already opened while you were still saying it: don't open a second one.
        if (early is { } done && done.Name.Equals(name, StringComparison.OrdinalIgnoreCase) && DateTime.UtcNow - done.At < TimeSpan.FromSeconds(30))
        {
            early = null;
            return ($"Opened {done.Name}.", done.Name);
        }
        var apps = InstalledApps();
        var match = apps.FirstOrDefault(a => a.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
        if (match.Path == null) match = apps.Where(a => a.Name.Contains(name, StringComparison.OrdinalIgnoreCase)).OrderBy(a => a.Name.Length).FirstOrDefault();
        if (match.Path == null && AppMatch.Find(name, apps.Select(a => a.Name).ToList()) is { } near)
        {
            // Said run together, spelled out or misheard. A private app is never confirmed or opened by a guess.
            var hit = apps[near.Index];
            if (PrivacyRules.IsPrivate(hit.Name, "", HideApps, HideTitles)) throw new ToolException($"No app named {name} was found.");
            if (!near.Sure) throw new AppQuestion(AppMatch.Question(name, hit.Name));
            match = hit;
        }
        if (match.Path == null) throw new ToolException($"No app named {name} was found.");
        Process.Start("explorer.exe", $"\"shell:AppsFolder\\{match.Path}\"");
        return ($"Opened {match.Name}.", match.Name);
    }

    /// Everything the Start menu lists, Store apps included. Shell COM wants its own STA thread.
    private static List<(string Name, string Path)> InstalledApps()
    {
        var found = new List<(string, string)>();
        Exception? failed = null;
        var thread = new Thread(() =>
        {
            try
            {
                dynamic shell = Activator.CreateInstance(System.Type.GetTypeFromProgID("Shell.Application")!)!;
                foreach (var item in shell.NameSpace("shell:AppsFolder").Items()) found.Add(((string)item.Name, (string)item.Path));
            }
            catch (Exception e) { failed = e; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        return failed == null ? found : throw new ToolException("Could not read the list of apps. " + failed.Message);
    }

    private static IEnumerable<Process> Windowed() =>
        Process.GetProcesses().Where(p => p.MainWindowHandle != IntPtr.Zero && p.Id != Environment.ProcessId);

    private static string QuitApp(string name)
    {
        var windows = Windowed().Where(p => p.Id != Environment.ProcessId).ToList();   // never ourselves
        var match = windows.Where(p => p.ProcessName.Equals(name.Replace(" ", ""), StringComparison.OrdinalIgnoreCase)).ToList();
        if (match.Count == 0)
            match = windows.Where(p => p.MainWindowTitle.Equals(name, StringComparison.OrdinalIgnoreCase)
                                    || p.MainWindowTitle.EndsWith(" - " + name, StringComparison.OrdinalIgnoreCase)).ToList();
        // No exact name: one app whose name starts or ends with the words, never a substring, never a guess between several.
        if (match.Count == 0 && name.Length >= 3)
        {
            var part = windows.Where(p => p.ProcessName.StartsWith(name.Replace(" ", ""), StringComparison.OrdinalIgnoreCase)
                || p.MainWindowTitle.StartsWith(name + " ", StringComparison.OrdinalIgnoreCase)
                || p.MainWindowTitle.EndsWith(" " + name, StringComparison.OrdinalIgnoreCase)).ToList();
            if (part.Select(p => p.ProcessName).Distinct().Count() == 1) match = part;
        }
        if (match.Count == 0) throw new ToolException($"No running app named {name}.");
        foreach (var process in match) process.CloseMainWindow();   // asks nicely, so it can offer to save
        return $"Asked {name} to close.";
    }

    private static string OpenUrl(string url, string? app)
    {
        var browser = app?.ToLowerInvariant() switch
        {
            null => null,
            var a when a.Contains("chrome") => "chrome.exe",
            var a when a.Contains("edge") => "msedge.exe",
            var a when a.Contains("firefox") => "firefox.exe",
            var a when a.Contains("brave") => "brave.exe",
            _ => null,
        };
        Process.Start(browser == null
            ? new ProcessStartInfo(url) { UseShellExecute = true }
            : new ProcessStartInfo(browser, $"\"{url}\"") { UseShellExecute = true });
        return $"Opened {url}.";
    }
}

/// Close enough to ask about, not to open.
internal sealed class AppQuestion(string message) : ToolException(message);
