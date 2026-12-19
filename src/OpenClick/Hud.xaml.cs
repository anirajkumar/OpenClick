using System;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using OpenClick.Core;

namespace OpenClick;

public partial class Hud : Window
{
    private string? message;
    private DateTime until, since;
    private bool passing;
    public event Action? Tapped;

    public Hud()
    {
        InitializeComponent();
        SourceInitialized += (_, _) => Overlay.Float(this, passing);
        SizeChanged += (_, _) => { Left = (SystemParameters.PrimaryScreenWidth - ActualWidth) / 2; Top = 0; };
        Bar.MouseLeftButtonUp += (_, _) => Tapped?.Invoke();
        for (var i = 0; i < 6; i++)
            Bars.Children.Add(new Rectangle { Width = 3, Height = 4, RadiusX = 1.5, RadiusY = 1.5, Margin = new(1, 0, 1, 0), Fill = (Brush)FindResource("Brand") });
    }

    public void Say(string text, int? seconds = null)
    {
        message = text;
        until = seconds is { } s ? DateTime.UtcNow.AddSeconds(s) : DateTime.MaxValue;
    }

    public void Clear() => message = null;

    /// Called many times a second. Shown only while the main window is away; idle is what to say when there is no news.
    internal void Update(bool away, string? idle, Color colour, bool listening, bool running, bool speaking, string? said = null)
    {
        if (DateTime.UtcNow > until) message = null;
        // While a reply is spoken the bar follows it, and stays until it ends.
        if (listening) said = null;
        var text = said ?? message ?? idle;
        if (!away || text == null)
        {
            if (IsVisible) Hide();
            return;
        }
        var one = Ticker.Plain(text);
        if (Message.Text != one) { Message.Text = one; since = DateTime.UtcNow; Line.ScrollToHorizontalOffset(0); }
        // While you speak the newest words stay in view; a reply scrolls through once.
        if (listening || said != null) { Line.UpdateLayout(); Line.ScrollToRightEnd(); }
        else
        {
            Line.ScrollToHorizontalOffset(Ticker.Offset((DateTime.UtcNow - since).TotalSeconds, Line.ScrollableWidth));
            if (message != null && until != DateTime.MaxValue && since.AddSeconds(Ticker.Duration(Line.ScrollableWidth)) is var read && read > until) until = read;
        }
        Glyph.Text = listening || running || speaking ? "\uE71A" : "\uE720";
        var brush = new SolidColorBrush(colour);
        Ring.Stroke = Pulse.Stroke = brush;
        var p = Environment.TickCount64 / 800.0 % 1;
        Grow.ScaleX = Grow.ScaleY = 1 + p * .45;
        Pulse.Opacity = listening || running || speaking ? (1 - p) * .8 : 0;
        Bars.Visibility = listening ? Visibility.Visible : Visibility.Collapsed;
        for (var i = 0; i < Bars.Children.Count; i++)
            ((FrameworkElement)Bars.Children[i]).Height = 5 + Math.Abs(Math.Sin(Environment.TickCount64 / 140.0 + i * .9)) * 13;
        // While a task runs its clicks must reach the app underneath; Esc or moving the mouse stops it.
        if (passing != running) { passing = running; if (IsVisible) Overlay.Float(this, running); }
        if (IsVisible) return;
        Show();
        Overlay.Float(this, passing);
        var soon = TimeSpan.FromMilliseconds(320);
        BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, soon));
        Slide.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(-26, 0, soon) { EasingFunction = new BackEase { EasingMode = EasingMode.EaseOut } });
    }
}
