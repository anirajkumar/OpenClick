using System;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;

namespace OpenClick;

public partial class Hud : Window
{
    private readonly DispatcherTimer hide = new();

    public Hud()
    {
        InitializeComponent();
        hide.Tick += (_, _) => { hide.Stop(); Hide(); };
        SourceInitialized += (_, _) =>
        {
            var handle = new WindowInteropHelper(this).Handle;
            const int extendedStyle = -20;
            // transparent to clicks, never takes focus, not in Alt+Tab
            Native.SetWindowLongPtr(handle, extendedStyle, Native.GetWindowLongPtr(handle, extendedStyle) | 0x20 | 0x08000000 | 0x80);
            Native.SetWindowDisplayAffinity(handle, 0x11);   // not in screenshots
        };
        SizeChanged += (_, _) => { Left = (SystemParameters.PrimaryScreenWidth - ActualWidth) / 2; Top = 8; };
    }

    public void Say(string text, int? seconds = null)
    {
        hide.Stop();
        Message.Text = text;
        Show();
        if (seconds is { } s) { hide.Interval = TimeSpan.FromSeconds(s); hide.Start(); }
    }
}
