// The "paused" card, and the circles, arrows and notes drawn over other apps.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using OpenClick.Core;
using Screen = System.Windows.Forms.Screen;

namespace OpenClick;

/// Shown while a task is paused. It never takes focus from the app you are using.
internal static class PauseCard
{
    private static Window? window;

    public static void Show(string why, Action resume, Action stop)
    {
        Close();
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        var no = new Button { Content = "Stop", Margin = new(0, 0, 8, 0), Background = new SolidColorBrush(Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF)) };
        var go = new Button { Content = "Continue" };
        no.Click += (_, _) => stop();
        go.Click += (_, _) => resume();
        buttons.Children.Add(no);
        buttons.Children.Add(go);
        var words = new StackPanel { Margin = new(16) };
        words.Children.Add(new TextBlock { Text = why, FontSize = 15, FontWeight = FontWeights.SemiBold, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap });
        words.Children.Add(new TextBlock { Text = "Say “continue”, or tell me what to change.", Opacity = 0.7, Margin = new(0, 8, 0, 12), TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center });
        words.Children.Add(buttons);
        var area = SystemParameters.WorkArea;
        window = new Window
        {
            Title = "OpenClick", Content = words, Width = 320, SizeToContent = SizeToContent.Height, Topmost = true,
            ShowActivated = false, ShowInTaskbar = false, ResizeMode = ResizeMode.NoResize, WindowStyle = WindowStyle.ToolWindow,
            // Top right, out of the way of what you paused it to do.
            Left = area.Right - 340, Top = area.Top + 20, Foreground = Brushes.White, Background = new SolidColorBrush(Color.FromRgb(0x24, 0x16, 0x14)),
        };
        window.SourceInitialized += (s, _) => Overlay.Float((Window)s!, pass: false);
        Overlay.DarkTitleBar(window);
        window.Show();
    }

    public static void Close() { window?.Close(); window = null; }
}

/// Clicks go straight through, they are left out of screenshots, and they go after two minutes,
/// on Esc, or when you say "clear the drawings".
internal static class Drawings
{
    private static readonly List<Window> windows = [];
    private static readonly DispatcherTimer end = new() { Interval = TimeSpan.FromMinutes(2) };

    static Drawings() => end.Tick += (_, _) => Clear();

    public static void Show(IReadOnlyList<ScreenDrawing> drawings)
    {
        Clear();
        foreach (var screen in Screen.AllScreens)
        {
            var bounds = screen.Bounds;
            var here = drawings.Where(d => bounds.Contains(d.X + d.Width / 2, d.Y + d.Height / 2)).ToList();
            if (here.Count == 0) continue;
            var window = Overlay.Make();
            var canvas = new Canvas();
            window.Content = canvas;
            window.SourceInitialized += (s, _) => Native.SetWindowPos(new WindowInteropHelper((Window)s!).Handle, new IntPtr(-1), bounds.X, bounds.Y, bounds.Width, bounds.Height, 0x0010 | 0x0040);
            window.Show();
            Native.SetWindowPos(new WindowInteropHelper(window).Handle, new IntPtr(-1), bounds.X, bounds.Y, bounds.Width, bounds.Height, 0x0010 | 0x0040);
            var scale = VisualTreeHelper.GetDpi(window);
            foreach (var d in here) Add(canvas, d, (d.X - bounds.X) / scale.DpiScaleX, (d.Y - bounds.Y) / scale.DpiScaleY,
                d.Width / scale.DpiScaleX, d.Height / scale.DpiScaleY, bounds.Width / scale.DpiScaleX, bounds.Height / scale.DpiScaleY);
            windows.Add(window);
        }
        if (windows.Count > 0) end.Start();
    }

    private static void Add(Canvas canvas, ScreenDrawing drawing, double x, double y, double w, double h, double wide, double tall)
    {
        var pen = Brushes.Orange;
        void Label(double left, double top)
        {
            if (drawing.Text.Length == 0) return;
            var label = new Border
            {
                Background = Brushes.Gold, CornerRadius = new(10), Padding = new(10, 5, 10, 5), MaxWidth = 260,
                Child = new TextBlock { Text = drawing.Text, Foreground = Brushes.Black, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap },
            };
            Canvas.SetLeft(label, Math.Clamp(left, 8, Math.Max(8, wide - 268)));
            Canvas.SetTop(label, Math.Clamp(top, 8, Math.Max(8, tall - 60)));
            canvas.Children.Add(label);
        }
        switch (drawing.Kind)
        {
            case "circle":
                var ring = new Rectangle { Width = Math.Max(w, 24) + 16, Height = Math.Max(h, 24) + 16, Stroke = pen, StrokeThickness = 4 };
                ring.RadiusX = ring.RadiusY = Math.Min(ring.Width, ring.Height) * 0.35;
                double left = x + w / 2 - ring.Width / 2, top = y + h / 2 - ring.Height / 2;
                Canvas.SetLeft(ring, left);
                Canvas.SetTop(ring, top);
                canvas.Children.Add(ring);
                Label(left, top > 40 ? top - 34 : top + ring.Height + 6);
                break;
            case "arrow":
                // It comes from whichever side has room.
                double tx = x + (x > wide / 2 ? -90 : 90), ty = y + (y > tall / 2 ? -70 : 70);
                var angle = Math.Atan2(y - ty, x - tx);
                var tip = new System.Windows.Point(x, y);
                var arrow = new Polyline { Stroke = pen, StrokeThickness = 5, StrokeLineJoin = PenLineJoin.Round, StrokeEndLineCap = PenLineCap.Round };
                arrow.Points.Add(new(tx, ty));
                arrow.Points.Add(tip);
                foreach (var side in new[] { Math.PI * 0.82, -Math.PI * 0.82 })
                {
                    arrow.Points.Add(new(x + Math.Cos(angle + side) * 22, y + Math.Sin(angle + side) * 22));
                    arrow.Points.Add(tip);
                }
                canvas.Children.Add(arrow);
                Label(tx - 40, ty > y ? ty + 6 : ty - 34);
                break;
            default: Label(x, y); break;
        }
    }

    public static void Clear()
    {
        end.Stop();
        foreach (var window in windows) window.Close();
        windows.Clear();
    }
}
