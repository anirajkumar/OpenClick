// What you talked about before, on the empty panel and in its own window.
using System.Linq;
using System.Windows;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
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
        earlier = "";
        Log.Children.Clear();
        ShowEarlier();
    });
}
