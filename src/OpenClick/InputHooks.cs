// Global keyboard and mouse watch: Esc and the user's own mouse stop a task; Right Ctrl is hold-to-talk.
// Our own input is flagged "injected" by Windows and ignored here. Nothing is recorded.
using System;
using System.Runtime.InteropServices;

namespace OpenClick;

internal sealed class InputHooks : IDisposable
{
    private const int RightCtrl = 0xA3, Escape = 0x1B;
    private readonly Native.HookProc keyboard, mouse;   // held so they aren't collected
    private readonly IntPtr keyboardHook, mouseHook;
    private bool talking;
    private double travelled;
    private uint lastMove;

    public event Action? EscapePressed, MouseTaken, TalkStarted, TalkEnded, TalkCancelled, DictateStarted;
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    /// While guarding: keys go no further, and any key, click, scroll or real movement is a touch.
    public bool Guarding { get; set; }
    /// The sign-in box is open, so typing must reach it.
    public bool Unlocking { get; set; }
    public event Action? Touched;
    private double guardTravel;

    /// A click or Enter outside OpenClick. Only that it happened, never what was typed.
    public event Action? Acted;

    public InputHooks()
    {
        keyboard = Keyboard;
        mouse = Mouse;
        var module = Native.GetModuleHandle(null);
        keyboardHook = Native.SetWindowsHookEx(13, keyboard, module, 0);
        mouseHook = Native.SetWindowsHookEx(14, mouse, module, 0);
    }

    public bool Ready => keyboardHook != IntPtr.Zero && mouseHook != IntPtr.Zero;

    public void ResetMouse() => travelled = 0;

    /// Pixels of your own mouse movement before it counts as taking over.
    public double Tolerance { get; set; } = 40;

    private IntPtr Keyboard(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code >= 0)
        {
            var key = Marshal.PtrToStructure<Native.KBDLLHOOKSTRUCT>(lParam);
            if ((key.flags & 0x10) == 0)
            {
                var down = wParam is 0x100 or 0x104;
                if (Guarding)
                {
                    if (Unlocking) return Native.CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
                    if (down) Touched?.Invoke();
                    // Ctrl+Shift+Esc still opens Task Manager, so a fault here can never lock you out.
                    bool ctrl = GetAsyncKeyState(0x11) < 0, shift = GetAsyncKeyState(0x10) < 0;
                    var pass = key.vkCode is 0x10 or 0x11 or 0xA0 or 0xA1 or 0xA2 or 0xA3 || (key.vkCode == Escape && ctrl && shift);
                    return pass ? Native.CallNextHookEx(IntPtr.Zero, code, wParam, lParam) : 1;
                }
                if (down && key.vkCode == Escape) EscapePressed?.Invoke();
                if (down && key.vkCode == 0x0D && !Ours(Native.GetForegroundWindow())) Acted?.Invoke();
                if (key.vkCode == RightCtrl)
                {
                    if (down && !talking) { talking = true; if (GetAsyncKeyState(0x10) < 0) DictateStarted?.Invoke(); else TalkStarted?.Invoke(); }
                    else if (!down && talking) { talking = false; TalkEnded?.Invoke(); }
                }
                else if (down && talking) { talking = false; TalkCancelled?.Invoke(); }   // it was a shortcut
            }
        }
        return Native.CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
    }

    private IntPtr Mouse(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code >= 0)
        {
            var info = Marshal.PtrToStructure<Native.MSLLHOOKSTRUCT>(lParam);
            if ((info.flags & 0x01) == 0 && Guarding)
            {
                if (wParam == 0x200)
                {
                    Native.GetCursorPos(out var was);
                    guardTravel += Math.Abs(info.pt.X - was.X) + Math.Abs(info.pt.Y - was.Y);
                    if (guardTravel > 400) { guardTravel = 0; if (!Unlocking) Touched?.Invoke(); }
                }
                else if (!Unlocking && wParam is 0x201 or 0x204 or 0x207 or 0x20A) Touched?.Invoke();
            }
            else if ((info.flags & 0x01) == 0)
            {
                if (wParam == 0x200)   // move: a nudge is ignored, a real movement stops
                {
                    Native.GetCursorPos(out var from);
                    if (info.time - lastMove > 500) travelled = 0;
                    lastMove = info.time;
                    travelled += Math.Sqrt(Math.Pow(info.pt.X - from.X, 2) + Math.Pow(info.pt.Y - from.Y, 2));
                    if (travelled > Tolerance) { travelled = 0; MouseTaken?.Invoke(); }
                }
                else if (wParam is 0x201 or 0x204 or 0x207) MouseTaken?.Invoke();
                else if (wParam == 0x202 && !Ours(Native.WindowFromPoint(info.pt))) Acted?.Invoke();
            }
        }
        return Native.CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
    }

    private static bool Ours(IntPtr window)
    {
        Native.GetWindowThreadProcessId(window, out var pid);
        return pid == Environment.ProcessId;
    }

    public void Dispose()
    {
        Native.UnhookWindowsHookEx(keyboardHook);
        Native.UnhookWindowsHookEx(mouseHook);
    }
}
