// What you talked about before, on the empty panel and in its own window.
using System.Linq;
using System.Windows;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    public BarMode BarShows => settings.BarShows();

    public void SetBar(BarMode mode)
    {
        settings.BarChoice = mode;
        settings.Save();
        BarChoice.SelectedIndex = (int)mode;
    }

    public bool MicOn => settings.HandsFree;

    /// Listening, working or speaking: the tray icon comes alive.
    public bool Lively => talkStart != default || talk.Awake || running != null || voice.Speaking;

    /// Only the wake word is being listened for.
    public bool Dozing => waking && !Lively;

    private System.Windows.Controls.ContextMenu BarMenu()
    {
        var menu = new System.Windows.Controls.ContextMenu();
        foreach (var mode in System.Enum.GetValues<BarMode>())
        {
            var item = new System.Windows.Controls.MenuItem { Header = mode.Title(), Tag = mode };
            item.Click += (_, _) => SetBar(mode);
            menu.Items.Add(item);
        }
        menu.Opened += (_, _) => { foreach (var item in menu.Items.OfType<System.Windows.Controls.MenuItem>().Where(i => i.Tag is BarMode)) item.IsChecked = (BarMode)item.Tag == BarShows; };
        AddHudItems(menu);
        return menu;
    }

    /// Shown until something happens in this session.
    private void ShowEarlier()
    {
        EarlierRows.Children.Clear();
        var talks = Log.Children.Count > 0 ? [] : History.Talks(Settings.LogFile).Where(t => t.Ask != null).TakeLast(15).Reverse().ToList();
        foreach (var talk in talks) EarlierRows.Children.Add(HistoryWindow.Row(talk));
        EarlierPanel.Visibility = talks.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        EmptyLog.Visibility = talks.Count > 0 || Log.Children.Count > 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    private void HistoryClicked(object sender, RoutedEventArgs e) => HistoryWindow.Open(settings.KeepLog, gone =>
    {
        // The same requests may be in "recent tasks", which the AI is given.
        if (Store.Read<Memory>(Settings.MemoryFile) is { } memory)
        {
            memory.ForgetRecent(gone.Select(t => t.Ask).OfType<string>());
            Store.Write(Settings.MemoryFile, memory);
        }
        talks.Clear();
        Log.Children.Clear();
        ShowEarlier();
    });
}
