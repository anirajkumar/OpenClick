// Screen capture, mouse, keyboard and app launching on the primary display.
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

    public Shot Capture()
    {
        var bounds = Screen.PrimaryScreen!.Bounds;
        var scaling = Scaling.For(bounds.Width, bounds.Height);
        try
        {
            using var full = new Bitmap(bounds.Width, bounds.Height);
            using (var g = Graphics.FromImage(full)) g.CopyFromScreen(bounds.Location, System.Drawing.Point.Empty, bounds.Size);
            using var small = new Bitmap(scaling.ImageWidth, scaling.ImageHeight);
            using (var g = Graphics.FromImage(small))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.DrawImage(full, 0, 0, small.Width, small.Height);
            }
            using var stream = new MemoryStream();
            using var quality = new EncoderParameters(1) { Param = { [0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 60L) } };
            small.Save(stream, ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid), quality);
            return new(Convert.ToBase64String(stream.ToArray()), scaling);
        }
        catch (ExternalException) { throw new ApiException("Could not see the screen. Is the PC locked?"); }
    }

    public string Context()
    {
        var window = Native.GetForegroundWindow();
        var title = new StringBuilder(200);
        Native.GetWindowText(window, title, title.Capacity);
        Native.GetWindowThreadProcessId(window, out var pid);
        var name = "";
        try { name = Process.GetProcessById((int)pid).ProcessName; } catch (ArgumentException) { }
        return $"Front app: {name}; window: {title}";
    }

    // MARK: computer actions

    public bool AllowControl { get; init; } = true;

    public async Task<string> Perform(ComputerAction action, Scaling scaling, CancellationToken cancel)
    {
        if (!AllowControl && action.Name is not ("screenshot" or "cursor_position" or "wait"))
            throw new ToolException("Mouse and keyboard control is off. The user can turn it on in Settings, under Safety.");
        (int X, int Y)? at = action.At is { } p ? scaling.ToScreen(p.X, p.Y) : null;
        switch (action.Name)
        {
            case "screenshot": break;
            case "cursor_position":
                Native.GetCursorPos(out var now);
                return $"Cursor at ({now.X * scaling.ImageWidth / scaling.ScreenWidth}, {now.Y * scaling.ImageHeight / scaling.ScreenHeight})";
            case "mouse_move": Move(at!.Value, scaling); break;
            case "left_click" or "double_click" or "triple_click" or "right_click" or "middle_click":
                if (at is { } target) { Move(target, scaling); await Task.Delay(50, cancel); }
                var (down, up) = action.Name switch { "right_click" => (0x08u, 0x10u), "middle_click" => (0x20u, 0x40u), _ => (0x02u, 0x04u) };
                var count = action.Name switch { "double_click" => 2, "triple_click" => 3, _ => 1 };
                Pointer?.Invoke(true);
                for (var i = 0; i < count; i++) { Mouse(down); Mouse(up); await Task.Delay(30, cancel); }
                break;
            case "left_click_drag":
                var from = scaling.ToScreen(action.From!.Value.X, action.From!.Value.Y);
                Move(from, scaling);
                Mouse(0x02);
                Pointer?.Invoke(true);
                try
                {
                    for (var step = 1; step <= 12; step++)
                    {
                        Move((from.X + (at!.Value.X - from.X) * step / 12, from.Y + (at.Value.Y - from.Y) * step / 12), scaling);
                        await Task.Delay(15, cancel);
                    }
                }
                finally { Mouse(0x04); }   // never leave the button held
                break;
            case "scroll":
                if (at is { } where) Move(where, scaling);
                var notches = action.Amount * 120;
                if (action.Direction is "up" or "down") Mouse(0x0800, data: action.Direction == "up" ? notches : -notches);
                else Mouse(0x1000, data: action.Direction == "right" ? notches : -notches);
                break;
            case "key": Press(KeyCombo.Parse(action.Text)); break;
            case "type": await Type(action.Text, cancel); break;
            case "wait": await Task.Delay(TimeSpan.FromSeconds(action.Seconds), cancel); break;
        }
        await Task.Delay(40, cancel);
        return "";
    }

    private void Move((int X, int Y) to, Scaling s)
    {
        Mouse(0x0001 | 0x8000,   // move, absolute
              (int)Math.Ceiling(to.X * 65535.0 / (s.ScreenWidth - 1)),
              (int)Math.Ceiling(to.Y * 65535.0 / (s.ScreenHeight - 1)));
        Pointer?.Invoke(false);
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

    private static async Task Type(string text, CancellationToken cancel)
    {
        var sent = 0;
        foreach (var c in text)
        {
            if (c == '\r') continue;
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

    public Task<string> Perform(SystemAction action, CancellationToken cancel)
    {
        try
        {
            return Task.FromResult(action.Name switch
            {
                "open_app" => OpenApp(action.Target),
                "quit_app" => QuitApp(action.Target),
                "open_url" => OpenUrl(action.Target, action.App),
                _ => "Running apps: " + string.Join(", ", Windowed().Select(p => p.ProcessName).Distinct().Order()),
            });
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or COMException or InvalidOperationException)
        {
            throw new ToolException(e.Message);
        }
    }

    private static string OpenApp(string name)
    {
        var apps = InstalledApps();
        var match = apps.FirstOrDefault(a => a.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
        if (match.Path == null) match = apps.Where(a => a.Name.Contains(name, StringComparison.OrdinalIgnoreCase)).OrderBy(a => a.Name.Length).FirstOrDefault();
        if (match.Path == null) throw new ToolException($"No app named {name} was found.");
        Process.Start("explorer.exe", $"\"shell:AppsFolder\\{match.Path}\"");
        return $"Opened {match.Name}.";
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
        var windows = Windowed().ToList();
        var match = windows.Where(p => p.ProcessName.Equals(name.Replace(" ", ""), StringComparison.OrdinalIgnoreCase)).ToList();
        if (match.Count == 0)
            match = windows.Where(p => p.MainWindowTitle.Equals(name, StringComparison.OrdinalIgnoreCase)
                                    || p.MainWindowTitle.EndsWith(" - " + name, StringComparison.OrdinalIgnoreCase)).ToList();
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
