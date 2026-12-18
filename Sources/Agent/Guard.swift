import Foundation

/// The words and rules of Guard mode. Pure, so it can be tested without a camera.
enum GuardCommand: Equatable {
    case start(silent: Bool)
    case stop

    static func parse(_ raw: String) -> GuardCommand? {
        var text = raw.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"^((hey click|ok|okay|now|please|can you|could you|click|so|and|just)\b[,. ]*)+"#, with: "", options: .regularExpression)
        // "I'm stepping out for a while, just keep an eye on my laptop".
        text = text.replacingOccurrences(of: #"^(i'?m|i am|i'?ll be|i will be|i have to|i need to|i'?ve got to)\b[a-z' ]*\b(away|out|off|break|leaving|lunch|moment|minute|while)\b.*?(?=\b((silently|quietly|secretly) )?(guard|protect|watch|keep (an |a )?eye)\b)"#, with: "", options: .regularExpression)
        func matches(_ pattern: String) -> Bool { text.range(of: "^(\(pattern))$", options: .regularExpression) != nil }
        let mode = "(silent |spy )?(guard(ing)?( mode)?|spy mode)"
        if matches("(stop|end|exit|turn off|switch off|disable) (the )?(\(mode)|watching( my (laptop|mac|computer))?)")
            || matches("unlock( (the |my )?(laptop|mac|computer|guard))?|(i'?m|i am) back( (now|again|thanks|thank you|clicky?))*")
            || matches("i have returned|stand down|(stop|end) ((the |your )?(watchman( (role|mode|duty))?|watch( duty)?))") { return .stop }
        let thing = "(my |the |this )?(laptop|mac ?book|mac|computer|desk)"
        let tail = "( (silently|quietly|secretly|please|for me|in silent mode|in spy mode|for (a )?(while|bit|moment|few minutes)|(while|until|till) i[' a-z]*))*"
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
    /// "A Niraj Kumar" is Niraj, not A.
    static func firstName(_ full: String) -> String {
        full.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }.first { $0.count > 1 } ?? ""
    }

    static func greeting(owner: String) -> String {
        "Hi, \(owner.isEmpty ? "the owner" : owner) can't come to the laptop right now. Can I take a message?"
    }

    static let warning = "Please don't touch this laptop. I've taken a photo and I'm letting the owner know."

    /// What to tell you when Messages refuses, from the script's error output.
    static func sendProblem(_ output: String) -> String {
        if output.contains("-1743") { return "Allow OpenClick to control Messages in System Settings › Privacy & Security › Automation." }
        let code = output.range(of: #"\(-?\d+\)"#, options: .regularExpression).map { " " + output[$0] } ?? ""
        return "Messages didn't send it\(code). Check that Messages is signed in to iMessage."
    }

    /// A phone number or an email address, and nothing that could be anything else.
    static func address(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.range(of: #"^[^\s@"]+@[^\s@"]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil { return text }
        let number = text.replacingOccurrences(of: #"[ ()\-]"#, with: "", options: .regularExpression)
        return number.range(of: #"^\+?\d{7,15}$"#, options: .regularExpression) != nil ? number : nil
    }

    static func summary(visitors: Int, touches: Int, messages: Int, sent: Int = 0, failed: Int = 0) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        if visitors == 0 && touches == 0 && messages == 0 { return "Welcome back. Nobody came by." }
        var parts = [count(visitors, "visitor", "visitors")]
        if touches > 0 { parts.append("someone touched the laptop") }
        if messages > 0 { parts.append(count(messages, "message", "messages")) }
        // Said second, so it is heard even when replies are kept short.
        let alerts = failed > 0 ? " \(count(failed, "alert", "alerts")) could not be sent." : sent > 0 ? " I sent \(count(sent, "alert", "alerts")) to your phone." : ""
        return "Welcome back. \(parts.joined(separator: ", "))." + alerts
    }

    /// Whether a visitor's answer is worth keeping as a message.
    static func isMessage(_ text: String) -> Bool {
        let said = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return !["", "no", "no thanks", "no thank you", "nope", "nothing", "stop", "cancel"].contains(said)
    }
}
