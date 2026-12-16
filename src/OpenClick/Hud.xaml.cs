using System;
using System.Windows;
using System.Windows.Threading;

namespace OpenClick;

public partial class Hud : Window
{
    private readonly DispatcherTimer hide = new();

    public Hud()
    {
        InitializeComponent();
        hide.Tick += (_, _) => { hide.Stop(); Hide(); };
        Overlay.ClickThrough(this);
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
