import AppKit
import ApplicationServices

/// Watches the time: nudges on a schedule, and, only if you switch it on, keeps today's app
/// time and video count on this Mac. Nothing is sent anywhere.
@MainActor
final class WellbeingControl {
    static let shared = WellbeingControl()
    static let trackKey = "OpenClickTrackUsage", nudgesKey = "OpenClickNudges", limitKey = "OpenClickVideoLimit",
               schedulesKey = "OpenClickSchedules"
    private static let tick = 10

    private var timer: Timer?
    private var waited: [String: Int] = [:]   // nudge -> active seconds since it last spoke
    private var lastVideo: String?
    private var spoke: [String: String] = [:]   // schedule -> the day it last spoke

    var schedules: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: Self.schedulesKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.schedulesKey); start() }
    }

    private static var file: URL { Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("wellbeing.json") }
    private(set) var today = (try? JSONDecoder().decode(Wellbeing.Day.self, from: Data(contentsOf: file))) ?? Wellbeing.Day()

    var nudges: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: Self.nudgesKey) as? [String: Int] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.nudgesKey); start() }
    }

    var limit: Int {
        let value = UserDefaults.standard.integer(forKey: Self.limitKey)
        return value == 0 ? 5 : value
    }

    func start() {
        let needed = !nudges.isEmpty || !schedules.isEmpty || UserDefaults.standard.bool(forKey: Self.trackKey)
        if !needed { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(Self.tick), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    func clear() {
        today = Wellbeing.Day()
        try? FileManager.default.removeItem(at: Self.file)
    }

    func perform(_ request: Wellbeing) -> String {
        switch request {
        case .every(let title, let minutes):
            waited[title] = 0
            nudges[title] = minutes
            return "I'll remind you to \(title) every \(minutes) minute\(minutes == 1 ? "" : "s") while you're at the computer."
        case .weekly(let title, let schedule):
            schedules[title] = schedule.stored
            return "I'll remind you to \(title), \(schedule.text)."
        case .stop(let title):
            guard let title else { nudges = [:]; schedules = [:]; return "I've stopped all the regular reminders." }
            let found = nudges.keys.filter { $0.contains(title) || title.contains($0) }
            found.forEach { nudges[$0] = nil }
            let timed = schedules.keys.filter { $0.contains(title) || title.contains($0) }
            timed.forEach { schedules[$0] = nil }
            return found.isEmpty && timed.isEmpty ? "I wasn't reminding you about that." : "Okay, I'll stop."
        case .list:
            let lines = nudges.sorted { $0.key < $1.key }.map { "\($0.key) every \($0.value) minutes" }
                + schedules.sorted { $0.key < $1.key }.compactMap { title, stored in
                    Wellbeing.Schedule(stored: stored).map { "\(title) \($0.text)" }
                }
            return lines.isEmpty ? "No regular reminders are set." : lines.joined(separator: "; ") + "."
        case .screenTime, .videos:
            guard UserDefaults.standard.bool(forKey: Self.trackKey) else {
                return "I'm not keeping track yet. Tick Track my computer use in Settings."
            }
            rollOver()
            if request == .videos { return "You've watched \(today.videos.count) videos in your browser today. Your limit is \(limit)." }
            return today.summary
        }
    }

    private func rollOver() {
        let day = UsageLog.day(Date())
        if today.day != day { today = Wellbeing.Day(day: day) }
    }

    private func check() {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let tracking = UserDefaults.standard.bool(forKey: Self.trackKey)
        let app = NSWorkspace.shared.frontmostApplication
        let video = tracking ? app.flatMap(video(in:)) : nil
        // Watching counts as being there, even without touching anything.
        let present = idle < 300 || video != nil

        var due: [String] = []
        for (title, minutes) in nudges {
            if !present {   // a real break already counts as standing up
                if title.contains("stand") || title.contains("break") || title.contains("stretch") { waited[title] = 0 }
                continue
            }
            waited[title, default: 0] += Self.tick
            if waited[title, default: 0] >= minutes * 60 {
                waited[title] = 0
                due.append("Time to \(title).")
            }
        }

        // Set times fire whether or not you are touching the Mac.
        let day = UsageLog.day(Date())
        for (title, stored) in schedules where spoke[title] != day && Wellbeing.Schedule(stored: stored)?.isDue(Date()) == true {
            spoke[title] = day
            due.append("Reminder: \(title).")
        }

        if tracking && present {
            rollOver()
            if let name = app?.localizedName, name != "loginwindow" { today.seconds[name, default: 0] += Self.tick }
            // Seen twice in a row, so flicking past doesn't count.
            if let video, video == lastVideo, today.watched(video), Wellbeing.warns(count: today.videos.count, limit: limit) {
                due.append("That's \(today.videos.count) videos today, over your limit of \(limit). Time for something else?")
            }
            save()
        }
        lastVideo = video
        if !due.isEmpty { AgendaControl.shared.alert(due.joined(separator: "\n")) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(today) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        files.createFile(atPath: Self.file.path, contents: data, attributes: [.posixPermissions: 0o600])
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }

    /// The video open in the front browser window, read from the page address.
    private func video(in app: NSRunningApplication) -> String? {
        guard FastCommandParser.isBrowser(bundleID: app.bundleIdentifier ?? "") else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.1)
        guard let window: AXUIElement = value(root, kAXFocusedWindowAttribute) else { return nil }
        var queue = [window], index = 0
        while index < queue.count, index < 400 {
            let element = queue[index]
            index += 1
            if value(element, kAXRoleAttribute) as String? == "AXWebArea" {
                return (value(element, "AXURL") as URL?).flatMap(Wellbeing.videoID)
            }
            queue += value(element, kAXChildrenAttribute) as [AXUIElement]? ?? []
        }
        return nil
    }

    private func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var out: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success else { return nil }
        return out as? T
    }
}
