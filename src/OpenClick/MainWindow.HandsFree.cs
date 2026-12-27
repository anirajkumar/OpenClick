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
    private bool tucked;       // told to stop listening: no bar until "Hey Click"
    private DateTime callSeen;   // another app was last heard using the microphone
    private bool onCall;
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
        tucked = false;   // no wake word left to bring the bar back
        talk.End();
        StopWake();
        if (conversing) _ = TalkEnd(false);
    }

    /// Ends the conversation and puts the bar away; the microphone keeps waiting for "Hey Click".
    public void Hush()
    {
        if (running != null) Stop("Stopped.");
        voice.Stop();
        talk.End();
        tucked = settings.HandsFree;
        if (conversing) _ = TalkEnd(false);
    }

    public void MicOff()
    {
        Hush();
        SetHandsFree(false);
        settings.HandsFree = false;
        settings.Save();
        Answer("Okay, microphone off.");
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
        // Don't listen into your calls. A short gap isn't the end of one.
        // A recording you started yourself (push to talk) is left alone.
        if (settings.PauseOnCalls && (talkStart == default || conversing) && MicUse.OtherAppListening()) callSeen = DateTime.UtcNow;
        var call = DateTime.UtcNow - callSeen < TimeSpan.FromSeconds(4);
        if (call != onCall)
        {
            onCall = call;
            (call ? SystemSounds.Hand : SystemSounds.Asterisk).Play();
            Trace("did", call ? "Paused: another app is using the microphone" : "Microphone is free again");
            Hint.Text = call ? "Paused while another app uses the microphone." : "Say “Hey Click”.";
        }
        if (call && (talkStart == default || conversing))
        {
            talk.End();
            StopWake();
            if (conversing) await TalkEnd(false);
            return;
        }
        if (talk.Idle(DateTime.UtcNow) && running == null)
        {
            talk.End();
            if (conversing) await TalkEnd(false);
        }
        var busy = running != null || voice.Speaking || (IsVisible && Setup.Visibility == Visibility.Visible);
        if (busy)
        {
            talk.Touch(DateTime.UtcNow);
            // Never hear itself.
            if (conversing) await TalkEnd(false);
            if (steering == null && running == null && voice.Speaking && settings.HandsFree && !guarding)
            {
                // Talk over a reply: it stops and listens.
                if (talkStart == default && !ending && (!waking || wake.Ended)) { waking = true; _ = wake.StartDictation(heard => Later(() => Barge(heard))); }
                return;
            }
            if (steering == null || voice.Speaking) { StopWake(); return; }
            // While a task runs: "stop", "wait", "continue", "no", or "Hey Click" and then a change.
            if (talkStart == default && !ending && (!waking || wake.Ended))
            {
                waking = true;
                try { await wake.Start(heard => Later(() => DuringTask(heard)), TaskPhrases); }
                catch (Exception) { waking = false; }
            }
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

    private static readonly string[] TaskPhrases = ["stop", "stop it", "cancel", "never mind", "wait", "pause", "hold on", "continue", "carry on", "go ahead", "no"];

    private void DuringTask(string heard)
    {
        if (!waking || steering == null) return;
        StopWake();
        Trace("heard", heard);
        if (Steering.Parse(heard) != null || SafetyRules.IsNo(heard)) { Steer(heard); return; }
        SystemSounds.Asterisk.Play();
        byButton = speech.AutoStop = true;
        TalkStart();
    }

    /// Something was heard while a reply is spoken: its own voice, or yours.
    private void Barge(string heard)
    {
        if (!waking || voice.Saying is not { } reply) return;
        var cut = BargeIn.Decide(heard, reply, talk.Awake);
        if (cut == null) return;
        var words = BargeIn.Yours(heard, reply);
        StopWake();
        voice.Stop();
        if (cut == BargeIn.Cut.Stop) return;
        // A yes to "shut down?" is never guessed from what it heard over its own voice: it is asked again.
        if (power.IsWaiting(DateTime.Now)) return;
        if (!string.IsNullOrWhiteSpace(words)) { Trace("heard", words); _ = Run(words); }
        else { tucked = false; SystemSounds.Asterisk.Play(); talk.Wake(DateTime.UtcNow); }
    }

    private void Woken(string heard)
    {
        if (!waking) return;
        StopWake();
        tucked = false;
        SystemSounds.Asterisk.Play();
        talk.Wake(DateTime.UtcNow);
    }
}
