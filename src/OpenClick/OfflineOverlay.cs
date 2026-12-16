// A card with a worried mascot while there is no internet, and a happy one when it returns.
// It never takes focus or clicks.
using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using System.Windows.Threading;
using Windows.Networking.Connectivity;

namespace OpenClick;

internal sealed class OfflineOverlay
{
    private readonly Action<string> say;
    private readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    private Window? window;
    private CancellationTokenSource? change;
    private bool shownOffline;

    public OfflineOverlay(Action<string> say)
    {
        this.say = say;
        NetworkInformation.NetworkStatusChanged += _ => dispatcher.BeginInvoke(() => _ = Update());
        _ = Update();
    }

    private static bool Online()
    {
        try { return NetworkInformation.GetInternetConnectionProfile()?.GetNetworkConnectivityLevel() == NetworkConnectivityLevel.InternetAccess; }
        catch (Exception) { return true; }   // when unsure, stay out of the way
    }

    private async Task Update()
    {
        change?.Cancel();
        var mine = change = new CancellationTokenSource();
        try
        {
            await Task.Delay(2000, mine.Token);   // ignore a blink while switching networks
            var online = Online();
            if (online != shownOffline) return;   // nothing new
            shownOffline = !online;
            Show(online);
            say(online ? "We're back online." : "We're offline.");
            if (!online) return;
            await Task.Delay(2500, mine.Token);
            window?.Close();
            window = null;
        }
        catch (OperationCanceledException)
        {
            if (!shownOffline && Online()) { window?.Close(); window = null; }
        }
    }

    private void Show(bool online)
    {
        window?.Close();
        var colour = new SolidColorBrush(online ? Color.FromRgb(0x4C, 0xD9, 0x64) : Color.FromRgb(0xFF, 0x59, 0x80));
        var art = new Grid { Height = 120 };
        for (var i = 0; i < 3; i++)
        {
            var scale = new ScaleTransform(0.8, 0.8);
            var ring = new Ellipse { Width = 62, Height = 62, Stroke = colour, StrokeThickness = 2, RenderTransform = scale, RenderTransformOrigin = new(0.5, 0.5), Opacity = 0 };
            art.Children.Add(ring);
            var begin = TimeSpan.FromSeconds(i * 0.6);
            var grow = new DoubleAnimation(0.8, 1.9, TimeSpan.FromSeconds(1.8)) { BeginTime = begin, RepeatBehavior = RepeatBehavior.Forever };
            scale.BeginAnimation(ScaleTransform.ScaleXProperty, grow);
            scale.BeginAnimation(ScaleTransform.ScaleYProperty, grow);
            ring.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.8, 0, TimeSpan.FromSeconds(1.8)) { BeginTime = begin, RepeatBehavior = RepeatBehavior.Forever });
        }
        var mascot = new Mascot { Width = 70, Height = 70 };
        if (!online) mascot.Sad();
        art.Children.Add(mascot);
        var icon = new TextBlock
        {
            Text = "", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"), FontSize = 24, Foreground = colour,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new(100, 14, 0, 0),
        };
        if (!online) icon.BeginAnimation(UIElement.OpacityProperty,
            new DoubleAnimation(1, 0.3, TimeSpan.FromSeconds(0.8)) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
        art.Children.Add(icon);

        var words = new StackPanel();
        words.Children.Add(art);
        words.Children.Add(new TextBlock { Text = online ? "Back online" : "You're offline", FontSize = 18, FontWeight = FontWeights.Bold, TextAlignment = TextAlignment.Center });
        words.Children.Add(new TextBlock
        {
            // Windows dictation needs the internet, so voice is not offered here.
            Text = online ? "Ready when you are." : "Turn Wi-Fi on from the taskbar, or type “turn on Wi-Fi” in OpenClick.",
            FontSize = 12, Opacity = 0.75, TextAlignment = TextAlignment.Center, Margin = new(0, 6, 0, 0),
        });
        window = Overlay.Make();
        window.Width = 300;
        window.SizeToContent = SizeToContent.Height;
        window.Foreground = Brushes.White;
        window.FontFamily = new FontFamily("Segoe UI");
        window.Content = new Border
        {
            Child = words, Padding = new(16), CornerRadius = new(24), BorderThickness = new(1),
            BorderBrush = (Brush)Application.Current.Resources["Brand"], Background = new SolidColorBrush(Color.FromArgb(0xF2, 0x14, 0x12, 0x21)),
        };
        window.Left = SystemParameters.WorkArea.Right - 320;
        window.Top = SystemParameters.WorkArea.Bottom - 280;
        window.Show();
    }
}
