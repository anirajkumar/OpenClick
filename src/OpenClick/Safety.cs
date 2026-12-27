// Asks before the agent sends, deletes, pays or types a password. No answer in time means no.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using OpenClick.Core;

namespace OpenClick;

internal static class Safety
{
    public static string? Question(ComputerAction action, Scaling scaling)
    {
        Native.GetWindowThreadProcessId(Native.GetForegroundWindow(), out var pid);
        var app = "";
        try { app = Process.GetProcessById((int)pid).ProcessName; } catch (ArgumentException) { }
        var focused = () => AutomationElement.FocusedElement;
        return SafetyRules.Question(action, app, new Eyes(
            () => Read(() => Label(action, scaling), ""),
            () => Read(() => focused().Current.IsPassword, false),
            () => Read(() => focused().Current.Name, ""),
            () => Read(() => EnterButton(), ""),
            () => Read(() => Buttons(AutomationElement.FromHandle(Native.GetForegroundWindow())).Any(SafetyRules.IsPaying), false, 4000)));
    }

    private static IEnumerable<string> Buttons(AutomationElement window) => window
        .FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button))
        .Cast<AutomationElement>().Select(b => b.Current.Name);

    /// The focused button, or in a dialog (whose default button Enter presses) one that would matter.
    private static string EnterButton()
    {
        var focused = AutomationElement.FocusedElement.Current;
        if (focused.ControlType == ControlType.Button) return focused.Name;
        var window = AutomationElement.FromHandle(Native.GetForegroundWindow());
        return window.Current.ClassName == "#32770" ? Buttons(window).FirstOrDefault(SafetyRules.IsConsequential) ?? "" : "";
    }

    /// UI Automation can hang on a busy app, and elements vanish while being read.
    private static T Read<T>(Func<T> get, T otherwise, int wait = 1500)
    {
        if (Desktop.IsOwn(Native.GetForegroundWindow())) return otherwise;
        var task = Task.Run(() => { try { return get(); } catch (Exception) { return otherwise; } });
        return task.Wait(wait) ? task.Result : otherwise;
    }

    private static string Label(ComputerAction action, Scaling scaling)
    {
        System.Windows.Point at;
        if (action.At is { } p) { var (x, y) = scaling.ToScreen(p.X, p.Y); at = new(x, y); }
        else { Native.GetCursorPos(out var c); at = new(c.X, c.Y); }
        if (Desktop.IsOwnAt(at.X, at.Y)) return "";
        var element = AutomationElement.FromPoint(at);
        // The click often lands on the text or icon inside a button.
        // and a price or icon inside "Pay ..." is that button, so the button around it is read too.
        var chain = new List<(string, string[])>();
        for (var i = 0; i < 5 && element != null; i++, element = TreeWalker.ControlViewWalker.GetParent(element))
        {
            var name = element.Current.Name;
            chain.Add((element.Current.ControlType.ProgrammaticName.Replace("ControlType.", ""), name.Length is > 0 and < 60 ? [name] : []));
        }
        return SafetyRules.ClickLabel(chain);
    }

    /// Set while a card is up.
    public static Action? Decline { get; private set; }

    /// Shows the card and waits. It never takes focus from the app being driven.
    public static async Task<bool> Approve(string question, int seconds, CancellationToken cancel)
    {
        var answer = new TaskCompletionSource<bool>();
        var left = new TextBlock { TextAlignment = TextAlignment.Center, Opacity = 0.7, Margin = new(0, 8, 0, 12) };
        var no = new Button { Content = "Don’t", Margin = new(0, 0, 8, 0), Background = new SolidColorBrush(Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF)) };
        var now = new Button { Content = "Now" };
        no.Click += (_, _) => answer.TrySetResult(false);
        now.Click += (_, _) => answer.TrySetResult(true);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        buttons.Children.Add(no);
        buttons.Children.Add(now);
        var words = new StackPanel { Margin = new(18) };
        words.Children.Add(new TextBlock { Text = question, FontSize = 15, FontWeight = FontWeights.SemiBold, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap });
        words.Children.Add(left);
        words.Children.Add(buttons);
        var window = new Window
        {
            Title = "OpenClick", Content = words, Width = 320, SizeToContent = SizeToContent.Height, Topmost = true,
            ShowActivated = false, ShowInTaskbar = false, ResizeMode = ResizeMode.NoResize, WindowStyle = WindowStyle.ToolWindow,
            WindowStartupLocation = WindowStartupLocation.CenterScreen, Foreground = Brushes.White,
            Background = new SolidColorBrush(Color.FromRgb(0x24, 0x16, 0x14)),
        };
        window.SourceInitialized += (_, _) =>
        {
            var handle = new WindowInteropHelper(window).Handle;
            // WS_EX_NOACTIVATE: clicking it leaves the keyboard with the app being driven.
            Native.SetWindowLongPtr(handle, -20, Native.GetWindowLongPtr(handle, -20) | 0x08000000);
        };
        Overlay.DarkTitleBar(window);
        window.Closed += (_, _) => answer.TrySetResult(false);
        window.Show();
        Decline = () => answer.TrySetResult(false);
        try
        {
            var end = DateTime.UtcNow.AddSeconds(seconds);
            while (!answer.Task.IsCompleted && DateTime.UtcNow < end)
            {
                left.Text = $"Not done in {Math.Ceiling((end - DateTime.UtcNow).TotalSeconds)} s unless you choose Now.";
                await Task.WhenAny(answer.Task, Task.Delay(100, cancel));
                cancel.ThrowIfCancellationRequested();
            }
            return answer.Task.IsCompleted && answer.Task.Result;
        }
        finally { Decline = null; window.Close(); }
    }
}
