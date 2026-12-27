// The floating HUD's look and size, the tray icon's toggle, and "Hide OpenClick from screen sharing".
using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    private string hudAsk = "";
    private long sharedAt, fullAt;
    private bool fullNow, syncingHud;
    private IntPtr previousFront;
    private DateTime toggledAt;

    public HudStyle HudNow => HudStyles.From(settings.HudStyle);
    public bool HudIsBig => settings.HudBig;

    private bool FullScreenNow()
    {
        // Asked of Windows twice a second, not every frame.
        if (Environment.TickCount64 - fullAt > 500) { fullAt = Environment.TickCount64; fullNow = Desktop.FullScreenApp(); }
        return fullNow;
    }

    private void ApplyHud()
    {
        hud.Configure(HudNow, settings.HudBig, HudParts.Hidden(settings.HudHidden), settings.HudX is { } x && settings.HudY is { } y ? (x, y) : null);
        Overlay.HideFromSharing = settings.HideFromSharing;
        Overlay.Reapply();
    }

    private void SyncHud()
    {
        syncingHud = true;
        if (HudStyleBox.Items.Count == 0) foreach (var s in Enum.GetValues<HudStyle>()) HudStyleBox.Items.Add($"{s.Title()} · {s.About()}");
        HudStyleBox.SelectedIndex = (int)HudNow;
        HudBigBox.IsChecked = settings.HudBig;
        ShareBox.IsChecked = settings.HideFromSharing;
        syncingHud = false;
    }

    public void SetHudStyle(HudStyle style) { settings.HudStyle = style.ToString().ToLowerInvariant(); settings.Save(); ApplyHud(); SyncHud(); }
    public void SetHudBig(bool on) { settings.HudBig = on; settings.Save(); ApplyHud(); SyncHud(); }

    private void HudStyleChanged(object sender, SelectionChangedEventArgs e) { if (!syncingHud && IsLoaded && HudStyleBox.SelectedIndex >= 0) SetHudStyle((HudStyle)HudStyleBox.SelectedIndex); }
    private void HudBigClicked(object sender, RoutedEventArgs e) => SetHudBig(HudBigBox.IsChecked == true);

    private void ShareClicked(object sender, RoutedEventArgs e)
    {
        settings.HideFromSharing = ShareBox.IsChecked == true;
        settings.Save();
        ApplyHud();
    }

    /// Style, size and which parts of the big one show: on the bar's right-click menu.
    private void AddHudItems(ContextMenu menu)
    {
        menu.Items.Add(new Separator());
        var styles = menu.Items.Count;
        foreach (var style in Enum.GetValues<HudStyle>())
        {
            var item = new MenuItem { Header = style.Title(), Tag = style };
            item.Click += (_, _) => SetHudStyle(style);
            menu.Items.Add(item);
        }
        var size = new MenuItem { Header = "Big" };
        size.Click += (_, _) => SetHudBig(!settings.HudBig);
        menu.Items.Add(size);
        var parts = new MenuItem { Header = "Show in the big one" };
        foreach (var part in Enum.GetValues<HudPart>())
        {
            var item = new MenuItem { Header = part.Title(), Tag = part };
            item.Click += (_, _) => { settings.HudHidden = HudParts.Toggled(part, settings.HudHidden); settings.Save(); ApplyHud(); };
            parts.Items.Add(item);
        }
        menu.Items.Add(parts);
        menu.Opened += (_, _) =>
        {
            foreach (var item in menu.Items.OfType<MenuItem>().Where(i => i.Tag is HudStyle)) item.IsChecked = (HudStyle)item.Tag == HudNow;
            size.IsChecked = settings.HudBig;
            parts.IsEnabled = settings.HudBig;
            var hide = HudParts.Hidden(settings.HudHidden);
            foreach (MenuItem item in parts.Items) item.IsChecked = !hide.Contains((HudPart)item.Tag);
        };
    }

    /// Where an Orbit or Buddy was left.
    private void HudMoved(double x, double y) { settings.HudX = x; settings.HudY = y; settings.Save(); }

    /// The tray icon: shows the window, or tucks it into the HUD and gives the screen back to the app you were in.
    /// Two quick clicks are one: the second would only undo the first.
    public void ToggleHome()
    {
        var now = DateTime.UtcNow;
        if (now - toggledAt < TimeSpan.FromMilliseconds(250)) return;
        toggledAt = now;
        var visible = IsVisible && WindowState != WindowState.Minimized;
        if (IconClick.Decide(visible, true, false) == IconClick.Move.Tuck) { WindowState = WindowState.Minimized; return; }
        var front = Native.GetForegroundWindow();
        if (front != IntPtr.Zero && !Desktop.IsOwn(front)) previousFront = front;
        ShowHome();
    }

    /// Minimising hands the keyboard back to the app that had it.
    private void GiveFocusBack()
    {
        if (WindowState == WindowState.Minimized && previousFront != IntPtr.Zero && Native.GetForegroundWindow() is var now && (now == IntPtr.Zero || Desktop.IsOwn(now)))
            Native.SetForegroundWindow(previousFront);
    }
}
