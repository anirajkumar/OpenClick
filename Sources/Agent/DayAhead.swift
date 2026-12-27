import Foundation

/// The day ahead: what is on it, in which order, and how the mascot puts it. Pure.
struct DayAhead: Equatable {
    enum Kind { case overdue, pinned, event, reminder }

    struct Item: Equatable {
        var title: String
        var time: Date?   // nil: any time today
        var kind: Kind
    }

    /// One thing the mascot says, and the row it is about.
    struct Line: Equatable {
        var text: String
        var row: Int?
    }

    static let most = 8

    let items: [Item]
    let hidden: Int
    let habits: [String]

    /// Late things first, then what has no time, then by the clock.
    init(items: [Item], habits: [String] = []) {
        func rank(_ item: Item) -> Int { item.kind == .overdue ? 0 : item.time == nil ? 1 : 2 }
        let sorted = items.enumerated().sorted { a, b in
            let (x, y) = (rank(a.element), rank(b.element))
            if x != y { return x < y }
            let (s, t) = (a.element.time ?? .distantPast, b.element.time ?? .distantPast)
            return s == t ? a.offset < b.offset : s < t
        }.map(\.element)
        // A long list of late things must not push today's off the card.
        let late = sorted.filter { $0.kind == .overdue }, rest = sorted.filter { $0.kind != .overdue }
        let lateShown = min(late.count, max(2, Self.most - rest.count))
        self.items = Array(late.prefix(lateShown)) + Array(rest.prefix(Self.most - lateShown))
        hidden = sorted.count - self.items.count
        self.habits = habits.sorted()
    }

    static func greeting(at date: Date, name: String, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let part = hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return name.isEmpty ? part : "\(part), \(name)"
    }

    /// `clock` writes a time the way you read it ("5:00 PM").
    func script(greeting: String, canRead: Bool = true, clock: (Date) -> String) -> [Line] {
        let total = items.count + hidden
        let count = total == 1 ? "There is one thing for today." : "There are \(total) things for today."
        var lines = [Line(text: "\(greeting)! " + (total > 0 ? count : canRead ? "Nothing is planned for today." : "Let me see your calendar and I'll tell you what's ahead."), row: nil)]
        for (row, item) in items.enumerated() {
            let at = item.time.map(clock)
            let text: String
            switch item.kind {
            case .overdue: text = "Still waiting from before: \(item.title)."
            case .pinned: text = at.map { "Pinned for \($0): \(item.title)." } ?? "Pinned: \(item.title)."
            case .event: text = at.map { "At \($0), \(item.title)." } ?? "All day: \(item.title)."
            case .reminder: text = at.map { "Remember, at \($0): \(item.title)." } ?? "Some time today: \(item.title)."
            }
            lines.append(Line(text: text, row: row))
        }
        if hidden > 0 { lines.append(Line(text: "And \(hidden) more. Ask me for your reminders to hear them.", row: nil)) }
        let nudges = habits.isEmpty ? "" : "I'll also nudge you to \(habits.count == 1 ? habits[0] : habits.dropLast().joined(separator: ", ") + " and " + habits.last!). "
        lines.append(Line(text: nudges + "Have a good day!", row: nil))
        return lines
    }

    /// The day this belongs to. It turns at five in the morning, so working past midnight isn't a new day.
    static func day(_ now: Date, calendar: Calendar = .current) -> String {
        UsageLog.day(now.addingTimeInterval(-5 * 3600), calendar: calendar)
    }

    /// Once a day, when you are really there: awake, unlocked and touching the Mac.
    static func isTime(_ now: Date, shown: String?, idle: Double, visible: Bool, calendar: Calendar = .current) -> Bool {
        visible && idle < 20 && shown != day(now, calendar: calendar)
    }

    /// "What's my day like", "show my day ahead", "brief me".
    static func isRequest(_ raw: String) -> Bool {
        let text = raw.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let ask = #"^(please |can you |could you )?((show|tell|give|read)( me)?( about)?|what's|what is|what does|how's|how is|how does) (my day( today)?|(my|the) day( ahead| look( like)?| like| summary)( today)?|(my|the) (daily|morning) (summary|briefing))$"#
        return text.range(of: ask, options: .regularExpression) != nil || ["brief me", "my day", "my day ahead", "day ahead"].contains(text)
    }
}
