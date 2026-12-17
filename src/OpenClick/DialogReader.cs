// Finds a dialog that is waiting for an answer, so it can be read aloud and answered by voice.
// Its text is only ever read out; a button is pressed only when you say its name. No AI.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Automation;
using OpenClick.Core;

namespace OpenClick;

internal static class DialogReader
{
    private sealed record Dialog(string Title, List<string> Text, List<(string Name, AutomationElement Element)> Buttons);
    private static (Dialog Dialog, DateTime At)? waiting;

    public static void Forget() => waiting = null;

    /// Reads the first dialog found. Null when there is none.
    public static async Task<string?> Ask()
    {
        // Off the UI thread: UI Automation can block on a busy app.
        var found = await Task.Run(Find);
        if (found == null) return null;
        waiting = (found, DateTime.UtcNow);
        var words = string.Join(". ", found.Text);
        if (words.Length > 300) words = words[..300];
        return $"{found.Title} is asking: {words}. Your choices are: {string.Join(", ", found.Buttons.Select(b => b.Name))}. Which one?";
    }

    /// Presses the named button of the dialog just read. Null means these words weren't an answer.
    public static string? Answer(string said)
    {
        if (waiting is not { } w) return null;
        waiting = null;
        if (DateTime.UtcNow - w.At > TimeSpan.FromMinutes(2)
            || DialogChoice.Pick(said, w.Dialog.Buttons.Select(b => b.Name).ToList()) is not { } i) return null;
        var (name, element) = w.Dialog.Buttons[i];
        try
        {
            var press = (InvokePattern)element.GetCurrentPattern(InvokePattern.Pattern);
            _ = Task.Run(() => { try { press.Invoke(); } catch (Exception) { } });   // may not return until the next dialog closes
            return $"I chose {name}.";
        }
        catch (Exception) { return $"I couldn't press {name}."; }
    }

    private static Dialog? Find()
    {
        var isWindow = new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Window);
        foreach (AutomationElement top in AutomationElement.RootElement.FindAll(TreeScope.Children, isWindow))
        {
            try   // windows come and go while we look
            {
                if (top.Current.ProcessId == Environment.ProcessId) continue;
                foreach (var window in new[] { top }.Concat(top.FindAll(TreeScope.Children, isWindow).Cast<AutomationElement>()))
                {
                    var modal = window.TryGetCurrentPattern(WindowPattern.Pattern, out var p) && ((WindowPattern)p).Current.IsModal;
                    if (!modal && window.Current.ClassName != "#32770") continue;
                    if (Read(window) is { } dialog) return dialog;
                }
            }
            catch (Exception) { }
        }
        return null;
    }

    private static Dialog? Read(AutomationElement window)
    {
        var title = window.Current.Name;
        var dialog = new Dialog(title.Length > 0 ? title : "An app", new(), new());
        var queue = new List<AutomationElement> { window };
        for (var i = 0; i < queue.Count && i < 200; i++)
        {
            var element = queue[i];
            var type = element.Current.ControlType;
            if (type == ControlType.TitleBar) continue;   // its Close button is not a choice
            var name = element.Current.Name.Trim();
            if (type == ControlType.Text && name.Length > 0) dialog.Text.Add(name);
            else if (type == ControlType.Button && name.Length > 0) dialog.Buttons.Add((name, element));
            for (var child = TreeWalker.ControlViewWalker.GetFirstChild(element); child != null && queue.Count < 200;
                 child = TreeWalker.ControlViewWalker.GetNextSibling(child))
                queue.Add(child);
        }
        // Big dialog-style windows (settings, file pickers) are not questions.
        return dialog.Text.Count > 0 && dialog.Buttons.Count is >= 1 and <= 5 ? dialog : null;
    }
}
