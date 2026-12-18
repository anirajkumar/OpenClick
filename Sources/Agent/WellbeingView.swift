import SwiftUI

/// Settings: healthy habits, your own reminders, and today's computer use.
struct WellbeingFields: View {
    var today = WellbeingControl.shared.today
    @State private var nudges = WellbeingControl.shared.nudges
    @State private var schedules = WellbeingControl.shared.schedules
    @State private var adding = false
    @State private var title = ""
    @State private var days: Set<Int> = Set(1...7)
    @State private var time = Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
    @AppStorage(WellbeingControl.trackKey) private var track = false
    @AppStorage(WellbeingControl.limitKey) private var limit = 5

    private struct Habit {
        let icon, name, title: String
        let color: Color
        let minutes: Int
    }
    private static let habits = [
        Habit(icon: "drop.fill", name: "Drink water", title: "drink water", color: .blue, minutes: 45),
        Habit(icon: "figure.walk", name: "Stand up", title: "stand up for a while", color: .green, minutes: 60),
        Habit(icon: "eye.fill", name: "Rest your eyes", title: "rest your eyes", color: .purple, minutes: 20),
    ]
    private static let intervals = [10, 15, 20, 30, 45, 60, 90, 120]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Healthy habits", "While you’re at the computer") {
                ForEach(Self.habits, id: \.title) { habit in
                    habitRow(habit.icon, habit.name, habit.title, habit.color, habit.minutes)
                }
                // The ones you set by voice.
                ForEach(nudges.keys.filter { name in !Self.habits.contains { $0.title == name } }.sorted(), id: \.self) { name in
                    habitRow("bell.fill", name.prefix(1).uppercased() + name.dropFirst(), name, PanelStyle.orange, nudges[name] ?? 30)
                }
            }
            section("My reminders", "At a set time") {
                ForEach(schedules.keys.sorted(), id: \.self) { name in scheduleRow(name) }
                if adding { form } else {
                    Button { adding = true } label: {
                        Label("New reminder", systemImage: "plus.circle.fill").font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4])))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            usage
        }
    }

    private func section<Content: View>(_ name: String, _ detail: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.system(size: 12, weight: .bold, design: .rounded))
                Spacer()
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            content()
        }
    }

    private func badge(_ icon: String, _ color: Color, on: Bool) -> some View {
        Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(on ? Color.white : Color.secondary)
            .frame(width: 30, height: 30)
            .background(Circle().fill(on ? color.opacity(0.85) : Color.white.opacity(0.08)))
    }

    private func habitRow(_ icon: String, _ name: String, _ key: String, _ color: Color, _ standard: Int) -> some View {
        let minutes = nudges[key]
        return HStack(spacing: 10) {
            badge(icon, color, on: minutes != nil)
            Text(name).font(.system(size: 12, weight: .medium)).lineLimit(2)
            Spacer(minLength: 4)
            if let minutes {
                Menu("Every \(minutes) min") {
                    ForEach(Self.intervals, id: \.self) { value in Button("\(value) minutes") { setNudge(key, value) } }
                }
                .font(.system(size: 11)).fixedSize()
            }
            Toggle(name, isOn: Binding(get: { minutes != nil }, set: { setNudge(key, $0 ? standard : nil) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(8).glassCard(radius: 12)
    }

    private func scheduleRow(_ name: String) -> some View {
        HStack(spacing: 10) {
            badge("clock.fill", PanelStyle.pink, on: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 12, weight: .medium))
                Text(Wellbeing.Schedule(stored: schedules[name] ?? "")?.text ?? "").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { changeSchedules { $0[name] = nil } } label: { Image(systemName: "trash").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("Delete").accessibilityLabel("Delete \(name)")
        }
        .padding(8).glassCard(radius: 12)
    }

    private var form: some View {
        let name = title.trimmingCharacters(in: .whitespaces)
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Remind me to… (take my medicine)", text: $title).textFieldStyle(.roundedBorder).onSubmit(add)
            HStack(spacing: 5) {
                preset("Every day", Set(1...7))
                preset("Weekdays", Set(2...6))
                preset("Weekends", [1, 7])
            }
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { day in
                    Button { if days.remove(day) == nil { days.insert(day) } } label: {
                        Text(String(Wellbeing.Schedule.names[day - 1].prefix(2))).font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .background(Capsule().fill(days.contains(day) ? AnyShapeStyle(PanelStyle.gradient) : AnyShapeStyle(Color.white.opacity(0.1))))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Wellbeing.Schedule.names[day - 1])
                    .accessibilityValue(days.contains(day) ? "On" : "Off")
                }
            }
            HStack {
                Text("At").font(.system(size: 12))
                DatePicker("At", selection: $time, displayedComponents: .hourAndMinute).labelsHidden()
                Spacer()
                Button("Cancel") { adding = false; title = "" }
                Button("Save", action: add).buttonStyle(.borderedProminent).tint(PanelStyle.orange).disabled(name.isEmpty || days.isEmpty)
            }
            if name.isEmpty || days.isEmpty {
                Text(name.isEmpty ? "Type what to remind you about." : "Pick at least one day.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(10).glassCard(radius: 12, highlight: true)
    }

    private func preset(_ label: String, _ value: Set<Int>) -> some View {
        Button(label) { days = value }.buttonStyle(.plain).font(.system(size: 11))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .overlay(Capsule().stroke(days == value ? PanelStyle.orange : Color.white.opacity(0.2)))
    }

    private var usage: some View {
        let current = today.day == UsageLog.day(Date()) ? today : Wellbeing.Day()
        let top = current.seconds.sorted { $0.value > $1.value }.prefix(3)
        return section("Computer use", "Kept on this Mac only") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    badge("chart.bar.fill", PanelStyle.orange, on: track)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track ? "Today: \(Wellbeing.Day.span(current.seconds.values.reduce(0, +)))" : "Track my computer use")
                            .font(.system(size: 12, weight: .medium))
                        Text(track ? "Time in apps and videos in your browser" : "See where your day goes")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Toggle("Track my computer use", isOn: Binding(get: { track }, set: { track = $0; WellbeingControl.shared.start() }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                if track {
                    ForEach(top, id: \.key) { app, seconds in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(app).lineLimit(1)
                                Spacer()
                                Text(Wellbeing.Day.span(seconds)).foregroundStyle(.secondary)
                            }
                            .font(.system(size: 11))
                            bar(Double(seconds) / Double(max(1, top.first?.value ?? 1)), PanelStyle.orange)
                        }
                    }
                    HStack {
                        Text("Videos: \(current.videos.count) of \(max(1, limit))").font(.system(size: 11, weight: .medium))
                        Spacer()
                        Stepper("Daily limit", value: $limit, in: 1...50).font(.system(size: 11))
                    }
                    bar(Double(current.videos.count) / Double(max(1, limit)), current.videos.count > limit ? .red : .green)
                    Button("Clear today’s record") { WellbeingControl.shared.clear() }.buttonStyle(.link).font(.system(size: 11))
                }
            }
            .padding(8).glassCard(radius: 12)
        }
    }

    private func bar(_ share: Double, _ color: Color) -> some View {
        GeometryReader { space in
            Capsule().fill(Color.white.opacity(0.1))
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: space.size.width * min(1, max(0, share))) }
        }
        .frame(height: 5)
    }

    private func setNudge(_ key: String, _ minutes: Int?) {
        nudges = WellbeingControl.shared.nudges
        nudges[key] = minutes
        WellbeingControl.shared.nudges = nudges
    }

    private func changeSchedules(_ edit: (inout [String: String]) -> Void) {
        schedules = WellbeingControl.shared.schedules
        edit(&schedules)
        WellbeingControl.shared.schedules = schedules
    }

    private func add() {
        let name = title.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !days.isEmpty else { return }
        let at = Calendar.current.dateComponents([.hour, .minute], from: time)
        changeSchedules { $0[name] = Wellbeing.Schedule(days: days, hour: at.hour ?? 0, minute: at.minute ?? 0).stored }
        title = ""
        adding = false
    }
}
