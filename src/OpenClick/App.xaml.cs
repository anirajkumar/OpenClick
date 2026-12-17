using System;
using System.Threading;
using System.Windows;
using Forms = System.Windows.Forms;

namespace OpenClick;

public partial class App : Application
{
    private Mutex? single;
    private Forms.NotifyIcon? tray;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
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
        menu.Items.Add("Run setup again", null, (_, _) => window.RunSetup());
        menu.Items.Add("Quit", null, (_, _) => Shutdown());
        tray = new Forms.NotifyIcon
        {
            Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!),
            Text = "OpenClick", ContextMenuStrip = menu, Visible = true,
        };
        tray.MouseClick += (_, args) => { if (args.Button == Forms.MouseButtons.Left) window.ShowHome(); };
        window.Show();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        tray?.Dispose();
        base.OnExit(e);
    }
}
