// The day-ahead card: small, with the mascot reading what is on today. Buttons: Stop reading, Read again, Got it.
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using OpenClick.Core;

namespace OpenClick;

internal sealed class DayCard : Window
{
    private readonly StackPanel rows = new();
    private readonly List<Border> marks = [];
    private readonly TextBlock heading = new() { Foreground = Brushes.White, FontWeight = FontWeights.SemiBold, FontSize = 13, TextWrapping = TextWrapping.Wrap, Margin = new(0, 0, 0, 6) };
    public event Action? Stop, Again, Closing_;

    public DayCard()
    {
        WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent; Topmost = true; ShowInTaskbar = false;
        ShowActivated = false; ResizeMode = ResizeMode.NoResize; SizeToContent = SizeToContent.WidthAndHeight; FontFamily = new("Segoe UI");
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Margin = new(0, 8, 0, 0) };
        foreach (var (title, act) in new (string, Action)[] { ("Stop reading", () => Stop?.Invoke()), ("Read again", () => Again?.Invoke()), ("Got it", () => Closing_?.Invoke()) })
        {
            var b = new Button { Content = title, Margin = new(0, 0, 6, 0), Padding = new(10, 3, 10, 3) };
            b.Click += (_, _) => act();
            buttons.Children.Add(b);
        }
        var body = new StackPanel { Width = 290 };
        body.Children.Add(heading);
        body.Children.Add(rows);
        body.Children.Add(buttons);
        var card = new DockPanel();
        card.Children.Add(new Mascot { Width = 40, Height = 40, Margin = new(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Top });
        card.Children.Add(body);
        Content = new Border
        {
            Margin = new(14), Padding = new(12), CornerRadius = new(16), Background = (Brush)Application.Current.FindResource("Night"),
            BorderBrush = (Brush)Application.Current.FindResource("Brand"), BorderThickness = new(1.2), Child = card,
            Effect = new System.Windows.Media.Effects.DropShadowEffect { Color = Color.FromRgb(0xFF, 0x8C, 0x33), BlurRadius = 14, ShadowDepth = 2, Opacity = .35 },
        };
        SourceInitialized += (_, _) => { Overlay.Float(this, false); Place(); };
        SizeChanged += (_, _) => Place();
    }

    private void Place()
    {
        var area = SystemParameters.WorkArea;   // never over the taskbar
        Left = area.Right - ActualWidth - 10;
        Top = area.Bottom - ActualHeight - 10;
    }

    public void Fill(string greeting, IReadOnlyList<DayAhead.Line> lines)
    {
        heading.Text = greeting;
        rows.Children.Clear();
        marks.Clear();
        foreach (var line in lines)
        {
            if (line.Row is not { } row) continue;
            var text = new TextBlock { Text = line.Text, Foreground = Brushes.White, FontSize = 12, TextWrapping = TextWrapping.Wrap };
            var mark = new Border { Padding = new(6, 3, 6, 3), CornerRadius = new(6), Child = text, Margin = new(0, 0, 0, 2) };
            marks.Add(mark);
            rows.Children.Add(mark);
        }
    }

    /// The row being read, or none.
    public void Reading(int? row)
    {
        for (var i = 0; i < marks.Count; i++) marks[i].Background = i == row ? new SolidColorBrush(Color.FromArgb(0x40, 0xFF, 0x8C, 0x33)) : Brushes.Transparent;
    }
}
