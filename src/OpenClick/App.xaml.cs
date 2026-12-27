using System.Linq;
using System;
using System.Threading;
using System.Windows;
using OpenClick.Core;
using Forms = System.Windows.Forms;

namespace OpenClick;

public partial class App : Application
{
    private Mutex? single;
    private Forms.NotifyIcon? tray;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        if (e.Args is [Watchdog.Argument]) { Watchdog.Run(); Shutdown(); return; }
        if (e.Args is [VoiceHelper.Argument, var folder]) { Environment.Exit(VoiceHelper.Run(folder)); return; }
        single = new Mutex(true, "OpenClick.SingleInstance", out var first);
        if (!first)
        {
            MessageBox.Show("OpenClick is already running. Look for its icon near the clock.", "OpenClick");
            Shutdown();
            return;
        }
        // Errors are shown, never written to a log: they can hold what was on screen.
        DispatcherUnhandledException += (_, args) => { MessageBox.Show(args.Exception.Message, "OpenClick"); args.Handled = true; };

        var window = new MainWindow();
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Open OpenClick", null, (_, _) => window.ShowHome());
        menu.Items.Add("Settings", null, (_, _) => window.ShowSettings());
        var floating = new Forms.ToolStripMenuItem("Floating mascot", null, (_, _) => window.ToggleFloating());
        menu.Items.Add(floating);
        menu.Opening += (_, _) => floating.Checked = window.Floating;
        var bars = new Forms.ToolStripMenuItem("Floating bar");
        foreach (var mode in Enum.GetValues<BarMode>())
            bars.DropDownItems.Add(new Forms.ToolStripMenuItem(mode.Title(), null, (_, _) => window.SetBar(mode)) { Tag = mode });
        menu.Items.Add(bars);
        menu.Opening += (_, _) => { foreach (Forms.ToolStripMenuItem item in bars.DropDownItems) item.Checked = (BarMode)item.Tag! == window.BarShows; };
        var looks = new Forms.ToolStripMenuItem("Bar style");
        foreach (var style in Enum.GetValues<HudStyle>())
            looks.DropDownItems.Add(new Forms.ToolStripMenuItem(style.Title(), null, (_, _) => window.SetHudStyle(style)) { Tag = style });
        var bigBar = new Forms.ToolStripMenuItem("Big bar", null, (_, _) => window.SetHudBig(!window.HudIsBig));
        looks.DropDownItems.Add(bigBar);
        menu.Items.Add(looks);
        menu.Opening += (_, _) => { foreach (var item in looks.DropDownItems.OfType<Forms.ToolStripMenuItem>().Where(i => i.Tag is HudStyle)) item.Checked = (HudStyle)item.Tag! == window.HudNow; bigBar.Checked = window.HudIsBig; };
        var quiet = menu.Items.Add("Stop listening", null, (_, _) => window.Hush());
        var micOff = menu.Items.Add("Turn microphone off", null, (_, _) => window.MicOff());
        menu.Opening += (_, _) => { quiet.Available = window.Lively; micOff.Available = window.MicOn; };
        menu.Items.Add("Run setup again", null, (_, _) => window.RunSetup());
        menu.Items.Add("Quit", null, (_, _) => Shutdown());
        // Grey while only waiting for "Hey Click"; pulsing once awake, working or speaking.
        var colour = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!)!;
        var grey = Draw(colour, 1, true);
        var pulse = new[] { colour, Draw(colour, 0.88, false), Draw(colour, 0.76, false), Draw(colour, 0.88, false) };
        var tick = 0;
        var shown = colour;
        var animate = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(180) };
        animate.Tick += (_, _) =>
        {
            var next = window.Lively ? pulse[++tick % pulse.Length] : window.Dozing ? grey : colour;
            if (next != shown && tray != null) tray.Icon = shown = next;
        };
        animate.Start();
        tray = new Forms.NotifyIcon
        {
            Icon = colour,
            Text = "OpenClick", ContextMenuStrip = menu, Visible = true,
        };
        tray.MouseClick += (_, args) => { if (args.Button == Forms.MouseButtons.Left) window.ToggleHome(); };
        window.Show();
        // Started at sign-in, after setup: stay in the tray.
        if (Login.StaysInTray(e.Args, window.IsSetUp)) window.Hide();
    }

    /// The icon redrawn smaller or in greys. Made once, so no handles pile up.
    private static System.Drawing.Icon Draw(System.Drawing.Icon icon, double scale, bool grey)
    {
        using var source = icon.ToBitmap();
        using var image = new System.Drawing.Bitmap(source.Width, source.Height);
        using (var graphics = System.Drawing.Graphics.FromImage(image))
        {
            var (w, h) = ((float)(image.Width * scale), (float)(image.Height * scale));
            graphics.DrawImage(source, (image.Width - w) / 2, (image.Height - h) / 2, w, h);
        }
        if (grey)
            for (var x = 0; x < image.Width; x++)
                for (var y = 0; y < image.Height; y++)
                {
                    var c = image.GetPixel(x, y);
                    var v = (int)(c.R * 0.3 + c.G * 0.59 + c.B * 0.11);
                    image.SetPixel(x, y, System.Drawing.Color.FromArgb(c.A, v, v, v));
                }
        return System.Drawing.Icon.FromHandle(image.GetHicon());
    }

    protected override void OnExit(ExitEventArgs e)
    {
        tray?.Dispose();
        base.OnExit(e);
    }
}
