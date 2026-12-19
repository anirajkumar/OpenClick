// What Guard mode shows: the ten second countdown ring and the greeter's cover, as in the Mac's GuardControl.swift.
using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;

namespace OpenClick;

/// A big number in the middle of the screen that doesn't get in your way.
internal sealed class GuardCountdownWindow : Window
{
    private const double Ring = 232, Thick = 10;
    private readonly Ellipse left = new() { Width = Ring, Height = Ring, StrokeThickness = Thick, StrokeDashCap = PenLineCap.Round };
    private readonly TextBlock number = new() { FontSize = 90, FontWeight = FontWeights.ExtraBold, Foreground = Brushes.White, HorizontalAlignment = System.Windows.HorizontalAlignment.Center };

    public GuardCountdownWindow()
    {
        (WindowStyle, AllowsTransparency, Background, Topmost, ShowInTaskbar, ShowActivated) = (WindowStyle.None, true, Brushes.Transparent, true, false, false);
        (Width, Height, WindowStartupLocation, Title) = (260, 260, WindowStartupLocation.CenterScreen, "OpenClick Guard countdown");
        left.Stroke = (Brush)Application.Current.Resources["Brand"];
        left.RenderTransform = new RotateTransform(-90, Ring / 2, Ring / 2);
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(number);
        words.Children.Add(new TextBlock { Text = "ARMING", FontSize = 12, FontWeight = FontWeights.Bold, Foreground = Brushes.LightGray, HorizontalAlignment = System.Windows.HorizontalAlignment.Center });
        var all = new Grid();
        all.Children.Add(new Ellipse { Fill = new SolidColorBrush(Color.FromArgb(0xD1, 0, 0, 0)) });
        all.Children.Add(new Ellipse { Width = Ring, Height = Ring, Stroke = new SolidColorBrush(Color.FromArgb(0x1F, 255, 255, 255)), StrokeThickness = Thick });
        all.Children.Add(left);
        all.Children.Add(words);
        Content = all;
        // Clicks go straight through to your work.
        SourceInitialized += (_, _) =>
        {
            var handle = new WindowInteropHelper(this).Handle;
            Native.SetWindowLongPtr(handle, -20, Native.GetWindowLongPtr(handle, -20) | 0x20 | 0x08000000 | 0x80);
        };
    }

    public void Count(int seconds)
    {
        number.Text = seconds.ToString();
        var round = Math.PI * (Ring - Thick) / Thick;   // dash lengths are in stroke widths
        left.StrokeDashArray = new DoubleCollection { round * seconds / 10, round };
    }
}

/// The greeter: header, live clock, radar rings round the mascot and what it says.
internal sealed class GuardGreeter : StackPanel
{
    private readonly TextBlock clock = Words("", 54, Brushes.White, FontWeights.Thin);
    private readonly TextBlock status = Words("Camera on. Smile.", 14, Brushes.Gray, FontWeights.SemiBold);
    private readonly Mascot mascot = new() { Height = 160 };
    public TextBlock Line { get; } = Words("", 30, Brushes.White, FontWeights.Bold);

    private static TextBlock Words(string text, double size, Brush ink, FontWeight weight) => new()
    {
        Text = text, FontSize = size, Foreground = ink, FontWeight = weight, TextWrapping = TextWrapping.Wrap,
        TextAlignment = TextAlignment.Center, HorizontalAlignment = System.Windows.HorizontalAlignment.Center,
    };

    public GuardGreeter(string greeting)
    {
        var brand = (Brush)Application.Current.Resources["Brand"];
        Children.Add(Words("G U A R D   M O D E", 15, brand, FontWeights.ExtraBold));
        Children.Add(clock);
        var radar = new Grid { Height = 340, Width = 340 };
        for (var i = 0; i < 3; i++)
        {
            var grow = new ScaleTransform(1, 1);
            var ring = new Ellipse { Width = 170, Height = 170, Stroke = brand, StrokeThickness = 2, Opacity = 0, RenderTransform = grow, RenderTransformOrigin = new(0.5, 0.5) };
            DoubleAnimation Forever(double from, double to) => new(from, to, TimeSpan.FromSeconds(2.4))
            { BeginTime = TimeSpan.FromSeconds(i * 0.8), RepeatBehavior = RepeatBehavior.Forever };
            grow.BeginAnimation(ScaleTransform.ScaleXProperty, Forever(1, 2));
            grow.BeginAnimation(ScaleTransform.ScaleYProperty, Forever(1, 2));
            ring.BeginAnimation(OpacityProperty, Forever(0.8, 0));
            radar.Children.Add(ring);
        }
        radar.Children.Add(mascot);
        Children.Add(radar);
        Line.Text = greeting;
        Line.MaxWidth = 700;
        Children.Add(Line);
        var dot = new Ellipse { Width = 9, Height = 9, Fill = Brushes.Red, Margin = new(0, 0, 8, 0) };
        dot.BeginAnimation(OpacityProperty, new DoubleAnimation(1, 0.2, TimeSpan.FromSeconds(0.8)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
        var camera = new StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, HorizontalAlignment = System.Windows.HorizontalAlignment.Center, Margin = new(0, 24, 0, 0) };
        camera.Children.Add(dot);
        camera.Children.Add(status);
        Children.Add(camera);
        Update(0);
    }

    public void Update(int caught)
    {
        clock.Text = DateTime.Now.ToString("T");
        if (caught > 0) { mascot.Sad(); status.Text = $"{caught} caught touching · camera on"; }
        else mascot.Happy();
    }
}
