// The mascot floating over everything, as on the Mac: drag it anywhere, click to talk. A due reminder or a running
// timer sits in a bubble above it while the main window is away.
using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;

namespace OpenClick;

internal sealed class FloatingMascot : Window
{
    private readonly TextBlock words = new() { TextWrapping = TextWrapping.Wrap, FontSize = 15, FontWeight = FontWeights.Bold, Foreground = Brushes.Black, MaxWidth = 280, TextAlignment = TextAlignment.Center };
    private readonly Border bubble;
    private readonly Polygon tail = new() { Fill = Brushes.White, Points = [new(0, 0), new(18, 0), new(9, 12)], HorizontalAlignment = HorizontalAlignment.Center };
    private readonly MascotView face = new() { Width = 84, Height = 84, Background = Brushes.Transparent, Cursor = Cursors.Hand };
    private readonly Ellipse ring = new() { Stroke = new SolidColorBrush(Color.FromRgb(0xFF, 0x59, 0x80)), StrokeThickness = 2, Opacity = 0 };
    private readonly ScaleTransform grow = new(1, 1, 45, 45);
    /// Where the mascot stands: its bottom middle, so a bubble can come and go above it.
    private Point stand;
    private bool passing;

    public void Jump() => face.Jump();

    public FloatingMascot(Point? saved, bool use3D, Action tapped, Action clear, Action<Point> moved)
    {
        Title = "OpenClick mascot";
        WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent; ResizeMode = ResizeMode.NoResize;
        Topmost = true; ShowInTaskbar = false; ShowActivated = false; SizeToContent = SizeToContent.WidthAndHeight;
        // Never takes the keyboard, and is left out of the screenshots sent to the AI.
        SourceInitialized += (_, _) => Overlay.Float(this, false);

        bubble = new Border { Background = Brushes.White, BorderBrush = (Brush)Application.Current.Resources["Brand"], BorderThickness = new(2), CornerRadius = new(18), Padding = new(14), Child = words, Cursor = Cursors.Hand, ToolTip = "Click to clear" };
        bubble.MouseLeftButtonUp += (_, _) => clear();
        bubble.Visibility = tail.Visibility = Visibility.Collapsed;
        face.Use(use3D);
        face.ToolTip = "Click to talk. Drag to move.";
        // A press without a drag is a click.
        face.PreviewMouseLeftButtonDown += (_, _) =>
        {
            var (left, top) = (Left, Top);
            DragMove();
            if (Math.Abs(Left - left) + Math.Abs(Top - top) < 4) { tapped(); return; }
            stand = new(Left + ActualWidth / 2, Top + ActualHeight);
            moved(stand);
        };
        ring.Width = ring.Height = 90;
        ring.RenderTransform = grow;
        var body = new Grid { Width = 120, Height = 120 };
        body.Children.Add(ring);
        body.Children.Add(face);
        var stack = new StackPanel();
        stack.Children.Add(bubble);
        stack.Children.Add(tail);
        stack.Children.Add(body);
        Content = stack;

        var screens = new Rect(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop, SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
        var area = SystemParameters.WorkArea;
        // A place saved on a screen that has since gone is not used.
        stand = saved is { } p && screens.Contains(p) ? p : new(area.Right - 84, area.Bottom - 16);
        SizeChanged += (_, _) =>
        {
            Left = stand.X - ActualWidth / 2;
            Top = Math.Max(screens.Top, stand.Y - ActualHeight);
        };
    }

    public void Say(string text)
    {
        words.Text = text;
        bubble.Visibility = tail.Visibility = text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    /// Mood and pulse ring; while a task runs, clicks go straight through so it can't get in the way.
    public void Update(string mood, bool listening, bool running)
    {
        face.Mood = mood;
        var p = Environment.TickCount64 / 700.0 % 1;
        grow.ScaleX = grow.ScaleY = .9 + p * .4;
        ring.Opacity = listening ? (1 - p) * .9 : 0;
        if (passing == running) return;
        passing = running;
        Opacity = running ? .55 : 1;
        Overlay.Float(this, running);
    }
}
