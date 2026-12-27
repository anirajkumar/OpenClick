using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using OpenClick.Core;

namespace OpenClick;

public partial class Hud : Window
{
    private string? message;
    private DateTime until, since, shownAt = DateTime.UtcNow;
    private DateTime? pointerOn, pointerOff = DateTime.UtcNow;
    private bool passing, folded, dragged;
    private System.Windows.Point downAt;
    private HudStyle style = HudStyle.Aura;
    private bool big;
    private HashSet<HudPart> hidden = [];
    private (double X, double Y)? placed;
    public event Action? Tapped;
    /// Where an Orbit or Buddy was left.
    public event Action<double, double>? Moved;

    public Hud()
    {
        InitializeComponent();
        SourceInitialized += (_, _) => Overlay.Float(this, passing);
        SizeChanged += (_, _) => Place();
        Bar.MouseLeftButtonDown += (_, e) => { downAt = e.GetPosition(this); dragged = false; };
        Bar.MouseMove += (_, e) =>
        {
            if (e.LeftButton != MouseButtonState.Pressed || !style.Movable() || dragged) return;
            var now = e.GetPosition(this);
            if (Math.Abs(now.X - downAt.X) + Math.Abs(now.Y - downAt.Y) < 6) return;
            dragged = true;
            try { DragMove(); } catch (InvalidOperationException) { }
            placed = (Left, Top);
            Moved?.Invoke(Left, Top);
        };
        Bar.MouseLeftButtonUp += (_, _) => { if (!dragged) Tapped?.Invoke(); dragged = false; };
        for (var i = 0; i < 6; i++)
            Bars.Children.Add(new Rectangle { Width = 3, Height = 4, RadiusX = 1.5, RadiusY = 1.5, Margin = new(1, 0, 1, 0), Fill = (Brush)FindResource("Brand") });
    }

    /// The look, the size, what is hidden from the big one, and where a floating one was left.
    public void Configure(HudStyle look, bool large, HashSet<HudPart> hide, (double X, double Y)? at)
    {
        (style, big, hidden, placed) = (look, large, hide, at);
        folded = false;
        Bar.CornerRadius = look switch { HudStyle.Aura => new(0, 0, 26, 26), HudStyle.Orbit => new(40), HudStyle.Buddy => new(20), _ => new(26) };
        Bar.Margin = look == HudStyle.Aura ? new(14, 0, 14, 14) : new(14);
        Bar.BorderThickness = look == HudStyle.Aura ? new(0, 0, 0, 2) : new(1.5);
        Glow.BlurRadius = look == HudStyle.Aura ? 30 : 14;
        Bar.Cursor = look.Movable() ? Cursors.SizeAll : Cursors.Hand;
        Place();
    }

    private void Place()
    {
        var area = SystemParameters.WorkArea;   // never over the taskbar
        if (placed is { } p) { Left = Math.Min(Math.Max(p.X, area.Left), Math.Max(area.Left, area.Right - ActualWidth)); Top = Math.Min(Math.Max(p.Y, area.Top), Math.Max(area.Top, area.Bottom - ActualHeight)); }
        else if (style.Movable()) { Left = area.Right - ActualWidth - 20; Top = area.Top + 20; }
        else { Left = area.Left + (area.Width - ActualWidth) / 2; Top = area.Top; }
    }

    public void Say(string text, int? seconds = null)
    {
        message = text;
        until = seconds is { } s ? DateTime.UtcNow.AddSeconds(s) : DateTime.MaxValue;
    }

    public void Clear() => message = null;

    /// Called many times a second. Shown only while the main window is away; idle is what to say when there is no news.
    /// 'stage' (0 heard .. 3 done) and 'asked' feed the big one; 'fullScreen': another app fills the screen.
    internal void Update(bool away, string? idle, Color colour, bool listening, bool running, bool speaking, string? said = null, int? stage = null, string? asked = null, bool fullScreen = false)
    {
        if (DateTime.UtcNow > until) message = null;
        // While a reply is spoken the bar follows it, and stays until it ends.
        if (listening) said = null;
        var text = said ?? message ?? idle;
        var waiting = !listening && !running && !speaking && message == null && said == null;
        // Out of the way of a film or a presentation, unless it has something to say.
        if (!away || text == null || fullScreen && waiting)
        {
            if (IsVisible) Hide();
            return;
        }
        var now = DateTime.UtcNow;
        if (Bar.IsMouseOver) { pointerOn ??= now; pointerOff = null; } else { pointerOff ??= now; pointerOn = null; }
        var fold = style.Folds() && HudFold.Next(folded, waiting, pointerOn is { } on ? (now - on).TotalSeconds : null, pointerOff is { } off ? (now - off).TotalSeconds : null, (now - shownAt).TotalSeconds);
        if (fold != folded) { folded = fold; Fold(); }
        // Orbit waits as a ring round the mascot, with no words.
        var ring = style == HudStyle.Orbit && waiting;
        Line.Visibility = ring ? Visibility.Collapsed : Visibility.Visible;
        GlyphBox.Visibility = ring ? Visibility.Collapsed : Visibility.Visible;
        Bar.Width = folded ? 140 : style == HudStyle.Orbit && waiting ? 74 : style == HudStyle.Buddy ? 300 : style == HudStyle.Aura ? 480 : 360;
        var one = Ticker.Plain(text);
        if (Message.Text != one) { Message.Text = one; since = now; Line.ScrollToHorizontalOffset(0); }
        // While you speak the newest words stay in view; a reply scrolls through once.
        if (!folded && (listening || said != null)) { Line.UpdateLayout(); Line.ScrollToRightEnd(); }
        else if (!folded)
        {
            Line.ScrollToHorizontalOffset(Ticker.Offset((now - since).TotalSeconds, Line.ScrollableWidth));
            if (message != null && until != DateTime.MaxValue && since.AddSeconds(Ticker.Duration(Line.ScrollableWidth)) is var read && read > until) until = read;
        }
        Glyph.Text = listening || running || speaking ? "\uE71A" : "\uE720";
        var brush = new SolidColorBrush(colour);
        Ring.Stroke = Pulse.Stroke = brush;
        var p = Environment.TickCount64 / 800.0 % 1;
        Grow.ScaleX = Grow.ScaleY = 1 + p * .45;
        Pulse.Opacity = listening || running || speaking ? (1 - p) * .8 : 0;
        Bars.Visibility = listening && !folded ? Visibility.Visible : Visibility.Collapsed;
        for (var i = 0; i < Bars.Children.Count; i++)
            ((FrameworkElement)Bars.Children[i]).Height = 5 + Math.Abs(Math.Sin(Environment.TickCount64 / 140.0 + i * .9)) * 13;
        Extras(running, stage, asked);
        // While a task runs its clicks must reach the app underneath; Esc or moving the mouse stops it.
        if (passing != running) { passing = running; if (IsVisible) Overlay.Float(this, running); }
        if (IsVisible) return;
        shownAt = now;
        Show();
        Overlay.Float(this, passing);
        var soon = TimeSpan.FromMilliseconds(320);
        BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, soon));
        Slide.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(-26, 0, soon) { EasingFunction = new BackEase { EasingMode = EasingMode.EaseOut } });
    }

    /// A thin line while it only waits, so what is under it can be used; it opens when the pointer rests on it.
    private void Fold()
    {
        Row.Visibility = folded ? Visibility.Collapsed : Visibility.Visible;
        Bar.Height = folded ? 6 : double.NaN;
        Bar.Padding = folded ? new(0) : new(8, 6, 10, 6);
    }

    /// The big one: what you said, how far it has got, and the Esc notice. Right-click hides any of them.
    private void Extras(bool running, int? stage, string? asked)
    {
        var showAsk = big && !folded && !hidden.Contains(HudPart.Said) && !string.IsNullOrWhiteSpace(asked);
        var showStage = big && !folded && !hidden.Contains(HudPart.Progress) && stage is not null;
        var showHint = big && !folded && !hidden.Contains(HudPart.Hint) && running;
        AskText.Visibility = showAsk ? Visibility.Visible : Visibility.Collapsed;
        StageText.Visibility = showStage ? Visibility.Visible : Visibility.Collapsed;
        HintText.Visibility = showHint ? Visibility.Visible : Visibility.Collapsed;
        Extra.Visibility = showAsk || showStage || showHint ? Visibility.Visible : Visibility.Collapsed;
        if (showAsk) AskText.Text = "“" + Ticker.Plain(asked!) + "”";
        if (showStage) StageText.Text = string.Join("   ", HudContent.Stages.Select((s, i) => (i == stage ? "● " : "○ ") + s));
        if (showHint) HintText.Text = "Press Esc to stop";
    }
}
