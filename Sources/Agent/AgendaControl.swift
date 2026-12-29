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
    /// What the mascot is telling you right now: a passing reminder, else the oldest sticky one.
    @Published private(set) var announcement: String? { didSet { refreshBubble() } }
    @Published private(set) var jumping = false
    static let secondsKey = "OpenClickReminderSeconds"
    private static let stickyKey = "OpenClickStickyReminders"
    private struct Sticky: Codable { var title: String; var due: Date }
    private var passing: String? { didSet { update() } }
    private var stickyTimer: Timer?
    private var stickies: [Sticky] = UserDefaults.standard.data(forKey: stickyKey)
        .flatMap { try? JSONDecoder().decode([Sticky].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(stickies), forKey: Self.stickyKey); watchStickies() }
    }
    private var dueStickies: [Sticky] { stickies.filter { $0.due <= Date() }.sorted { $0.due < $1.due } }

    private func watchStickies() {
        if stickies.isEmpty {
            stickyTimer?.invalidate()
            stickyTimer = nil
        } else if stickyTimer == nil {
            stickyTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.update() }
            }
        }
        update()
    }

    private func update() {
        let due = dueStickies
        // Reminders are private: not on screen while you're away.
        let armed = GuardControl.shared.armed
        if !armed {
            for sticky in due where told.insert("sticky|\(sticky.title)|\(sticky.due.timeIntervalSince1970)").inserted {
                announce(sticky.title)
            }
        }
        let next = due.first.map { "📌 \($0.title)\n" + (due.count > 1 ? "+\(due.count - 1) more. " : "") + "Tap or say “got it”." }
        let text = armed ? nil : passing ?? next
        if announcement != text { announcement = text }
    }

    /// A tap or "got it" closes what is showing.
    func acknowledge(all: Bool = false) {
        if all { stickies = [] } else if passing == nil, let first = dueStickies.first,
                  let index = stickies.firstIndex(where: { $0.title == first.title && $0.due == first.due }) {
            stickies.remove(at: index)
        }
        passing = nil
    }

    private func jump(for seconds: Double) {
        jumping = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.passing == nil { self?.jumping = false }
        }
    }

    private var seconds: Double {
        let saved = UserDefaults.standard.integer(forKey: Self.secondsKey)
        return saved > 0 ? Double(saved) : 20
    }

    /// The tone, the voice and a few hops.
    private func announce(_ message: String) {
        jump(for: seconds)
        if AgentWindowController.shared.isOnScreen { AgentWindowController.shared.show() }
        guard Speaker.shared.enabled else { return }
        NSSound(named: "Glass")?.play()
        toSay.append(message)
        guard toSay.count == 1 else { return }   // the one waiting to speak says this one too
        Task {
            // Let the tone finish before the voice starts.
            try? await Task.sleep(nanoseconds: 800_000_000)
            var greeting = "Hey Boss! "
            while let next = toSay.first {
                // One after the other, and never over something being said. Half a minute at most.
                for _ in 0..<100 where Speaker.shared.isSpeaking { try? await Task.sleep(nanoseconds: 300_000_000) }
                if GuardControl.shared.armed { toSay = []; return }
                Speaker.shared.say(greeting + next.replacingOccurrences(of: "\n", with: ". "))
                greeting = ""
                toSay.removeFirst()
            }
        }
    }
    private var toSay: [String] = []
    @Published private(set) var timerEnd: Date? { didSet { refreshBubble() } }
    private static let timerKey = "OpenClickTimer"
    private var countdown: CountdownTimer? = UserDefaults.standard.data(forKey: timerKey)
        .flatMap { try? JSONDecoder().decode(CountdownTimer.self, from: $0) } {
        didSet {
            UserDefaults.standard.set(countdown.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.timerKey)
            timerEnd = countdown?.end
        }
    }
    private var bubbleWatch: Timer?
    private var bubbleShows: String?

    /// Returns its length in words.
    private func startTimer(_ seconds: TimeInterval) -> String {
        passing = nil
        let length = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
        countdown = CountdownTimer(end: Date().addingTimeInterval(seconds), length: length)
        return length
    }

    /// Looks at the clock, because a timer of the system's own stands still while the Mac sleeps.
    private func checkTimer() {
        guard let message = countdown?.message() else { return }
        countdown = nil
        if !message.isEmpty { alert(message) }
    }

    /// With the window away, the floating mascot holds the reminder or the countdown.
    private func refreshBubble() {
        let needed = announcement != nil || timerEnd != nil
        if needed, bubbleWatch == nil {
            // Catches the window being minimised or brought back.
            let watch = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkTimer(); self?.refreshBubble() }
            }
            RunLoop.main.add(watch, forMode: .common)
            bubbleWatch = watch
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
            return "Timer set for \(startTimer(seconds))."
        case .cancelTimer:
            guard timerEnd != nil else { return "No timer is running." }
            countdown = nil
            return "Timer cancelled."
        case .sticky(let title, let when):
            stickies.append(Sticky(title: title, due: when ?? Date()))
            return when.map { "Sticky reminder set, \(say($0)): \(title)." } ?? "Pinned. It stays until you say got it."
        case .askSticky:
            return "What should I pin for you?"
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
            let pinned = stickies.isEmpty ? "" : " Sticky: " + stickies.map(\.title).joined(separator: ", ") + "."
            guard !open.isEmpty else { return "You have no open reminders." + pinned }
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

    /// Whether macOS already lets it read either one. Never asks.
    static var canRead: Bool {
        EKEventStore.authorizationStatus(for: .event).rawValue == 3 || EKEventStore.authorizationStatus(for: .reminder).rawValue == 3
    }

    /// From a button that says so. Doesn't switch the alerts on.
    func askToRead() async {
        _ = await access(.event)
        _ = await access(.reminder)
    }

    /// What is left of today, with whatever macOS already allows.
    func dayAhead() async -> DayAhead {
        let calendar = Calendar.current, now = Date(), start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        var items: [DayAhead.Item] = []
        if EKEventStore.authorizationStatus(for: .event).rawValue == 3 {
            items += events(now, end).filter { $0.status != .canceled }.map {
                .init(title: $0.title ?? "Untitled", time: $0.isAllDay || $0.startDate < start ? nil : $0.startDate, kind: .event)
            }
        }
        if EKEventStore.authorizationStatus(for: .reminder).rawValue == 3 {
            items += await openReminders(dueBy: end).compactMap { reminder in
                guard let parts = reminder.dueDateComponents, let due = calendar.date(from: parts), due < end else { return nil }
                let late = due < (parts.hour == nil ? start : now)
                return .init(title: reminder.title ?? "Untitled", time: parts.hour == nil && !late ? nil : due, kind: late ? .overdue : .reminder)
            }
        }
        items += stickies.filter { $0.due < end }.map { .init(title: $0.title, time: $0.due > now ? $0.due : nil, kind: .pinned) }
        for (title, stored) in WellbeingControl.shared.schedules {
            guard let set = Wellbeing.Schedule(stored: stored), set.days.contains(calendar.component(.weekday, from: now)),
                  let time = calendar.date(bySettingHour: set.hour, minute: set.minute, second: 0, of: now), time > now else { continue }
            items.append(.init(title: title, time: time, kind: .reminder))
        }
        return DayAhead(items: items, habits: Array(WellbeingControl.shared.nudges.keys))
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
        watchStickies()
        if timerEnd != countdown?.end { timerEnd = countdown?.end }   // one still running when OpenClick last quit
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
        if GuardControl.shared.armed {
            let time = Date().formatted(date: .omitted, time: .shortened)   // "in 10 minutes" is old news by then
            GuardControl.shared.hold { [weak self] in self?.alert("At \(time): \(message)") }
            return
        }
        // Added to one still showing, so neither is lost.
        let text = (passing ?? "Hey Boss!") + "\n" + message
        passing = text
        announce(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.passing == text { self?.passing = nil; self?.jumping = false }
        }
    }
}
