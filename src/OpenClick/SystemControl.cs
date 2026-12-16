// Carries out a SystemCommand. None of this needs the network or an administrator.
using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using OpenClick.Core;
using Windows.Devices.Radios;
using Forms = System.Windows.Forms;

namespace OpenClick;

internal static class SystemControl
{
    public static async Task<string> Run(SystemCommand command)
    {
        switch (command)
        {
            // Not forced: an app with unsaved work can still stop it.
            case SystemCommand.ShutDown: Shutdown("/s /t 0"); return "Shutting down.";
            case SystemCommand.Restart: Shutdown("/r /t 0"); return "Restarting.";
            case SystemCommand.SignOut: Shutdown("/l"); return "Signing out.";
            case SystemCommand.Sleep:
                Forms.Application.SetSuspendState(Forms.PowerState.Suspend, false, false);
                return "Going to sleep.";
            case SystemCommand.WifiOn: return await Wifi(true);
            case SystemCommand.WifiOff: return await Wifi(false);
            case SystemCommand.Bluetooth: Open("ms-settings:bluetooth"); return "Opened Bluetooth settings.";
            case SystemCommand.NearbySharing: Open("ms-settings:crossdevice"); return "Opened Nearby Sharing, the Windows version of AirDrop.";
            default: return "";
        }
    }

    private static void Shutdown(string arguments) => Process.Start(new ProcessStartInfo(
        Path.Combine(Environment.SystemDirectory, "shutdown.exe"), arguments) { CreateNoWindow = true, UseShellExecute = false });

    private static void Open(string page) => Process.Start(new ProcessStartInfo(page) { UseShellExecute = true });

    private static async Task<string> Wifi(bool on)
    {
        if (await Radio.RequestAccessAsync() == RadioAccessStatus.Allowed)
        {
            var radios = (await Radio.GetRadiosAsync()).Where(r => r.Kind == RadioKind.WiFi).ToList();
            var done = radios.Count > 0;
            foreach (var radio in radios)
                done &= await radio.SetStateAsync(on ? RadioState.On : RadioState.Off) == RadioAccessStatus.Allowed;
            if (done) return on ? "Wi-Fi is on." : "Wi-Fi is off. Type “turn on Wi-Fi” to bring it back.";
        }
        Open("ms-settings:network-wifi");
        return "Windows didn't let me switch Wi-Fi, so I opened its settings.";
    }
}
