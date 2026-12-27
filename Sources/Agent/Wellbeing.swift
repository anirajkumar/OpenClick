import CryptoKit
import Foundation

/// Repeating nudges, time at the computer and a daily video limit. Parsing and counting only. Pure.
enum Wellbeing: Equatable {
    case every(title: String, minutes: Int)
    case weekly(title: String, schedule: Schedule)
    case stop(title: String?)   // nil: all of them
    case list
    case screenTime
    case videos

    static func parse(_ raw: String) -> Wellbeing? {
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"^(hey click[, ]+)?(please |can you |could you )?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "^remember to ", with: "remind me to ", options: .regularExpression)
        func groups(_ pattern: String) -> [String]? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
        if let weekly = parseWeekly(text) { return weekly }
        if let found = groups(#"^remind me (?:to )?(.+?) every (\d+ |an? |half an? )?(minute|min|hour)s?$"#) {
            let amount = found[1].trimmingCharacters(in: .whitespaces)
            let unit = found[2] == "hour" ? 60.0 : 1
            let count = amount.hasPrefix("half") ? 0.5 : Double(amount) ?? 1
            return .every(title: found[0], minutes: max(1, Int(count * unit)))
        }
        if groups(#"^stop (all )?(the |my )?(reminders|nudges|reminding me)$"#) != nil { return .stop(title: nil) }
        if let found = groups(#"^stop reminding me (?:to |about )?(.+)$"#) { return .stop(title: found[0]) }
        if groups(#"^(what|show|list).*\b(nudges|repeating reminders|regular reminders)\b"#) != nil { return .list }
        if groups(#"^(how (much time|long) (have i|did i|i have|i've)\b.*\b(computer|mac|screen|apps?)\b|how much screen time\b|(what|show).*\b(screen time|computer usage|apps? (did )?i use))"#) != nil { return .screenTime }
        if groups(#"^how many (videos|reels|shorts)\b"#) != nil { return .videos }
        return nil
    }

    /// Days of the week (1 is Sunday) and a time.
    struct Schedule: Equatable {
        var days: Set<Int>
        var hour, minute: Int

        static let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

        var text: String {
            let which = days.count == 7 ? "every day" : days == [2, 3, 4, 5, 6] ? "weekdays"
                : days.sorted().map { Self.names[$0 - 1] }.joined(separator: ", ")
            return "\(which) at \(String(format: "%d:%02d", hour, minute))"
        }

        /// Kept in preferences as "2,5|18:00".
        var stored: String { days.sorted().map(String.init).joined(separator: ",") + "|\(hour):\(minute)" }

        init(days: Set<Int>, hour: Int, minute: Int) { (self.days, self.hour, self.minute) = (days, hour, minute) }

        init?(stored: String) {
            let parts = stored.split(separator: "|"), time = parts.last?.split(separator: ":").compactMap { Int($0) } ?? []
            guard parts.count == 2, time.count == 2 else { return nil }
            self.init(days: Set(parts[0].split(separator: ",").compactMap { Int($0) }.filter { (1...7).contains($0) }),
                      hour: time[0], minute: time[1])
        }

        /// Due from its time until ten minutes after, so a sleeping Mac doesn't nag hours later.
        func isDue(_ date: Date, calendar: Calendar = .current) -> Bool {
            let now = calendar.dateComponents([.weekday, .hour, .minute], from: date)
            let late = (now.hour ?? 0) * 60 + (now.minute ?? 0) - (hour * 60 + minute)
            return days.contains(now.weekday ?? 0) && (0..<10).contains(late)
        }
    }

    /// "… every Monday and Thursday at 7 am", "every weekday at 9:30 …".
    private static func parseWeekly(_ text: String) -> Wellbeing? {
        guard text.hasPrefix("remind me ") else { return nil }
        var rest = String(text.dropFirst(10)).replacingOccurrences(of: ".m.", with: "m").replacingOccurrences(of: ".m", with: "m")
        // "Every night", "every Monday evening", "daily … at 8 in the evening": the part of the day tells 8 pm from 8 am.
        var part: String?
        let parts = "(?:morning|afternoon|evening|night)"
        for (pattern, plain) in [("\\bdaily\\b", "every day"), (" o'?clock\\b", ""), ("\\bevery \(parts)\\b", "every day"),
                                 ("(?<=day|days) \(parts)s?\\b", ""), (" (?:in the|at) \(parts)\\b", "")] {
            guard let found = rest.range(of: pattern, options: .regularExpression) else { continue }
            part = part ?? ["morning", "afternoon", "evening", "night"].first { rest[found].contains($0) }
            rest.replaceSubrange(found, with: plain)
        }
        let day = "(?:sun|mon|tues|wednes|thurs|fri|satur)days?|weekdays?|weekends?|day"
        // "every Monday", "on Mondays and Fridays": a plain "on Friday" is a one-off for the calendar.
        let pattern = "\\b(?:(?:on )?every|on(?= \\w+days\\b)) (?:\(day))\\b(?:(?:, and| and|,)? (?:every )?(?:\(day))\\b)*"
        guard let when = rest.range(of: pattern, options: .regularExpression) else { return nil }
        var days: Set<Int> = []
        for word in rest[when].split(whereSeparator: { !$0.isLetter }) {
            if word == "day" { days = Set(1...7) }
            else if word.hasPrefix("weekday") { days.formUnion(2...6) }
            else if word.hasPrefix("weekend") { days.formUnion([1, 7]) }
            else if let index = names7.firstIndex(where: { word.hasPrefix($0) }) { days.insert(index + 1) }
        }
        rest.removeSubrange(when)
        let clock = #"\b(?:at )?(\d{1,2})(?::(\d\d))? ?(am|pm)?\b"#
        guard !days.isEmpty, let regex = try? NSRegularExpression(pattern: clock) else { return nil }
        // No time said: a usual one for that part of the day. The reply says which.
        var hour = ["morning": 8, "afternoon": 14, "evening": 18, "night": 21][part ?? ""] ?? 0, minute = 0
        if let match = regex.matches(in: rest, range: NSRange(rest.startIndex..., in: rest)).last(where: {
                  // A bare number only counts as a time after "at" or with am/pm or minutes.
                  let whole = Range($0.range, in: rest).map { String(rest[$0]) } ?? ""
                  return whole.hasPrefix("at ") || $0.range(at: 2).location != NSNotFound || $0.range(at: 3).location != NSNotFound
              }), let time = Range(match.range, in: rest) {
        func group(_ i: Int) -> String? { Range(match.range(at: i), in: rest).map { String(rest[$0]) } }
        hour = Int(group(1) ?? "") ?? 0
        minute = Int(group(2) ?? "") ?? 0
        if let half = group(3) { hour = hour % 12 + (half == "pm" ? 12 : 0) }
        else if part == "afternoon" || part == "evening" || part == "night" && (5...11).contains(hour), hour < 12 { hour += 12 }
        else if part == "night" || part == "morning", hour == 12 { hour = 0 }
        rest.removeSubrange(time)
        } else if part == nil { return nil }
        guard hour < 24, minute < 60 else { return nil }
        let title = rest.split(separator: " ").joined(separator: " ")
            .replacingOccurrences(of: #"^(to|about) "#, with: "", options: .regularExpression)
        return .weekly(title: title.isEmpty ? "check your reminder" : title, schedule: Schedule(days: days, hour: hour, minute: minute))
    }

    private static let names7 = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// The video a page address shows, or nil. Feeds and search pages aren't videos.
    static func videoID(_ url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.path.split(separator: "/").map(String.init)
        func on(_ site: String) -> Bool { host == site || host.hasSuffix("." + site) }
        let next = path.count > 1 ? path[1] : nil
        var id: String?
        if on("youtube.com") {
            if path.first == "watch" {
                id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            } else if path.first == "shorts" { id = next }
        } else if on("instagram.com") {
            if path.first == "reel" || path.first == "reels" { id = next }
        } else if on("tiktok.com") {
            if path.count > 2 && path[1] == "video" { id = path[2] }
        } else if on("netflix.com") {
            if path.first == "watch" { id = next }
        } else if on("facebook.com") {
            if path.first == "reel" { id = next }
        } else if on("vimeo.com") {
            if let first = path.first, Int(first) != nil { id = first }
        }
        return id.map { "\(host.replacingOccurrences(of: "www.", with: ""))/\($0)" }
    }

    /// Counts working time towards each nudge (title -> minutes) and returns those now due.
    /// `idle` is the time since the last touch; `gap` the time since the last count, which is long
    /// only when the Mac slept (idle time doesn't include sleep).
    static func due(_ nudges: [String: Int], waited: inout [String: Int], tick: Int, idle: Double, gap: Double, watching: Bool = false) -> [String] {
        waited = waited.filter { nudges[$0.key] != nil }   // switched off: starts afresh next time
        let away = watching ? 0 : idle
        // Opening the laptop, or coming back after half an hour, starts every count again.
        if gap >= 300 || away >= 1800 { waited = [:] }
        guard away < 300 else {
            // Five minutes away is already a rest for eyes and legs.
            for title in nudges.keys where title.range(of: #"\b(eyes?|stand|break|stretch|rest|walk)"#, options: [.regularExpression, .caseInsensitive]) != nil { waited[title] = 0 }
            return []
        }
        return nudges.keys.sorted().filter { title in
            waited[title, default: 0] += tick
            guard waited[title, default: 0] >= nudges[title, default: 0] * 60 else { return false }
            waited[title] = 0
            return true
        }
    }

    /// What was used on one day. Video addresses are kept only as fingerprints.
    struct Day: Codable, Equatable {
        var day = ""
        var seconds: [String: Int] = [:]   // app name -> time
        var videos: Set<String> = []

        /// True when this video is new today.
        mutating func watched(_ id: String) -> Bool {
            videos.insert(SHA256.hash(data: Data(id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()).inserted
        }

        static func span(_ seconds: Int) -> String {
            let minutes = seconds / 60
            return minutes < 60 ? "\(minutes) minute\(minutes == 1 ? "" : "s")" : "\(minutes / 60) h \(minutes % 60) min"
        }

        var summary: String {
            guard !seconds.isEmpty else { return "I have no computer time recorded today yet." }
            let top = seconds.sorted { $0.value > $1.value }.prefix(4).map { "\($0.key) \(Self.span($0.value))" }
            return "Today: \(Self.span(seconds.values.reduce(0, +))) at the computer. Most used: \(top.joined(separator: ", "))."
        }
    }

    /// Warn on the first video over the limit, then every five more.
    static func warns(count: Int, limit: Int) -> Bool { count > limit && (count - limit - 1) % 5 == 0 }
}
