// Settings: healthy habits, your own reminders and today's computer use, laid out as in the Mac's WellbeingView.swift.
// The rows are built here because what they list changes.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using OpenClick.Core;

namespace OpenClick;

public partial class MainWindow
{
    private static readonly (string Icon, string Name, string Title, Color Color, int Minutes)[] Habits =
    [
        ("\uEB42", "Drink water", "drink water", Color.FromRgb(0x2F, 0x86, 0xEB), 45),
        ("\uE805", "Stand up", "stand up for a while", Color.FromRgb(0x2E, 0xA8, 0x5C), 60),
        ("\uE890", "Rest your eyes", "rest your eyes", Color.FromRgb(0x8E, 0x5C, 0xD9), 20),
    ];
    private static readonly int[] Intervals = [10, 15, 20, 30, 45, 60, 90, 120];
    private static readonly Color Orange = Color.FromRgb(0xFF, 0x8C, 0x33), Pink = Color.FromRgb(0xFF, 0x59, 0x80);
    private bool filling;

    private static SolidColorBrush Ink(byte alpha) => new(Color.FromArgb(alpha, 0xFF, 0xFF, 0xFF));

    private static TextBlock Line(string text, double size, double opacity = 1, FontWeight? weight = null) =>
        new() { Text = text, FontSize = size, Opacity = opacity, FontWeight = weight ?? FontWeights.Normal, Foreground = Brushes.White, TextWrapping = TextWrapping.Wrap };

    /// Icon badge, words, then whatever sits at the right.
    private static Border Row(string icon, Color color, bool on, UIElement words, params UIElement[] right)
    {
        var dock = new DockPanel();
        var badge = new Border
        {
            Width = 30, Height = 30, CornerRadius = new(15), Margin = new(0, 0, 10, 0), Background = on ? new SolidColorBrush(color) : Ink(0x14),
            Child = new TextBlock { Text = icon, FontFamily = new("Segoe Fluent Icons, Segoe MDL2 Assets"), Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        };
        DockPanel.SetDock(badge, Dock.Left);
        dock.Children.Add(badge);
        foreach (var control in right.Reverse())
        {
            DockPanel.SetDock(control, Dock.Right);
            dock.Children.Add(control);
        }
        dock.Children.Add(words);
        return new Border { Background = Ink(0x12), BorderBrush = Ink(0x1F), BorderThickness = new(1), CornerRadius = new(12), Padding = new(8), Margin = new(0, 0, 0, 6), Child = dock };
    }

    private CheckBox Switch(string name, bool on, Action<bool> set)
    {
        var box = new CheckBox { IsChecked = on, Style = (Style)FindResource("Switch"), VerticalAlignment = VerticalAlignment.Center, Margin = new(8, 0, 0, 0) };
        AutomationProperties.SetName(box, name);
        box.Click += (_, _) => { set(box.IsChecked == true); SaveCare(); };
        return box;
    }

    private void SaveCare() { watcher.Save(); FillCare(); }

    private void FillCare()
    {
        filling = true;
        var care = watcher.Care;

        HabitRows.Children.Clear();
        // The fixed three, then the ones you set by voice.
        var mine = care.Nudges.Keys.Where(k => Habits.All(h => h.Title != k)).Order()
            .Select(k => (Icon: "\uEA8F", Name: char.ToUpper(k[0]) + k[1..], Title: k, Color: Orange, Minutes: care.Nudges[k]));
        foreach (var habit in Habits.Concat(mine))
        {
            var on = care.Nudges.TryGetValue(habit.Title, out var minutes);
            var right = new List<UIElement>();
            if (on)
            {
                var every = new ComboBox
                {
                    ItemsSource = Intervals.Append(minutes).Distinct().Order().Select(m => new KeyValuePair<int, string>(m, $"Every {m} min")).ToList(),
                    DisplayMemberPath = "Value", SelectedValuePath = "Key", SelectedValue = minutes, Width = 118, VerticalAlignment = VerticalAlignment.Center,
                };
                AutomationProperties.SetName(every, habit.Name + " interval");
                every.SelectionChanged += (_, _) => { if (!filling && every.SelectedValue is int m) { care.Nudges[habit.Title] = m; SaveCare(); } };
                right.Add(every);
            }
            right.Add(Switch(habit.Name, on, now => { if (now) care.Nudges[habit.Title] = habit.Minutes; else care.Nudges.Remove(habit.Title); }));
            var name = Line(habit.Name, 13, weight: FontWeights.SemiBold);
            name.VerticalAlignment = VerticalAlignment.Center;
            HabitRows.Children.Add(Row(habit.Icon, habit.Color, on, name, [.. right]));
        }

        ReminderRows.Children.Clear();
        foreach (var (title, schedule) in care.Schedules.OrderBy(s => s.Key))
        {
            var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            words.Children.Add(Line(title, 13, weight: FontWeights.SemiBold));
            words.Children.Add(Line(schedule.Text, 11, 0.6));
            var bin = new Button { Content = "\uE74D", Style = (Style)FindResource("Round"), ToolTip = "Delete" };
            AutomationProperties.SetName(bin, "Delete " + title);
            bin.Click += (_, _) => { care.Schedules.Remove(title); SaveCare(); };
            ReminderRows.Children.Add(Row("\uE917", Pink, true, words, bin));
        }
        if (care.Schedules.Count == 0) ReminderRows.Children.Add(Line("None yet.", 12, 0.6));

        FillUsage();
        filling = false;
    }

    private void FillUsage()
    {
        var care = watcher.Care;
        var today = watcher.Today;
        UsageRows.Children.Clear();
        var words = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        words.Children.Add(Line(care.Track ? "Today: " + Day.Span(today.Seconds.Values.Sum()) : "Track my computer use", 13, weight: FontWeights.SemiBold));
        words.Children.Add(Line(care.Track ? "Time in apps and videos in your browser" : "See where your day goes", 11, 0.6));
        UsageRows.Children.Add(Row("\uE9D2", Orange, care.Track, words,
            Switch("Track my computer use", care.Track, on => { care.Track = on; if (!on) watcher.Clear(); })));
        if (!care.Track) return;

        var top = today.Seconds.OrderByDescending(a => a.Value).Take(3).ToList();
        foreach (var (app, seconds) in top) UsageRows.Children.Add(Bar(app, Day.Span(seconds), (double)seconds / top[0].Value, Orange));

        var limit = Math.Max(1, care.VideoLimit);
        var count = today.Videos.Count;
        UsageRows.Children.Add(Bar("Videos", $"{count} of {limit}", (double)count / limit, count > limit ? Color.FromRgb(0xFF, 0x6B, 0x6B) : Color.FromRgb(0x2E, 0xA8, 0x5C)));
        var choice = new ComboBox { ItemsSource = new[] { 1, 3, 5, 10, 15, 20, 30, 50 }.Append(limit).Distinct().Order().ToList(), SelectedItem = limit };
        AutomationProperties.SetName(choice, "Daily video limit");
        choice.SelectionChanged += (_, _) => { if (!filling && choice.SelectedItem is int n) { care.VideoLimit = n; SaveCare(); } };
        UsageRows.Children.Add(Line("Daily video limit", 12));
        UsageRows.Children.Add(choice);
        var clear = new Button { Content = "Clear today’s record", Style = (Style)FindResource("Chip"), HorizontalAlignment = HorizontalAlignment.Left };
        clear.Click += (_, _) => { watcher.Clear(); FillCare(); };
        UsageRows.Children.Add(clear);
    }

    private static StackPanel Bar(string name, string value, double share, Color color)
    {
        var top = new DockPanel();
        var right = Line(value, 12, 0.6);
        DockPanel.SetDock(right, Dock.Right);
        top.Children.Add(right);
        top.Children.Add(new TextBlock { Text = name, FontSize = 12, Foreground = Brushes.White, TextTrimming = TextTrimming.CharacterEllipsis });
        share = Math.Clamp(share, 0, 1);
        var track = new Grid { Height = 5, Margin = new(0, 3, 0, 0) };
        track.ColumnDefinitions.Add(new() { Width = new(share, GridUnitType.Star) });
        track.ColumnDefinitions.Add(new() { Width = new(1 - share, GridUnitType.Star) });
        var back = new Border { Background = Ink(0x1A), CornerRadius = new(2.5) };
        Grid.SetColumnSpan(back, 2);
        track.Children.Add(back);
        track.Children.Add(new Border { Background = new SolidColorBrush(color), CornerRadius = new(2.5) });
        var both = new StackPanel { Margin = new(0, 4, 0, 6) };
        both.Children.Add(top);
        both.Children.Add(track);
        return both;
    }

    private IEnumerable<ToggleButton> DayChips => Days.Children.OfType<ToggleButton>();

    private void NewReminderClicked(object sender, RoutedEventArgs e)
    {
        if (Days.Children.Count == 0)
            foreach (var day in Enum.GetValues<DayOfWeek>())
            {
                var chip = new ToggleButton { Content = day.ToString()[..2], Tag = day, Style = (Style)FindResource("DayChip") };
                AutomationProperties.SetName(chip, day.ToString());
                chip.Click += FormChanged;
                Days.Children.Add(chip);
            }
        NudgeTitle.Text = "";
        NudgeTime.Text = DateTime.Now.AddHours(1).ToString("HH':00'", CultureInfo.InvariantCulture);
        SetDays(Enum.GetValues<DayOfWeek>());
        ShowForm(true);
        NudgeTitle.Focus();
    }

    /// The form takes the habits' place, so the page stays readable.
    private void ShowForm(bool on)
    {
        ReminderForm.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        HabitPanel.Visibility = NewReminder.Visibility = on ? Visibility.Collapsed : Visibility.Visible;
    }

    private void CancelReminderClicked(object sender, RoutedEventArgs e) => ShowForm(false);

    private void SetDays(DayOfWeek[] days)
    {
        foreach (var chip in DayChips) chip.IsChecked = days.Contains((DayOfWeek)chip.Tag);
        FormChanged(this, new());
    }

    private void PresetClicked(object sender, RoutedEventArgs e) => SetDays(((FrameworkElement)sender).Tag switch
    {
        "weekdays" => Enum.GetValues<DayOfWeek>().Where(d => d is not (DayOfWeek.Saturday or DayOfWeek.Sunday)).ToArray(),
        "weekends" => [DayOfWeek.Saturday, DayOfWeek.Sunday],
        _ => Enum.GetValues<DayOfWeek>(),
    });

    private DayOfWeek[] ChosenDays() => DayChips.Where(c => c.IsChecked == true).Select(c => (DayOfWeek)c.Tag).ToArray();

    private TimeSpan? ChosenTime() =>
        NudgeTime.Text.Contains(':') && TimeSpan.TryParse(NudgeTime.Text.Trim(), CultureInfo.InvariantCulture, out var at)
        && at >= TimeSpan.Zero && at < TimeSpan.FromDays(1) ? at : null;

    /// Says why Save is greyed out.
    private void FormChanged(object sender, RoutedEventArgs e)
    {
        var why = NudgeTitle.Text.Trim().Length == 0 ? "Type what to remind you about."
            : ChosenDays().Length == 0 ? "Pick at least one day."
            : ChosenTime() == null ? "Give the time like 09:30 or 18:00." : "";
        NudgeProblem.Text = why;
        SaveReminder.IsEnabled = why.Length == 0;
    }

    private void AddSchedule(object sender, RoutedEventArgs e)
    {
        if (!SaveReminder.IsEnabled || ChosenTime() is not { } at) return;
        watcher.Perform(new Wellbeing(WellbeingKind.Weekly, NudgeTitle.Text.Trim().ToLowerInvariant(), Schedule: new Schedule(ChosenDays(), at.Hours, at.Minutes)));
        ShowForm(false);
        FillCare();
    }
}
