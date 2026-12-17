// The guide: a small window at the side that stays on top without taking focus, so you can follow along.
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using OpenClick.Core;

namespace OpenClick;

/// locate finds a step on screen; point circles it; clear removes the circle and stops looking.
internal sealed class GuideWindow(Func<string, CancellationToken, Task<ScreenTour?>> locate, Action<ScreenTour> point, Action clear,
    Action<string> say, Action<string> takeOver, Action hush, Func<bool> pointing, Action<bool> setPointing)
{
    private Window? window;
    private Tutorial? tutorial;
    private int step;
    private CancellationTokenSource? search;
    private StackPanel list = new();
    private TextBlock status = new();

    public bool IsOpen => window != null;

    public void Show(Tutorial next)
    {
        Close();
        (tutorial, step) = (next, 0);
        list = new StackPanel();
        status = new TextBlock { FontSize = 12, Opacity = 0.7, TextWrapping = TextWrapping.Wrap, Margin = new(0, 4, 0, 6) };
        var toggle = new CheckBox
        {
            Content = "Point on my screen (sends a screenshot per step)", IsChecked = pointing(), Foreground = Brushes.White, Focusable = false,
        };
        toggle.Click += (_, _) => { setPointing(toggle.IsChecked == true); Stop(); if (pointing()) Point(false); };
        var buttons = new WrapPanel();
        foreach (var (name, command) in new[] { ("Back", GuideCommand.Back), ("Repeat", GuideCommand.Again), ("Show me", GuideCommand.Show), ("You do it", GuideCommand.YouDoIt), ("Next", GuideCommand.Next) })
        {
            var button = new Button { Content = name, Margin = new(0, 0, 6, 6), Padding = new(12, 6, 12, 6), Focusable = false };
            button.Click += (_, _) => Perform(command);
            buttons.Children.Add(button);
        }
        var bottom = new StackPanel();
        bottom.Children.Add(toggle);
        bottom.Children.Add(status);
        bottom.Children.Add(buttons);
        bottom.Children.Add(new TextBlock
        {
            Text = "Or say or type “next”, “back”, “repeat”, “show me”, “you do it” or “close the guide”. Menus can differ from this.",
            FontSize = 11, Opacity = 0.6, TextWrapping = TextWrapping.Wrap,
        });
        var heading = new TextBlock { Text = next.Title, FontSize = 16, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap, Margin = new(0, 0, 0, 8) };
        var all = new DockPanel { Margin = new(14) };
        DockPanel.SetDock(heading, Dock.Top);
        DockPanel.SetDock(bottom, Dock.Bottom);
        all.Children.Add(heading);
        all.Children.Add(bottom);
        all.Children.Add(new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden });
        var area = SystemParameters.WorkArea;
        var made = window = new Window
        {
            Title = "OpenClick guide", Content = all, Width = 360, Height = Math.Min(500, area.Height), MinWidth = 320, MinHeight = 300,
            Left = area.Right - 376, Top = area.Top + 16, Topmost = true, ShowActivated = false, Foreground = Brushes.White,
            Background = new SolidColorBrush(Color.FromRgb(0x24, 0x16, 0x14)),
        };
        made.SourceInitialized += (_, _) =>
        {
            var handle = new WindowInteropHelper(made).Handle;
            // Never takes the keyboard from the app being followed, and stays out of the screenshots.
            Native.SetWindowLongPtr(handle, -20, Native.GetWindowLongPtr(handle, -20) | 0x08000000);
            Native.SetWindowDisplayAffinity(handle, 0x11);
        };
        Overlay.DarkTitleBar(made);
        made.Closed += (_, _) => { if (window == made) { window = null; Stop(); hush(); } };
        made.Show();
        Speak();
    }

    public void Perform(GuideCommand command)
    {
        if (tutorial == null || window == null) return;
        switch (command)
        {
            case GuideCommand.Next when step < tutorial.Steps.Count - 1: step++; Speak(); break;
            case GuideCommand.Next: say("That was the last step. Did it work?"); break;
            case GuideCommand.Back: step = Math.Max(0, step - 1); Speak(); break;
            case GuideCommand.Again: Speak(); break;
            case GuideCommand.Show: Point(true); break;
            case GuideCommand.YouDoIt: var topic = tutorial.Title; window.Close(); takeOver(topic); break;
            case GuideCommand.Close: window.Close(); break;
        }
    }

    /// Removes the circle and drops any search, keeping the guide open.
    public void Stop()
    {
        search?.Cancel();
        search = null;
        status.Text = "";
        clear();
    }

    public void Close() => window?.Close();

    private void Speak()
    {
        list.Children.Clear();
        foreach (var (s, i) in tutorial!.Steps.Select((s, i) => (s, i)))
        {
            var words = new StackPanel();
            words.Children.Add(new TextBlock { Text = $"{i + 1}. {s.Title}", FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap });
            if (i == step) words.Children.Add(new TextBlock { Text = s.Detail, TextWrapping = TextWrapping.Wrap, Margin = new(0, 4, 0, 0) });
            var card = new Border
            {
                Child = words, Padding = new(8), Margin = new(0, 0, 0, 6), CornerRadius = new(10), Opacity = i < step ? 0.55 : 1,
                Background = new SolidColorBrush(Color.FromArgb((byte)(i == step ? 0x40 : 0x12), 0xFF, 0x8C, 0x33)),
            };
            list.Children.Add(card);
            if (i == step) card.Loaded += (_, _) => card.BringIntoView();
        }
        say($"Step {step + 1}. {tutorial.Steps[step].Detail}");
        Stop();
        if (pointing()) Point(false);
    }

    /// Circles the thing this step is about. A newer step drops the older search.
    private async void Point(bool asked)
    {
        Stop();
        var mine = search = new CancellationTokenSource();
        var current = tutorial!.Steps[step];
        status.Text = "Looking for it on your screen…";
        ScreenTour? found = null;
        try { found = await locate(current.Title + ". " + current.Detail, mine.Token); }
        catch (Exception) { }   // pointing is a help; the written step still stands
        if (mine.IsCancellationRequested || window == null) return;
        status.Text = found != null ? "" : "Not on screen yet. Get there, then press Show me.";
        if (found != null) point(found);
        else if (asked) say("I can't see it yet. Open that screen, then say show me.");
    }
}
