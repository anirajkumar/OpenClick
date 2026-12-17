// Ported from the Mac app's SystemCommand.swift: PC controls matched only on exact phrases and run without any AI,
// so they work offline. Only the user's own typed or spoken words are parsed here, never model output or screen text.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public enum SystemCommand { ShutDown, Restart, SignOut, Sleep, WifiOn, WifiOff, Bluetooth, NearbySharing, Confirm }

public static class PcCommands
{
    /// Sleeping loses nothing; the others close your apps, so they wait for "confirm".
    public static bool NeedsConfirmation(this SystemCommand c) => c is SystemCommand.ShutDown or SystemCommand.Restart or SystemCommand.SignOut;

    public static SystemCommand? Parse(string task)
    {
        var text = string.Join(' ', Regex.Split(task.ToLowerInvariant(), @"[^\p{L}\p{N}]+").Where(w => w.Length > 0));
        text = Regex.Replace(text, "^((hey click|okay|please|can you|could you) )+", "");
        text = Regex.Replace(text, " please$", "");
        bool Is(string pattern) => Regex.IsMatch(text, "^(?:" + pattern + ")$");

        const string thing = "(the |my |this )?(pc|computer|laptop|system)";
        if (Is($"(shut ?down|power off)( {thing})?|turn off {thing}")) return SystemCommand.ShutDown;
        if (Is($"(restart|reboot)( {thing})?")) return SystemCommand.Restart;
        if (Is($"(log|sign) ?(out|off)( of (the |my |this )?(pc|computer|account|windows))?")) return SystemCommand.SignOut;
        if (Is($"sleep {thing}|put {thing} to sleep")) return SystemCommand.Sleep;
        const string wifi = "(the )?wi ?fi";
        if (Is($"(turn|switch) off {wifi}|(turn|switch) {wifi} off|(disable|disconnect) {wifi}|{wifi} off")) return SystemCommand.WifiOff;
        if (Is($"(turn|switch) on {wifi}|(turn|switch) {wifi} on|enable {wifi}|{wifi} on")) return SystemCommand.WifiOn;
        if (Is("((open|enable|turn on|switch on|start) )?(air ?drop|nearby shar(e|ing))( on)?")) return SystemCommand.NearbySharing;
        if (Is("((open|turn on|turn off|enable|disable|switch on|switch off) )?bluetooth( settings)?( on| off)?")) return SystemCommand.Bluetooth;
        // Natural answers: "yes confirm", "I confirm", "yeah do it". A bare "yes" never counts.
        const string yes = "(yes|yeah|yep|sure|ok|okay)";
        const string action = "(shut ?down|restart|(log|sign) ?out)";
        if (Is($"({yes} )*(i )?confirm(ed)?( (it|that|now|{action}))*|({yes} )+(do it|{action})( now)?")) return SystemCommand.Confirm;
        return null;
    }
}

/// Holds a shut down, restart or sign out until "confirm" arrives within 20 seconds.
public class PowerGate
{
    public static readonly TimeSpan Window = TimeSpan.FromSeconds(20);
    private (SystemCommand Command, DateTime At)? pending;

    public void Ask(SystemCommand command, DateTime now) => pending = (command, now);
    public void Cancel() => pending = null;
    public bool IsWaiting(DateTime now) => pending is { } p && now - p.At <= Window;

    /// The waiting command, once. Null when there is none or it is too late.
    public SystemCommand? Confirm(DateTime now)
    {
        var waiting = pending;
        pending = null;
        return waiting is { } p && now - p.At <= Window ? p.Command : null;
    }
}
