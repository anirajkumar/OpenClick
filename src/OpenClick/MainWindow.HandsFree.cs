// Hands-free: "Hey Click" wakes it, then each thing you say is a command until a quiet minute.
using System;
using System.Media;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    private readonly WakeListener wake = new();
    private readonly Conversation talk = new();
    private readonly DispatcherTimer handsFree = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private bool waking;       // the wake phrase recogniser is on, or starting
    private bool ending;       // a recording is still being closed
    private bool conversing;   // the current recording was opened by the conversation, not by you

    private void HandsFreeClicked(object sender, RoutedEventArgs e)
    {
        settings.HandsFree = HandsFreeBox.IsChecked == true;
        settings.Save();
        SetHandsFree(settings.HandsFree);
        (settings.HandsFree ? SystemSounds.Asterisk : SystemSounds.Hand).Play();
    }

    private void SetHandsFree(bool on)
    {
        HandsFreeBox.IsChecked = on;
        handsFree.IsEnabled = on;
        if (on) return;
        talk.End();
        StopWake();
        if (conversing) _ = TalkEnd(false);
    }

    private void StopWake()
    {
        waking = false;
        wake.Dispose();
    }

    /// Keeps the microphone doing the one thing it should right now.
    private async void Reconcile()
    {
        if (guarding) return;   // the guard looks after the microphone itself
        if (talk.Idle(DateTime.UtcNow) && running == null)
        {
            talk.End();
            if (conversing) await TalkEnd(false);
        }
        var busy = running != null || voice.Speaking || (IsVisible && Setup.Visibility == Visibility.Visible);
        if (busy)
        {
            talk.Touch(DateTime.UtcNow);
            StopWake();
            // Never hear itself.
            if (conversing) await TalkEnd(false);
            return;
        }
        if (talkStart != default || ending) return;
        if (talk.Awake)
        {
            StopWake();
            conversing = byButton = speech.AutoStop = true;
            MicButton.Content = "■ Send";
            TalkStart();
            try { await listening; }
            catch (Exception) { await TalkEnd(true); SetHandsFree(false); }   // TalkEnd says why
        }
        else if (!waking || wake.Ended)
        {
            waking = true;
            try { await wake.Start(heard => Later(() => Woken(heard))); }
            catch (Exception e)
            {
                SetHandsFree(false);
                var message = MicProblem.Explain(await Speech.Microphones(), (uint)e.HResult, e.Message);
                Hint.Text = message;
                Note("Error: hands-free is off. " + message);
            }
        }
    }

    private void Woken(string heard)
    {
        if (!waking) return;
        StopWake();
        if (Conversation.IsStop(heard))
        {
            SetHandsFree(false);
            settings.HandsFree = false;
            settings.Save();
            Answer("Okay, microphone off.");
            return;
        }
        SystemSounds.Asterisk.Play();
        talk.Wake(DateTime.UtcNow);
    }
}
