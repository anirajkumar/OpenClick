namespace OpenClick.Core;

/// "Open at login": the pure parts. The registry itself is read in the app.
public static class Login
{
    public const string Argument = "--login";

    public static string Command(string exePath) => $"\"{exePath}\" {Argument}";

    /// Windows keeps the user's choice from Settings > Apps > Startup or Task Manager in a small binary value:
    /// an odd first byte means turned off by the user. No value means nothing was chosen.
    public static bool Blocked(byte[]? approved) => approved is { Length: > 0 } && (approved[0] & 1) == 1;

    /// Started at sign-in, it stays in the tray, but only once setup is done.
    public static bool StaysInTray(string[] args, bool setupDone) => setupDone && args.Contains(Argument);
}
