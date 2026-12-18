import AppKit
import EventKit

/// Reads and adds to the calendars and reminders already on this Mac (including any account added
/// in System Settings, such as Google or Outlook), and speaks up when something is due.
/// Nothing here goes to the AI.
@MainActor
final class AgendaControl: ObservableObject {
    static let shared = AgendaControl()
    static let alertsKey = "OpenClickAgendaAlerts"

    private let store = EKEventStore()
    private var timer: Timer?
    private var told: Set<String> = []
    /// What the mascot is telling you right now.
    @Published var announcement: String? { didSet { refreshBubble() } }
    @Published var timerEnd: Date? { didSet { refreshBubble() } }
    private var countdown: Timer?
    private var bubbleWatch: Timer?
    private var bubbleShows: String?

    private func startTimer(_ seconds: TimeInterval) {
        countdown?.invalidate()
        announcement = nil
        timerEnd = Date().addingTimeInterval(seconds)
        let length = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.timerEnd = nil
                self?.alert("Time's up! Your \(length) timer is done.")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        countdown = timer
    }

    /// With the window away, the floating mascot holds the reminder or the countdown.
    private func refreshBubble() {
        let needed = announcement != nil || timerEnd != nil
        if needed, bubbleWatch == nil {
            // Catches the window being minimised or brought back.
            bubbleWatch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshBubble() }
            }
        } else if !needed {
            bubbleWatch?.invalidate()
            bubbleWatch = nil
        }
        let now = AgentWindowController.shared.isOnScreen ? nil : announcement ?? timerEnd.map { "timer \($0.timeIntervalSince1970)" }
        guard now != bubbleShows else { return }
        bubbleShows = now
        if now == nil { FloatingMascot.shared.dismissBubble() }
        else if let announcement { FloatingMascot.shared.speak(announcement) }
        else if let timerEnd { FloatingMascot.shared.countDown(to: timerEnd) }
    }

    /// Asks macOS the first time. Only ever called because you asked for something.
    private func access(_ type: EKEntityType) async -> Bool {
        if #available(macOS 14.0, *) {
            return (try? await type == .event ? store.requestFullAccessToEvents() : store.requestFullAccessToReminders()) ?? false
        }
        return (try? await store.requestAccess(to: type)) ?? false
    }

    private static let denied = "Allow OpenClick under System Settings, Privacy and Security, then ask again."

    private func say(_ date: Date) -> String {
        date.formatted(Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.weekday(.wide).day().month().hour().minute())
    }

    func perform(_ request: Agenda) async -> String {
        switch request {
        case .timer(let seconds):
            guard seconds >= 1, seconds <= 86_400 else { return "For how long? Say, set a timer for 2 minutes." }
            startTimer(seconds)
            return "Timer started."
        case .cancelTimer:
            guard timerEnd != nil else { return "No timer is running." }
            countdown?.invalidate()
            timerEnd = nil
            return "Timer cancelled."
        case .remind(let title, let when):
            guard await access(.reminder) else { return Self.denied }
            let reminder = EKReminder(eventStore: store)
            reminder.title = title
            reminder.calendar = store.defaultCalendarForNewReminders()
            if let when {
                reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: when)
                reminder.addAlarm(EKAlarm(absoluteDate: when))
            }
            do { try store.save(reminder, commit: true) } catch { return "I couldn't save that reminder." }
            if when != nil { speakUp() }
            return "I'll remind you: \(title)" + (when.map { ", \(say($0))." } ?? ". No time set.")
        case .event(let title, let when):
            guard let when else { return "When is it? Say it again with a day and time." }
            guard await access(.event) else { return Self.denied }
            let event = EKEvent(eventStore: store)
            event.title = title
            event.startDate = when
            event.endDate = when.addingTimeInterval(3600)
            event.calendar = store.defaultCalendarForNewEvents
            event.addAlarm(EKAlarm(relativeOffset: -600))
            do { try store.save(event, span: .thisEvent) } catch { return "I couldn't add that to your calendar." }
            speakUp()
            return "Added \(title) to your calendar, \(say(when))."
        case .events(let days):
            guard await access(.event) else { return Self.denied }
            let today = Calendar.current.startOfDay(for: Date())
            let from = Calendar.current.date(byAdding: .day, value: days.lowerBound, to: today) ?? today
            let to = Calendar.current.date(byAdding: .day, value: days.upperBound + 1, to: today) ?? today
            let found = events(days.lowerBound == 0 ? Date() : from, to)
            guard !found.isEmpty else { return "Nothing on your calendar then." }
            return "You have \(found.count): " + found.prefix(8).map { "\($0.title ?? "Untitled") at \(say($0.startDate))" }.joined(separator: ", ") + "."
        case .askWhat:
            return "What should I remind you about, and when?"
        case .reminders(let day):
            guard await access(.reminder) else { return Self.denied }
            let open = await openReminders(dueBy: nil)
            guard !open.isEmpty else { return "You have no open reminders." }
            func names(_ list: [EKReminder]) -> String { list.prefix(8).map { $0.title ?? "Untitled" }.joined(separator: ", ") }
            guard let day else {
                let upcoming = open.compactMap { reminder in
                    reminder.dueDateComponents.flatMap(Calendar.current.date(from:)).map { (reminder, $0) }
                }.filter { $0.1 > Date() }.sorted { $0.1 < $1.1 }
                guard !upcoming.isEmpty else { return "Nothing is coming up. You have \(open.count) open, including: \(names(open))." }
                let next = upcoming.prefix(3).map { "\($0.0.title ?? "Untitled"), \(say($0.1))" }.joined(separator: "; ")
                return "Coming up: \(next). You have \(open.count) open in all."
            }
            let calendar = Calendar.current
            let start = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: Date())) ?? Date()
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
            let dated = open.compactMap { reminder in
                reminder.dueDateComponents.flatMap(calendar.date(from:)).map { (reminder, $0) }
            }
            let due = dated.filter { $0.1 >= start && $0.1 < end }.map(\.0)
            let overdue = day == 0 ? dated.filter { $0.1 < start }.count : 0
            let when = day == 0 ? "today" : "tomorrow"
            let older = overdue == 0 ? "" : " You also have \(overdue) overdue."
            return (due.isEmpty ? "Nothing is due \(when)." : "\(due.count) due \(when): \(names(due)).") + older
        }
    }

    private func events(_ from: Date, _ to: Date) -> [EKEvent] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
    }

    private func openReminders(dueBy: Date?) async -> [EKReminder] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: dueBy, calendars: nil)
        return await withCheckedContinuation { done in
            store.fetchReminders(matching: predicate) { done.resume(returning: $0 ?? []) }
        }
    }

    // MARK: - Alerts

    /// The Settings checkbox. False when macOS didn't allow either one.
    func setAlerts(_ on: Bool) async -> Bool {
        var allowed = false
        if on {
            let events = await access(.event), reminders = await access(.reminder)
            allowed = events || reminders
        }
        UserDefaults.standard.set(allowed, forKey: Self.alertsKey)
        start()
        return allowed
    }

    private func speakUp() {
        guard !UserDefaults.standard.bool(forKey: Self.alertsKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.alertsKey)
        start()
    }

    func start() {
        timer?.invalidate()
        timer = nil
        guard UserDefaults.standard.bool(forKey: Self.alertsKey) else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
        Task { await check() }
    }

    private func check() async {
        let now = Date()
        var lines: [String] = []
        if EKEventStore.authorizationStatus(for: .event).rawValue == 3 {   // full access
            for event in events(now, now.addingTimeInterval(600)) where !event.isAllDay && event.startDate > now {
                guard told.insert("\(event.eventIdentifier ?? event.title ?? "")|\(event.startDate.timeIntervalSince1970)").inserted else { continue }
                let minutes = max(1, Int(event.startDate.timeIntervalSince(now) / 60))
                lines.append("In \(minutes) minute\(minutes == 1 ? "" : "s"): \(event.title ?? "an event")")
            }
        }
        if EKEventStore.authorizationStatus(for: .reminder).rawValue == 3 {
            for reminder in await openReminders(dueBy: now) {
                guard let parts = reminder.dueDateComponents, parts.hour != nil,
                      let due = Calendar.current.date(from: parts), now.timeIntervalSince(due) < 1800,
                      told.insert("\(reminder.calendarItemIdentifier)|\(due.timeIntervalSince1970)").inserted else { continue }
                lines.append("Reminder: \(reminder.title ?? "something is due")")
            }
        }
        if !lines.isEmpty { alert(lines.joined(separator: "\n")) }
    }

    /// The mascot you already have says it: the window comes forward with the whole message, read aloud.
    func alert(_ message: String) {
        // Reminders are private: not for a visitor's eyes or ears.
        if GuardControl.shared.armed { GuardControl.shared.hold { [weak self] in self?.alert(message) }; return }
        let text = "Hey Boss!\n" + message
        announcement = text
        if AgentWindowController.shared.isOnScreen { AgentWindowController.shared.show() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            if self?.announcement == text { self?.announcement = nil }
        }
        guard Speaker.shared.enabled else { return }
        NSSound(named: "Glass")?.play()
        // Let the tone finish before the voice starts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            Speaker.shared.say("Hey Boss! " + message.replacingOccurrences(of: "\n", with: ". "))
        }
    }
}
