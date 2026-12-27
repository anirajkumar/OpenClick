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

/// follow looks at the screen and says what is next; point circles it; clear removes the circle.
internal sealed class GuideWindow(Func<string, CancellationToken, Task<Progress?>> follow, Action<Mark> point, Action clear,
    Action<string> say, Action<string> takeOver, Action hush, Func<bool> following, Action<bool> setFollowing)
{
    private Window? window;
    private Tutorial? outline, tutorial;
    private int step, looks;
    private bool finished;
    private DateTime lastStep;
    private int misses;   // looks that gave nothing new
    private CancellationTokenSource? search;
    private StackPanel list = new();
    private TextBlock status = new();

    public bool IsOpen => window != null;

    public void Show(Tutorial next)
    {
        Close();
        outline = next;
        list = new StackPanel();
        status = new TextBlock { FontSize = 12, Opacity = 0.7, TextWrapping = TextWrapping.Wrap, Margin = new(0, 4, 0, 6) };
        var toggle = new CheckBox
        {
            Content = "Follow my screen (sends a screenshot per click)", IsChecked = following(), Foreground = Brushes.White, Focusable = false,
        };
        toggle.Click += (_, _) => { setFollowing(toggle.IsChecked == true); Start(); };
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
            Native.SetWindowDisplayAffinity(handle, Overlay.SharingAffinity);
        };
        Overlay.DarkTitleBar(made);
        made.Closed += (_, _) => { if (window == made) { window = null; Stop(); hush(); } };
        made.Show();
        Start();
    }

    public void Perform(GuideCommand command)
    {
        if (tutorial == null || window == null) return;
        switch (command)
        {
            case GuideCommand.Next when following() && step >= tutorial.Steps.Count - 1: Wake(); Look(TimeSpan.Zero); break;
            case GuideCommand.Next when step < tutorial.Steps.Count - 1: step++; Speak(); break;
            case GuideCommand.Next: say("That was the last step. Did it work?"); break;
            case GuideCommand.Back: step = Math.Max(0, step - 1); Speak(); break;
            case GuideCommand.Again: Speak(); break;
            case GuideCommand.Show:
                if (!following()) { setFollowing(true); Show(outline!); }
                else { Wake(); Look(TimeSpan.Zero); }
                break;
            case GuideCommand.YouDoIt: var topic = tutorial.Title; window.Close(); takeOver(topic); break;
            case GuideCommand.Close: window.Close(); break;
        }
    }

    /// The user clicked or pressed Enter somewhere else.
    public void Acted()
    {
        // The pause lets the app react, and a quick second click replaces this look.
        if (window == null || !following() || finished) return;
        if (Tutorial.IsStalled(DateTime.UtcNow - lastStep, misses))
        {
            Stop();
            status.Text = "Paused, so I'm not watching. Say “show me” to carry on.";
            return;
        }
        Look(TimeSpan.FromSeconds(1.2));
    }

    private void Wake() => (lastStep, misses) = (DateTime.UtcNow, 0);

    /// Removes the circle and drops any look, keeping the guide open.
    public void Stop()
    {
        search?.Cancel();
        search = null;
        status.Text = "";
        clear();
    }

    public void Close() => window?.Close();

    /// Following the screen, steps arrive one look at a time; otherwise it is the guide as written.
    private void Start()
    {
        Stop();
        (step, looks, finished) = (0, 0, false);
        Wake();
        tutorial = following() ? outline! with { Steps = [] } : outline;
        Speak();
        if (following()) Look(TimeSpan.Zero);
    }

    private async void Look(TimeSpan delay)
    {
        if (finished) return;
        Stop();
        var mine = search = new CancellationTokenSource();
        try
        {
            await Task.Delay(delay, mine.Token);
            if (looks >= Tutorial.MaxLooks) { status.Text = "That's a lot of steps, so I stopped looking. Close and ask again."; return; }
            looks++;
            status.Text = "Looking at your screen…";
            var progress = await follow(Tutorial.FollowPrompt(outline!.Title, outline.Steps, tutorial!.Steps), mine.Token);
            if (mine.IsCancellationRequested || window == null) return;
            status.Text = "";
            if (progress is { Done: true })
            {
                finished = true;
                status.Text = "Done. You did it.";
                say("That's it, you did it.");
            }
            else if (progress?.Step is { } next)
            {
                var repeated = tutorial.Steps.LastOrDefault()?.Title == next.Title;
                if (repeated) tutorial.Steps[^1] = next; else tutorial.Steps.Add(next);
                step = tutorial.Steps.Count - 1;
                if (repeated) misses++; else Wake();
                if (progress.Circle is { } circle) point(circle);
                if (repeated) Draw(); else Speak();
            }
            else { misses++; status.Text = "I couldn't work out the next step. Say show me to try again."; }
        }
        catch (Exception)   // cancelled by a newer click, or the service failed
        {
            if (!mine.IsCancellationRequested) misses++;
            if (!mine.IsCancellationRequested) status.Text = "I couldn't work out the next step. Say show me to try again.";
        }
    }

    private void Draw()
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
    }

    private void Speak()
    {
        Draw();
        if (step < tutorial!.Steps.Count) say($"Step {step + 1}. {tutorial.Steps[step].Detail}");
    }
}
