// A due reminder or a running timer while the main window is away: the mascot with the words in a speech bubble above it.
using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;

namespace OpenClick;

internal sealed class ReminderBubble : Window
{
    public readonly TextBlock Words = new() { TextWrapping = TextWrapping.Wrap, FontSize = 15, FontWeight = FontWeights.Bold, Foreground = Brushes.Black, MaxWidth = 280 };

    private readonly MascotView face = new() { Width = 90, Height = 90, Background = Brushes.Transparent, Cursor = Cursors.SizeAll };

    public void Jump() => face.Jump();

    public ReminderBubble(Action clear, Action open, bool use3D)
    {
        Title = "OpenClick reminder";
        WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent; ResizeMode = ResizeMode.NoResize;
        Topmost = true; ShowInTaskbar = false; ShowActivated = false; SizeToContent = SizeToContent.WidthAndHeight;
        // Left out of the screenshots a task takes.
        SourceInitialized += (_, _) => Native.SetWindowDisplayAffinity(new WindowInteropHelper(this).Handle, 0x11);

        var bubble = new Border { Background = Brushes.White, CornerRadius = new CornerRadius(16), Padding = new Thickness(14), Child = Words, Cursor = Cursors.Hand, ToolTip = "Click to clear" };
        bubble.MouseLeftButtonUp += (_, _) => clear();
        var tail = new Polygon { Fill = Brushes.White, Points = [new(0, 0), new(18, 0), new(9, 12)], HorizontalAlignment = HorizontalAlignment.Center };
        face.Use(use3D);
        face.Mood = "happy";
        // Dragging the mascot takes the bubble with it.
        // A click without a drag opens the window.
        face.PreviewMouseLeftButtonDown += (_, _) =>
        {
            var (left, top) = (Left, Top);
            DragMove();
            if (left == Left && top == Top) open();
        };
        var stack = new StackPanel();
        stack.Children.Add(bubble);
        stack.Children.Add(tail);
        stack.Children.Add(face);
        Content = stack;
        // With nothing to say it is only the floating mascot.
        var words = System.ComponentModel.DependencyPropertyDescriptor.FromProperty(TextBlock.TextProperty, typeof(TextBlock));
        bubble.Visibility = tail.Visibility = Visibility.Collapsed;
        words.AddValueChanged(Words, (_, _) => bubble.Visibility = tail.Visibility = Words.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible);

        // Bottom right, growing upwards.
        SizeChanged += (_, e) =>
        {
            var area = SystemParameters.WorkArea;
            if (e.PreviousSize.Height == 0) { Left = area.Right - ActualWidth - 16; Top = area.Bottom - ActualHeight - 16; }
            else Top = Math.Max(area.Top, Top - (e.NewSize.Height - e.PreviousSize.Height));
        };
    }
}
