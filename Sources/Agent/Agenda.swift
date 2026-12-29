import Foundation

/// A timer by the clock on the wall, so it survives sleep and a restart.
struct CountdownTimer: Codable, Equatable {
    var end: Date
    var length: String

    /// What to say once it is over; empty when it ended too long ago to matter.
    func message(now: Date = Date()) -> String? {
        let late = now.timeIntervalSince(end)
        if late < 0 { return nil }
        if late < 60 { return "Time's up! Your \(length) timer is done." }
        return late > 86_400 ? "" : "Your \(length) timer ended at \(end.formatted(date: .omitted, time: .shortened))."
    }
}

/// "Remind me to…", "add … to my calendar", "what's on my calendar". Parsed on the Mac, no AI. Pure.
enum Agenda: Equatable {
    case remind(title: String, when: Date?)
    case event(title: String, when: Date?)
    case events(days: ClosedRange<Int>)   // 0 is today
    case reminders(day: Int?)   // nil: all of them; 0 today, 1 tomorrow
    case timer(seconds: TimeInterval)   // 0: no length said
    case cancelTimer
    case askWhat(when: Date?)   // "set a reminder", with nothing to remind about
    case sticky(title: String, when: Date?)   // stays on screen until you close it
    case askSticky(when: Date?)

    /// "Got it" closes the reminder on screen (false), "close all reminders" every one (true).
    /// Only asked while one is showing.
    static func acknowledgement(_ text: String) -> Bool? {
        let low = text.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
        func matches(_ pattern: String) -> Bool { low.range(of: pattern, options: .regularExpression) != nil }
        if matches(#"^(close|clear|dismiss|remove) (all( of)? (the |my )?((sticky|pinned) )?|(the |my )?(sticky|pinned) )(reminders|notes)$"#) { return true }
        if matches(#"^(ok(ay)?,? )?(got it|noted|acknowledged?|dismiss( it| that| (the )?reminder)?|close (the )?reminder|i('ve| have)? done (it|that))(,? (thanks|thank you))?$"#) { return false }
        return nil
    }

    /// A sticky one is an ordinary reminder with the word taken out.
    private static func sticky(_ text: String, now: Date) -> Agenda? {
        let marker = #"(?i)\b(sticky|pinned) |^pin (?=(a |an )?(reminder|note)\b)|,? (and )?(keep it |leave it )?(until|till) i (close|acknowledge|dismiss) it\b"#
        guard text.range(of: marker, options: .regularExpression) != nil else { return nil }
        var plain = text.replacingOccurrences(of: marker, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\bnote\b"#, with: "reminder", options: .regularExpression)
        if plain.range(of: #"(?i)^(a |an )?reminder\b"#, options: .regularExpression) != nil { plain = "set " + plain }
        switch parse(plain.replacingOccurrences(of: ":", with: " "), now: now) {
        case .remind(let title, let when): return .sticky(title: title, when: when)
        case .askWhat(let when): return .askSticky(when: when)
        default: return nil
        }
    }

    /// The answer to "What should I remind you about?".
    static func answer(_ said: String, when: Date?, now: Date = Date()) -> Agenda {
        let text = said.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
        guard case .remind(let title, let new)? = parse("remind me to " + text, now: now) else {
            return .remind(title: text, when: when)
        }
        return .remind(title: title, when: new ?? when)
    }

    static func parse(_ raw: String, now: Date = Date()) -> Agenda? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
            .replacingOccurrences(of: #"^((hey click|okay|ok|so|now|alright|all right|and|also|please|can you|could you|i want to|i need to)\b[,. ]*)*"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let pinned = sticky(text, now: now) { return pinned }
        let low = text.lowercased().replacingOccurrences(of: "’", with: "'")
        func has(_ pattern: String) -> Bool { low.range(of: pattern, options: .regularExpression) != nil }

        if has(#"^(cancel|stop|clear|delete|end) (the |my )?timer$"#) { return .cancelTimer }
        if has(#"^((set|start|put|run|create|give me)\b.*\btimer|timer|[\w-]+[ -](second|sec|minute|min|hour)s? timer)\b"#) {
            return .timer(seconds: duration(low))
        }

        // It has to be about your own day: "meeting notes" or "the events page" are something else.
        let mine = #"\b(my (calendar|schedule|agenda)|do i have\b.*\b(meetings?|events?|appointments?)|(meetings|events|appointments)( do i have| (for )?(today|tomorrow|this week)|$)|my (next|upcoming) (meeting|event|appointment))\b"#
        if has(#"^(what|what's|when|when's|show|read|tell me|do i have)\b"#) && has(mine) {
            return .events(days: has(#"\btomorrow\b"#) ? 1...1 : has(#"\b(week|next|upcoming)\b"#) ? 0...6 : 0...0)
        }
        if has(#"^(what|what's|when|when's|which|any|show|read|list|tell me|check|do i have|is there)\b.*\breminders?\b"#) {
            return .reminders(day: has(#"\btomorrow\b"#) ? 1 : has(#"\btoday\b"#) ? 0 : nil)
        }

        // "Remember to call Mum at 5" is a reminder; without a time it is something to know.
        if low.hasPrefix("remember to "), case .remind(let title, let when?)? = parse("remind me to " + text.dropFirst(12), now: now) {
            return .remind(title: title, when: when)
        }
        if has(#"^(remind me|(set|add|create|make|put) ((a|an|one|more|new|another|second|quick) ){0,3}reminder)\b"#) {
            var (rest, when) = split(text, now: now)
            rest = strip(rest, #"^(remind me|(set|add|create|make|put) ((a|an|one|more|new|another|second|quick) ){0,3}reminder)\b"#)
            rest = strip(rest, #"^\s*(to|about|that|for|of)\b"#)
            rest = tidy(rest)
            if ["", "reminder", "something", "me", "a"].contains(rest.lowercased()) { return .askWhat(when: when) }
            return .remind(title: rest, when: when)
        }
        let adds = has(#"^(add|create|put|schedule|book|set up)\b"#)
        if adds && has(#"\b(to|on|in|into) (my |the )?calendar\b"#) || has(#"^(add|create|schedule|book|set up) (an? )?(meeting|event|appointment)\b"#) {
            var (rest, when) = split(text, now: now)
            rest = strip(rest, #"\b(to|on|in|into) (my |the )?calendar\b"#)
            rest = strip(rest, #"^(add|create|put|schedule|book|set up)\b"#)
            rest = strip(rest, #"^\s*(an? )?(new )?(event|calendar event)\b"#)
            rest = strip(rest, #"^\s*(an?|called|named|for)\b"#)
            rest = tidy(rest)
            return .event(title: rest.isEmpty ? "Event" : rest.prefix(1).uppercased() + rest.dropFirst(), when: when)
        }
        return nil
    }

    /// "2 mins", "one minute 30 seconds", "half an hour": the lengths in the sentence, added up.
    private static func duration(_ text: String) -> TimeInterval {
        // "An hour and a half" and "two and a half hours" become "… hour 0.5 hour".
        let words = [(#"\b(\S+) and a half (hour|minute|min)s?\b"#, "$1 $2 0.5 $2"), (#"\b(hour|minute|min)s? and a half\b"#, "$1 0.5 $1"),
                     (#"\bthree[- ]quarters of an hour\b"#, "45 minutes"), (#"\b(a )?quarter of an hour\b"#, "15 minutes"), (#"\bhalf an? "#, "0.5 ")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
        let spelled = NumberFormatter()
        spelled.numberStyle = .spellOut
        spelled.locale = Locale(identifier: "en_US")
        let pattern = try! NSRegularExpression(pattern: #"([\d.]+|[a-z]+(?:-[a-z]+)?)[ -]?(hour|hr|minute|min|second|sec)s?\b"#)
        return pattern.matches(in: words, range: NSRange(words.startIndex..., in: words)).reduce(0) { total, match in
            let said = String(words[Range(match.range(at: 1), in: words)!]), unit = words[Range(match.range(at: 2), in: words)!]
            let count = Double(said) ?? (["a", "an"].contains(said) ? 1 : spelled.number(from: said)?.doubleValue ?? 0)
            return total + count * (unit.hasPrefix("h") ? 3600 : unit.hasPrefix("m") ? 60 : 1)
        }
    }

    /// The countdown, to the millisecond.
    static func clock(_ left: TimeInterval) -> String {
        let ms = max(0, Int((left * 1000).rounded()))
        let time = String(format: "%02d:%02d.%03d", ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        return ms >= 3_600_000 ? "\(ms / 3_600_000):\(time)" : time
    }

    private static func strip(_ text: String, _ pattern: String) -> String {
        text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
    }

    private static func tidy(_ text: String) -> String {
        strip(strip(text.split(separator: " ").joined(separator: " "), #"\s+(at|on|by|for)$"#), #"^(to|about)\s+"#)
    }

    /// Takes the time out of the sentence: "in 10 minutes", or anything macOS reads as a date.
    private static func split(_ text: String, now: Date) -> (rest: String, when: Date?) {
        // "in 10 minutes", "in an hour and a half", "in 2 hours 30 minutes".
        let count = "(?:\\d+(?:\\.\\d+)?|half an?|an?|one|two|three|four|five|six|seven|eight|nine|ten|twelve|fifteen|twenty|thirty|forty|forty-five|fifty|sixty|ninety)"
        let length = count + "(?: and a half)? (?:hour|hr|minute|min|second|sec)s?\\b(?: and a half\\b)?"
        if let range = text.range(of: "\\bin \(length)(?:,? (?:and )?\(length))*", options: [.regularExpression, .caseInsensitive]) {
            var rest = text
            rest.removeSubrange(range)
            return (rest, now.addingTimeInterval(duration(text[range].lowercased())))
        }
        if let range = text.range(of: #"\bin (\d+|an?|one) days?\b"#, options: [.regularExpression, .caseInsensitive]) {
            var rest = text
            rest.removeSubrange(range)
            return (rest, now.addingTimeInterval((Double(text[range].split(separator: " ")[1]) ?? 1) * 86_400))
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              var date = match.date, let range = Range(match.range, in: text) else { return (text, nil) }
        // "At 9" said at noon means tomorrow.
        if date < now && date > now.addingTimeInterval(-86_400) { date = date.addingTimeInterval(86_400) }
        var rest = text
        rest.removeSubrange(range)
        return (rest, date)
    }
}
