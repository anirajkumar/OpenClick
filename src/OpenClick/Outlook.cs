// Classic desktop Outlook, if it is installed. The new Outlook and the Windows Calendar app offer nothing here.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;

namespace OpenClick;

internal static class Outlook
{
    public static bool Installed => Type.GetTypeFromProgID("Outlook.Application") != null;
    public static bool Running => Process.GetProcessesByName("OUTLOOK").Length > 0;

    /// Null when Outlook would not answer.
    public static List<(string Title, DateTime Start, bool AllDay)>? Events(DateTime from, DateTime to) => Ask(app =>
    {
        dynamic items = app.GetNamespace("MAPI").GetDefaultFolder(9).Items;   // the calendar
        items.Sort("[Start]");
        items.IncludeRecurrences = true;
        var found = new List<(string, DateTime, bool)>();
        foreach (var item in items.Restrict($"[Start] >= '{from:g}' AND [Start] < '{to:g}'"))
        {
            found.Add(((string)(item.Subject ?? "Untitled"), (DateTime)item.Start, (bool)item.AllDayEvent));
            if (found.Count >= 50) break;
        }
        return found;
    });

    public static bool Add(string title, DateTime start) => Ask<object>(app =>
    {
        dynamic item = app.CreateItem(1);   // an appointment
        item.Subject = title;
        item.Start = start;
        item.Duration = 60;
        item.ReminderSet = true;
        item.ReminderMinutesBeforeStart = 10;
        item.Save();
        return true;
    }) != null;

    /// Outlook's automation wants its own STA thread, and may sit on a dialog of its own.
    private static T? Ask<T>(Func<dynamic, T> work) where T : class
    {
        T? result = null;
        var thread = new Thread(() =>
        {
            try { result = work(Activator.CreateInstance(Type.GetTypeFromProgID("Outlook.Application")!)!); }
            catch (Exception) { }   // no profile, refused, or not there
        }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        return thread.Join(15000) ? result : null;
    }
}
