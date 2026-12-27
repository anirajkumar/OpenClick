// Click-through windows over the screen: the walkthrough and the mascot that rides beside the pointer.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using OpenClick.Core;

namespace OpenClick;

internal static class Overlay
{
    /// "Hide OpenClick from screen sharing": off, our windows show in your own screenshots and recordings.
    public static bool HideFromSharing { get; set; }

    public static uint SharingAffinity => Shown;
    private static uint Shown => HideFromSharing ? 0x11u : 0;

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc callback, IntPtr state);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    private delegate bool EnumProc(IntPtr window, IntPtr state);
    private static readonly object picture = new();

    private static List<IntPtr> OwnWindows()
    {
        var found = new List<IntPtr>();
        EnumWindows((window, _) =>
        {
            Native.GetWindowThreadProcessId(window, out var pid);
            if (pid == Environment.ProcessId && IsWindowVisible(window)) found.Add(window);
            return true;
        }, IntPtr.Zero);
        return found;
    }

    /// Our windows follow the setting; called when it changes, and again now and then while it is on.
    public static void Reapply()
    {
        foreach (var window in OwnWindows()) Native.SetWindowDisplayAffinity(window, Shown);
    }

    /// A picture for the AI or the phone: our windows are left out of it, for the moment it takes, so the AI sees the app
    /// under them. In your own screenshots they stay. (Windows can only hide a window from every capture at once.)
    public static T ForAI<T>(Func<T> grab)
    {
        lock (picture)
        {
            var own = HideFromSharing ? [] : OwnWindows();
            foreach (var window in own) Native.SetWindowDisplayAffinity(window, 0x11);
            if (own.Count > 0) Thread.Sleep(60);   // the desktop compositor takes a frame to notice
            try { return grab(); }
            finally { foreach (var window in own) Native.SetWindowDisplayAffinity(window, 0); }
        }
    }

    /// Clicks pass through, it never takes focus, and it is left out of screenshots.
    public static void ClickThrough(Window window) => window.SourceInitialized += (_, _) =>
    {
        var handle = new WindowInteropHelper(window).Handle;
        const int extendedStyle = -20;
        Native.SetWindowLongPtr(handle, extendedStyle, Native.GetWindowLongPtr(handle, extendedStyle) | 0x20 | 0x08000000 | 0x80);
        Native.SetWindowDisplayAffinity(handle, Shown);
    };

    /// A window you can click that never takes the keyboard and is left out of screenshots; pass: clicks go through it too.
    private static readonly HashSet<IntPtr> Clickable = [];
    private static int aside;

    /// The AI can't see our clickable windows, so its clicks go through them, for the moment of the click only.
    public static void StepAside()
    {
        aside++;
        foreach (var handle in Clickable.ToList()) Native.SetWindowLongPtr(handle, -20, Native.GetWindowLongPtr(handle, -20) | 0x20);
    }

    public static void ComeBack()
    {
        if (--aside > 0) return;
        aside = 0;
        foreach (var handle in Clickable.ToList()) Native.SetWindowLongPtr(handle, -20, (nint)((long)Native.GetWindowLongPtr(handle, -20) & ~0x20L));
    }

    /// The click is delivered a moment after it is posted.
    public static async void ComeBackSoon() { await Task.Delay(300); ComeBack(); }

    public static void Float(Window window, bool pass)
    {
        var handle = new WindowInteropHelper(window).Handle;
        if (handle == IntPtr.Zero) return;
        if (pass) Clickable.Remove(handle); else Clickable.Add(handle);
        const int extendedStyle = -20;
        var style = (long)Native.GetWindowLongPtr(handle, extendedStyle) | 0x08000000 | 0x80;
        Native.SetWindowLongPtr(handle, extendedStyle, (nint)(pass ? style | 0x20 : style & ~0x20L));
        Native.SetWindowDisplayAffinity(handle, Shown);
    }

    public static void DarkTitleBar(Window window) => window.SourceInitialized += (_, _) =>
    {
        var on = 1;
        Native.DwmSetWindowAttribute(new WindowInteropHelper(window).Handle, 20, ref on, sizeof(int));
    };

    public static Window Make()
    {
        var window = new Window
        {
            WindowStyle = WindowStyle.None, AllowsTransparency = true, Background = Brushes.Transparent, Topmost = true,
            ShowInTaskbar = false, ShowActivated = false, ResizeMode = ResizeMode.NoResize,
        };
        ClickThrough(window);
        return window;
    }
}

/// While OpenClick is using the mouse, a small mascot rides beside the pointer, so you can see it isn't you.
internal sealed class Follower
{
    private Window? window;
    private readonly ScaleTransform squeeze = new(1, 1, 28, 28);
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(16) };
    private double x, y;

    public Follower() => timer.Tick += (_, _) => Step(0.3);

    public void Ride(bool clicked)
    {
        if (window == null)
        {
            window = Overlay.Make();
            window.Width = window.Height = 56;
            window.Content = new Mascot { Width = 48, Height = 48, RenderTransform = squeeze };
            window.Show();
            Step(1);
            timer.Start();
        }
        if (!clicked) return;
        var press = new DoubleAnimation(0.7, TimeSpan.FromMilliseconds(90)) { AutoReverse = true };
        squeeze.BeginAnimation(ScaleTransform.ScaleXProperty, press);
        squeeze.BeginAnimation(ScaleTransform.ScaleYProperty, press);
    }

    private void Step(double share)
    {
        if (window == null) return;
        Native.GetCursorPos(out var mouse);
        x += (mouse.X + 16 - x) * share;   // below and to the right, clear of what is being clicked
        y += (mouse.Y + 16 - y) * share;
        Native.SetWindowPos(new WindowInteropHelper(window).Handle, IntPtr.Zero, (int)x, (int)y, 0, 0, 0x0001 | 0x0004 | 0x0010);
    }

    public void Hide()
    {
        timer.Stop();
        window?.Close();
        window = null;
    }
}

/// Circles things on the main screen and explains each one. Nothing is clicked or typed.
internal sealed class TourOverlay(Voice voice)
{
    private Window? window;
    private CancellationTokenSource? cancel;

    /// quiet: circle it without speaking, and leave it until closed.
    public void Show(ScreenTour tour, TalkMode mode, bool quiet = false)
    {
        Close();
        window = Overlay.Make();
        window.Left = window.Top = 0;
        window.Width = SystemParameters.PrimaryScreenWidth;
        window.Height = SystemParameters.PrimaryScreenHeight;
        var canvas = new Canvas();
        window.Content = canvas;
        window.Show();
        cancel = new CancellationTokenSource();
        _ = Play(tour, mode, quiet, canvas, VisualTreeHelper.GetDpi(window).DpiScaleX, cancel.Token);
    }

    private async Task Play(ScreenTour tour, TalkMode mode, bool quiet, Canvas canvas, double scale, CancellationToken stop)
    {
        var brand = (Brush)Application.Current.Resources["Brand"];
        var width = SystemParameters.PrimaryScreenWidth;
        var height = SystemParameters.PrimaryScreenHeight;
        var mascot = new Mascot { Width = 64, Height = 64 };
        var caption = new TextBlock { Foreground = Brushes.White, FontSize = 15, TextAlignment = TextAlignment.Center, Width = 520 };
        var bubble = new Border { Background = new SolidColorBrush(Color.FromArgb(0xE6, 0, 0, 0)), CornerRadius = new(16), Padding = new(16), Child = caption };
        Panel.SetZIndex(mascot, 1);
        Panel.SetZIndex(bubble, 2);
        canvas.Children.Add(mascot);
        canvas.Children.Add(bubble);
        try
        {
            foreach (var (mark, i) in tour.Marks.Select((mark, i) => (mark, i)))
            {
                var box = new Rect(mark.X / scale - 8, mark.Y / scale - 8, mark.Width / scale + 16, mark.Height / scale + 16);
                var ring = new Border
                { Width = box.Width, Height = box.Height, BorderBrush = brand, BorderThickness = new(4), CornerRadius = new(Math.Min(box.Width, box.Height) * 0.25) };
                var tag = new Border
                {
                    Background = Brushes.Gold, CornerRadius = new(10), Padding = new(8, 2, 8, 2),
                    Child = new TextBlock { Text = $"{i + 1}  {mark.Label}", Foreground = Brushes.Black, FontWeight = FontWeights.Bold },
                };
                Place(ring, box.X, box.Y);
                Place(tag, box.X, Math.Max(0, box.Y - 26));
                Place(mascot, Math.Min(width - 64, box.Right - 8), Math.Min(height - 64, box.Bottom - 8));
                caption.Text = $"{i + 1} of {tour.Marks.Count} · {mark.Label}\n{mark.Explanation}\nEsc to close";
                // Away from what is being pointed at.
                Place(bubble, (width - 552) / 2, box.Y + box.Height / 2 > height * 0.6 ? 60 : height - 220);

                if (quiet) { caption.Text = mark.Label + "\nEsc to close"; return; }
                var words = mark.Explanation.Split(' ').Length;
                var speaking = voice.Say(mark.Explanation, mode);
                await Task.Delay(TimeSpan.FromSeconds(Math.Max(4, words * 0.4)), stop);
                await speaking.WaitAsync(stop);
                ring.Opacity = tag.Opacity = 0.55;
            }
            await Task.Delay(4000, stop);
            Close();
        }
        catch (OperationCanceledException) { }

        void Place(UIElement element, double left, double top)
        {
            if (!canvas.Children.Contains(element)) canvas.Children.Add(element);
            Canvas.SetLeft(element, left);
            Canvas.SetTop(element, top);
        }
    }

    public void Close()
    {
        cancel?.Cancel();
        cancel = null;
        window?.Close();
        window = null;
    }
}
