using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    private CancellationTokenSource? offlineDownload;
    private bool syncingOffline;

    /// Which offline voice to use right now; null for the system voice.
    private void ApplyOffline()
    {
        var wanted = settings.OfflineVoice is "female" or "male" && VoiceHelper.RunnerThere && LocalVoiceModel.IsReady;
        if (!wanted) { voice.Engine?.Dispose(); voice.Engine = null; voice.OfflineChoice = null; return; }
        voice.Engine ??= new LocalVoiceEngine();
        voice.OfflineChoice = () => (LocalVoiceRules.Number(settings.OfflineVoice == "male" ? LocalVoice.Male : LocalVoice.Female),
            settings.SpeechLanguage.Length >= 2 ? settings.SpeechLanguage[..2].ToLowerInvariant() : null);
    }

    private void SyncOffline()
    {
        syncingOffline = true;
        var ready = LocalVoiceModel.IsReady && VoiceHelper.RunnerThere;
        OfflineFemale.IsEnabled = OfflineMale.IsEnabled = ready;
        OfflineBox.SelectedIndex = !ready ? 0 : settings.OfflineVoice == "female" ? 1 : settings.OfflineVoice == "male" ? 2 : 0;
        OfflineAgree.IsChecked = settings.OfflineAgreed;
        var downloading = offlineDownload != null;
        OfflineAgree.Visibility = OfflineGet.Visibility = ready ? Visibility.Collapsed : Visibility.Visible;
        OfflineGet.IsEnabled = settings.OfflineAgreed && !downloading;
        OfflineCancel.Visibility = downloading ? Visibility.Visible : Visibility.Collapsed;
        OfflineDelete.Visibility = ready ? Visibility.Visible : Visibility.Collapsed;
        if (!downloading)
            OfflineNote.Text = !VoiceHelper.RunnerThere ? "This copy of OpenClick doesn't include the voice runner."
                : ready ? "This voice is made by a computer (Supertonic 3), on this PC: replies aren't sent anywhere. The system voice still reads languages it doesn't have (Telugu, for example), replies that look medical, and anything said to visitors in Guard mode."
                : "Two computer-made voices that work without internet: a 129 MB download from GitHub, once. Until then the system voice speaks. Their licence (OpenRAIL-M) has limits: nothing unlawful, no harming or harassing people, no imitating a real person without consent, no passing the voice off as a human, and no medical advice.";
        syncingOffline = false;
    }

    private void OfflineChanged(object sender, SelectionChangedEventArgs e)
    {
        if (syncingOffline || !IsLoaded) return;
        settings.OfflineVoice = OfflineBox.SelectedIndex switch { 1 => "female", 2 => "male", _ => "" };
        settings.Save();
        ApplyOffline();
    }

    private void OfflineAgreeClicked(object sender, RoutedEventArgs e)
    {
        settings.OfflineAgreed = OfflineAgree.IsChecked == true;
        settings.Save();
        SyncOffline();
    }

    private async void OfflineGetClicked(object sender, RoutedEventArgs e)
    {
        if (!settings.OfflineAgreed || offlineDownload != null) return;
        offlineDownload = new CancellationTokenSource();
        var cancel = offlineDownload.Token;
        SyncOffline();
        var progress = new Progress<double>(done => OfflineNote.Text = $"Downloading the voices: {(int)(done * 100)}%");
        var problem = await LocalVoiceModel.Download(progress, cancel);
        offlineDownload.Dispose();
        offlineDownload = null;
        SyncOffline();
        if (problem != null) OfflineNote.Text = problem;
        ApplyOffline();
    }

    private void OfflineCancelClicked(object sender, RoutedEventArgs e) => offlineDownload?.Cancel();

    private void OfflineDeleteClicked(object sender, RoutedEventArgs e)
    {
        voice.Engine?.Quit();
        LocalVoiceModel.Remove();
        settings.OfflineVoice = "";
        settings.Save();
        ApplyOffline();
        SyncOffline();
    }

    private void OfflineLicenceClicked(object sender, RoutedEventArgs e)
    {
        var file = Path.Combine(AppContext.BaseDirectory, "licenses", "Supertonic-LICENSE.txt");
        if (File.Exists(file)) Process.Start(new ProcessStartInfo(file) { UseShellExecute = true });
    }
}
