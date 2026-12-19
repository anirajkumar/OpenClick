// Search, select and delete past conversations, as in the Mac's HistoryView.swift.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using OpenClick.Core;

namespace OpenClick;

internal static class HistoryWindow
{
    private static Window? window;

    public static FrameworkElement Row(PastTalk talk)
    {
        var row = new StackPanel { Margin = new(0, 3, 0, 3) };
        TextBlock Line(string text, double size, double opacity) => new() { Text = text, FontSize = size, Opacity = opacity, Foreground = Brushes.White, TextWrapping = TextWrapping.Wrap, MaxHeight = 48 };
        row.Children.Add(Line(talk.Date.ToLocalTime().ToString("d MMM, HH:mm:ss"), 10, 0.55));
        if (talk.Ask != null) row.Children.Add(Line(talk.Ask, 12, 1));
        if (talk.Replies.Count > 0) row.Children.Add(Line(talk.Replies[^1], 11, 0.65));
        return row;
    }

    /// `deleted` gets what was removed, to clear the other places it is remembered.
    public static void Open(bool logging, Action<List<PastTalk>> deleted)
    {
        window?.Close();
        var talks = History.Talks(Settings.LogFile);
        var chosen = new HashSet<int>();
        var search = new TextBox();
        System.Windows.Automation.AutomationProperties.SetName(search, "Search");
        var list = new StackPanel();
        var remove = new Button { HorizontalAlignment = System.Windows.HorizontalAlignment.Right };
        var all = new Button { Content = "Select all", Background = new SolidColorBrush(Color.FromArgb(0x22, 0xFF, 0xFF, 0xFF)), HorizontalAlignment = System.Windows.HorizontalAlignment.Left };

        List<PastTalk> Shown() => talks.AsEnumerable().Reverse()
            .Where(t => search.Text.Length == 0 || string.Join(' ', t.Lines).Contains(search.Text, StringComparison.CurrentCultureIgnoreCase)).ToList();
        void Count()
        {
            remove.Content = $"Delete {chosen.Count} selected";
            remove.IsEnabled = chosen.Count > 0;
        }
        void Fill()
        {
            list.Children.Clear();
            // ponytail: at most 500 rows are built; search reaches the rest.
            foreach (var talk in Shown().Take(500))
            {
                var box = new CheckBox { Content = Row(talk), IsChecked = chosen.Contains(talk.Id), Foreground = Brushes.White };
                box.Click += (_, _) => { if (box.IsChecked == true) chosen.Add(talk.Id); else chosen.Remove(talk.Id); Count(); };
                list.Children.Add(box);
            }
            if (list.Children.Count == 0)
                list.Children.Add(new TextBlock { Text = logging ? "Nothing here yet." : "Keeping a log is off, so nothing is saved.", Foreground = Brushes.Gray, Margin = new(0, 24, 0, 0), TextAlignment = TextAlignment.Center });
            Count();
        }
        search.TextChanged += (_, _) => Fill();
        all.Click += (_, _) =>
        {
            var ids = Shown().Take(500).Select(t => t.Id).ToList();
            if (ids.All(chosen.Contains)) chosen.ExceptWith(ids); else chosen.UnionWith(ids);
            Fill();
        };
        remove.Click += (_, _) =>
        {
            var gone = talks.Where(t => chosen.Contains(t.Id)).ToList();
            if (System.Windows.MessageBox.Show(window!, $"Delete {gone.Count} conversation{(gone.Count == 1 ? "" : "s")}? This can't be undone.", "OpenClick",
                    MessageBoxButton.OKCancel, MessageBoxImage.Warning, MessageBoxResult.Cancel) != MessageBoxResult.OK) return;
            if (!History.Delete(gone, Settings.LogFile))
                System.Windows.MessageBox.Show(window!, "The log file couldn't be changed. Close anything that has it open and try again.", "OpenClick");
            else deleted(gone);
            chosen.Clear();
            talks = History.Talks(Settings.LogFile);
            Fill();
        };

        var root = new DockPanel { Margin = new(14) };
        var bottom = new DockPanel { Margin = new(0, 10, 0, 0) };
        DockPanel.SetDock(all, Dock.Left);
        DockPanel.SetDock(remove, Dock.Right);
        bottom.Children.Add(all);
        bottom.Children.Add(remove);
        bottom.Children.Add(new TextBlock { Text = "Saved only on this PC", FontSize = 11, Foreground = Brushes.Gray, HorizontalAlignment = System.Windows.HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        DockPanel.SetDock(search, Dock.Top);
        DockPanel.SetDock(bottom, Dock.Bottom);
        root.Children.Add(search);
        root.Children.Add(bottom);
        root.Children.Add(new ScrollViewer { Content = list, Margin = new(0, 10, 0, 0), VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        window = new Window
        {
            Title = "Past conversations", Width = Math.Min(560, SystemParameters.WorkArea.Width), Height = Math.Min(620, SystemParameters.WorkArea.Height),
            Content = root, Topmost = true, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Background = (Brush)Application.Current.Resources["Night"], FontFamily = new FontFamily("Segoe UI"),
        };
        Overlay.DarkTitleBar(window);
        Fill();
        window.Show();
        window.Activate();
    }
}
