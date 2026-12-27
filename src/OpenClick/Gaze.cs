// Eye tracking, opt in: camera on only from "Hey Click" until it sleeps; frames become numbers in memory, nothing saved or sent.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using OpenClick.Core;

namespace OpenClick;

internal static class EyeSource
{
    /// Windows has no built-in pupil landmarks (FaceDetector gives a face box only). A model such as MediaPipe's
    /// Face Landmarker would be needed, with a runtime to run it; until the user chooses one, there is no source.
    public static IEyeSource? Create() => null;
}

internal sealed class GazeThing
{
    public AutomationElement Element = null!;
    public GazeBox Frame;
    public string Name = "";
    public bool Pressable;
    public bool InExplorer;
}

internal static class Gaze
{
    /// Everything pressable near a spot: asks what is under it and under rings of points around it.
    public static List<GazeThing> Near(GazePoint spot, double reach)
    {
        var found = new List<GazeThing>();
        var points = new List<(double X, double Y)> { (spot.X, spot.Y) };
        for (var ring = 1; ring <= 3; ring++)
            for (var turn = 0; turn < 8; turn++)
            {
                var angle = turn * Math.PI / 4;
                points.Add((spot.X + Math.Cos(angle) * reach * ring / 3, spot.Y + Math.Sin(angle) * reach * ring / 3));
            }
        var until = DateTime.UtcNow.AddSeconds(0.6);
        foreach (var (x, y) in points)
        {
            if (DateTime.UtcNow > until) break;
            if (Desktop.HidesPoint((int)x, (int)y) || Desktop.IsOwnAt(x, y)) continue;   // private windows are never worked
            try
            {
                var element = AutomationElement.FromPoint(new System.Windows.Point(x, y));
                for (var up = 0; up < 4 && element != null; up++, element = TreeWalker.ControlViewWalker.GetParent(element))
                {
                    var info = element.Current;
                    if (info.ProcessId == Environment.ProcessId) break;
                    var pressable = element.TryGetCurrentPattern(InvokePattern.Pattern, out _);
                    if (!pressable && info.ControlType != ControlType.ListItem && info.ControlType != ControlType.TabItem) continue;
                    var box = info.BoundingRectangle;
                    if (box.IsEmpty || found.Any(f => f.Element.Equals(element))) break;
                    found.Add(new GazeThing
                    {
                        Element = element, Frame = new(box.X, box.Y, box.Width, box.Height), Name = info.Name, Pressable = pressable,
                        InExplorer = info.ClassName is "UIItem" or "ListViewItem" && Desktop.FrontIs("explorer"),
                    });
                    break;
                }
            }
            catch (Exception e) when (e is ElementNotAvailableException or InvalidOperationException or System.Runtime.InteropServices.COMException) { }
        }
        return found;
    }
}

/// A ring around what was picked, so a wrong guess is seen and not just felt.
internal static class GazeRing
{
    public static async Task Show(GazeBox box)
    {
        var window = Overlay.Make();
        window.Content = new Border { BorderBrush = Brushes.Orange, BorderThickness = new(4), CornerRadius = new(10) };
        window.SourceInitialized += (s, _) => Native.SetWindowPos(new WindowInteropHelper((Window)s!).Handle, new IntPtr(-1), (int)box.X - 6, (int)box.Y - 6, (int)box.Width + 12, (int)box.Height + 12, 0x0010 | 0x0040);
        window.Show();
        await Task.Delay(700);
        window.Close();
    }
}

/// Nine dots, about 1.3 s each; Esc cancels. Returns the samples, or null.
internal static class GazeCalibration
{
    public static async Task<List<GazeSample>?> Run(IEyeSource source, CancellationToken cancel)
    {
        var screen = System.Windows.Forms.Screen.PrimaryScreen!.Bounds;
        var dot = new Ellipse { Width = 36, Height = 36, Fill = Brushes.Orange };
        var canvas = new Canvas { Background = Brushes.Black };
        canvas.Children.Add(dot);
        var window = new Window { WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, Topmost = true, Content = canvas, Background = Brushes.Black, ShowInTaskbar = false, Title = "OpenClick eye tracking" };
        var cancelled = false;
        window.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Escape) cancelled = true; };
        window.SourceInitialized += (s, _) => Native.SetWindowPos(new WindowInteropHelper((Window)s!).Handle, new IntPtr(-1), screen.X, screen.Y, screen.Width, screen.Height, 0x0040);
        window.Show();
        window.Activate();
        var samples = new List<GazeSample>();
        var scale = VisualTreeHelper.GetDpi(window);
        try
        {
            foreach (var fy in new[] { 0.1, 0.5, 0.9 })
                foreach (var fx in new[] { 0.1, 0.5, 0.9 })
                {
                    var at = new GazePoint(screen.X + screen.Width * fx, screen.Y + screen.Height * fy);
                    Canvas.SetLeft(dot, screen.Width * fx / scale.DpiScaleX - 18);
                    Canvas.SetTop(dot, screen.Height * fy / scale.DpiScaleY - 18);
                    await Task.Delay(500, cancel);   // time to find it
                    for (var i = 0; i < 16 && !cancelled; i++)
                    {
                        await Task.Delay(50, cancel);
                        if (source.Recent(0.1).LastOrDefault() is { } numbers) samples.Add(new(numbers, at));
                    }
                    if (cancelled) return null;
                }
        }
        finally { window.Close(); }
        return samples;
    }
}
