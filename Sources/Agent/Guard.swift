import Foundation

/// The words and rules of Guard mode. Pure, so it can be tested without a camera.
enum GuardCommand: Equatable {
    case start(silent: Bool)
    case stop

    static func parse(_ raw: String) -> GuardCommand? {
        let text = raw.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"^((hey click|ok|okay|now|please|can you|could you)\b[,. ]*)+"#, with: "", options: .regularExpression)
        func matches(_ pattern: String) -> Bool { text.range(of: "^(\(pattern))$", options: .regularExpression) != nil }
        let mode = "(silent |spy )?(guard(ing)?( mode)?|spy mode)"
        if matches("(stop|end|exit|turn off|switch off|disable) (the )?(\(mode)|watching( my (laptop|mac|computer))?)")
            || matches("unlock( (the |my )?(laptop|mac|computer|guard))?|(i'?m|i am) back( (now|again|thanks|thank you|clicky?))*")
            || matches("i have returned|stand down|(stop|end) ((the |your )?(watchman( (role|mode|duty))?|watch( duty)?))") { return .stop }
        let thing = "(my |the |this )?(laptop|mac ?book|mac|computer|desk)"
        let tail = "( (silently|quietly|secretly|please|for me|in silent mode|in spy mode|while i[' a-z]*))*"
        guard matches("((silently|quietly|secretly) )?(guard|protect|watch( over)?|keep (an |a )?eye on) \(thing)\(tail)")
                || matches("((start|turn on|switch on|enable|activate) )?(the )?((silent |spy )guard( mode)?|guard mode|spy mode)\(tail)")
        else { return nil }
        return .start(silent: text.range(of: #"\b(silent|silently|quietly|secretly|spy)\b"#, options: .regularExpression) != nil)
    }
}

/// Turns a stream of "is there a face?" looks into arrivals.
struct Presence {
    private var seen = 0
    private var lastSeen = Date.distantPast
    private var here = false

    /// True once per visitor: two looks in a row, after nobody for half a minute.
    mutating func look(face: Bool, now: Date = Date()) -> Bool {
        if here && now.timeIntervalSince(lastSeen) > 30 { here = false; seen = 0 }
        guard face else { seen = 0; return false }
        seen += 1
        guard seen >= 2 else { return false }
        lastSeen = now
        defer { here = true }
        return !here
    }
}

enum GuardText {
    static func greeting(owner: String) -> String {
        "Hi, \(owner.isEmpty ? "the owner" : owner) can't come to the laptop right now. Can I take a message?"
    }

    static let warning = "Please don't touch this laptop. I've taken a photo and I'm letting the owner know."

    /// A phone number or an email address, and nothing that could be anything else.
    static func address(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.range(of: #"^[^\s@"]+@[^\s@"]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil { return text }
        let number = text.replacingOccurrences(of: #"[ ()\-]"#, with: "", options: .regularExpression)
        return number.range(of: #"^\+?\d{7,15}$"#, options: .regularExpression) != nil ? number : nil
    }

    static func summary(visitors: Int, touches: Int, messages: Int) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        if visitors == 0 && touches == 0 && messages == 0 { return "Welcome back. Nobody came by." }
        var parts = [count(visitors, "visitor", "visitors")]
        if touches > 0 { parts.append("someone touched the laptop") }
        if messages > 0 { parts.append(count(messages, "message", "messages")) }
        return "Welcome back. \(parts.joined(separator: ", "))."
    }

    /// Whether a visitor's answer is worth keeping as a message.
    static func isMessage(_ text: String) -> Bool {
        let said = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return !["", "no", "no thanks", "no thank you", "nope", "nothing", "stop", "cancel"].contains(said)
    }
}
