import CryptoKit
import Foundation

/// The words and rules of Guard mode. Pure, so it can be tested without a camera.
enum GuardCommand: Equatable {
    case start(silent: Bool)
    case stop

    /// While guarding, anything that sounds like "I'm back" asks to unlock: speech often
    /// garbles the start, and Touch ID still decides.
    static func isReturn(_ raw: String) -> Bool {
        if parse(raw) == .stop { return true }
        let text = raw.lowercased().replacingOccurrences(of: "’", with: "'")
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if has(#"\b(i'?m|i am|am) back\b"#) && text.split(separator: " ").count <= 10 { return true }
        // "back" alone, but not somebody asking for a call back.
        return text.split(separator: " ").count <= 8 && has(#"\b(back|unlock)\b"#)
            && !has(#"\b(call|text|ring|give|get|pay|bring|come|be|write|phone)( \w+)? back\b"#)
    }

    static func parse(_ raw: String) -> GuardCommand? {
        var text = raw.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"^((hey click|ok|okay|now|please|can you|could you|click|so|and|just)\b[,. ]*)+"#, with: "", options: .regularExpression)
        // "I'm stepping out for a while, just keep an eye on my laptop".
        text = text.replacingOccurrences(of: #"^(i'?m|i am|i'?ll be|i will be|i have to|i need to|i'?ve got to)\b[a-z' ]*\b(away|out|off|break|leaving|lunch|moment|minute|while)\b.*?(?=\b((silently|quietly|secretly) )?(guard|protect|watch|keep (an |a )?eye)\b)"#, with: "", options: .regularExpression)
        // Speech often writes "watch my laptop" as "what's my laptop"; only with a "while I'm away" after it.
        text = text.replacingOccurrences(of: #"^what'?s (?=(my|the|this) (laptop|mac|computer) (while|until|till) i)"#, with: "watch ", options: .regularExpression)
        // "Guard my laptop" is often heard as "guide my laptop", which means nothing else.
        text = text.replacingOccurrences(of: #"^(guide|god|card) (?=(my|the|this) (laptop|mac|computer)\b)"#, with: "guard ", options: .regularExpression)
        // "got" is a real word, so only as the whole request.
        text = text.replacingOccurrences(of: #"^(got|gaurd|gard|cod|guards) (?=(my|the|this) (laptop|mac|computer)[.!]?$)"#, with: "guard ", options: .regularExpression)
        func matches(_ pattern: String) -> Bool { text.range(of: "^(\(pattern))$", options: .regularExpression) != nil }
        let mode = "(silent |spy )?(guard(ing)?( mode)?|spy mode)"
        if matches("(stop|end|exit|turn off|switch off|disable) (the )?(\(mode)|watching( my (laptop|mac|computer))?)")
            || matches("unlock( (the |my )?(laptop|mac|computer|guard))?|(i'?m|i am) back( (now|again|thanks|thank you|clicky?))*")
            || matches("i have returned|stand down|(stop|end) ((the |your )?(watchman( (role|mode|duty))?|watch( duty)?))") { return .stop }
        let thing = "(my |the |this )?(laptop|mac ?book|mac|computer|desk)"
        let tail = "( (silently|quietly|secretly|please|for me|in silent mode|in spy mode|for (a )?(while|bit|moment|few minutes)|(while|until|till) i[' a-z]*))*"
        // However it is put, "watch my laptop" plus a word about leaving means guard, unless it is a question.
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        let leaving = has(#"\b(guard|protect|watch( over)?|keep (an |a )?eye on) \#(thing)\b(?! (usage|use|screen|video|time))"#)
            && has(#"\b(away|stepping|leaving|gone|lunch|break|out|back)\b"#)
            && !has(#"^(how|why|what|when|did|do|does|were|are|is|was|don'?t|stop)\b"#)
        guard leaving || matches("((silently|quietly|secretly) )?(guard|protect|watch( over)?|keep (an |a )?eye on) \(thing)\(tail)")
                || matches("((start|turn on|switch on|enable|activate) )?(the )?((silent |spy )guard( mode)?|guard mode|spy mode)\(tail)")
        else { return nil }
        return .start(silent: text.range(of: #"\b(silent|silently|quietly|secretly|spy)\b"#, options: .regularExpression) != nil)
    }
}

/// Runs beside Guard mode as its own small process. Force Quit has to stay possible, so if OpenClick
/// vanishes while guarding, this turns the display off (which asks for your password, if you have macOS
/// set that way) and sends the alert. Everything variable arrives as an argument, never as script.
/// Arguments: OpenClick's process number, the alert address or "", the photo folder, the AppleScript, the words.
enum GuardWatchdog {
    static let script = """
    while kill -0 "$1" 2>/dev/null; do sleep 1; done
    pmset displaysleepnow
    [ -n "$2" ] || exit 0
    photo=$(find "$3" -name 'guard-*.jpg' -mmin -2 2>/dev/null | sort | tail -n 1)
    exec osascript -e "$4" "$2" "$5" ${photo:+"$photo"}
    """
}

/// The face numbers as they sit on disk: AES-GCM, so a copied or altered file is useless.
enum FaceVault {
    static func seal(_ views: [[Float]], key: SymmetricKey) -> Data? {
        (try? JSONEncoder().encode(views)).flatMap { try? AES.GCM.seal($0, using: key).combined }
    }

    static func open(_ data: Data, key: SymmetricKey) -> [[Float]]? {
        (try? AES.GCM.SealedBox(combined: data))
            .flatMap { try? AES.GCM.open($0, using: key) }
            .flatMap { try? JSONDecoder().decode([[Float]].self, from: $0) }
    }
}

/// Is this the owner? The limit comes from how much your own learned views differ from each other.
enum FaceMatch {
    static func limit(_ nearest: [Float]) -> Float? {
        guard nearest.count >= 5 else { return nil }
        return nearest.sorted()[(nearest.count - 1) * 9 / 10] * 1.25
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        return zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
    }

    /// Views arrive a few per pose. Each is compared with the other poses only, so the limit
    /// covers real movement and not three near-identical frames.
    static func limit(views: [[Float]], perPose: Int) -> Float? {
        limit(views.indices.compactMap { i in
            views.indices.filter { $0 / perPose != i / perPose }.map { distance(views[i], views[$0]) }.min()
        })
    }

    /// Where the eyes, nose and mouth corners sit in the 112-pixel picture the face model expects,
    /// measured from the bottom left: left eye, right eye, nose, left and right mouth corner.
    static let template: [CGPoint] = [CGPoint(x: 38.2946, y: 60.3037), CGPoint(x: 73.5318, y: 60.4986), CGPoint(x: 56.0252, y: 40.2634),
                                      CGPoint(x: 41.5493, y: 19.6345), CGPoint(x: 70.7299, y: 19.7959)]

    /// The turn, scale and shift (no mirroring or stretching) that best lays `points` over `targets`.
    static func alignment(_ points: [CGPoint], onto targets: [CGPoint] = template) -> CGAffineTransform? {
        guard points.count == targets.count, points.count > 1 else { return nil }
        let n = CGFloat(points.count)
        let sm = CGPoint(x: points.reduce(0) { $0 + $1.x } / n, y: points.reduce(0) { $0 + $1.y } / n)
        let tm = CGPoint(x: targets.reduce(0) { $0 + $1.x } / n, y: targets.reduce(0) { $0 + $1.y } / n)
        var re: CGFloat = 0, im: CGFloat = 0, size: CGFloat = 0
        for (p, t) in zip(points, targets) {
            let (px, py, tx, ty) = (p.x - sm.x, p.y - sm.y, t.x - tm.x, t.y - tm.y)
            re += px * tx + py * ty
            im += px * ty - py * tx
            size += px * px + py * py
        }
        guard size > 0 else { return nil }
        re /= size; im /= size
        return CGAffineTransform(a: re, b: im, c: -im, d: re, tx: tm.x - (re * sm.x - im * sm.y), ty: tm.y - (im * sm.x + re * sm.y))
    }

    /// The face model's numbers are compared by angle; the older picture numbers lie much closer together.
    static func cap(for view: [Float]?) -> Float { view?.count == 512 ? 1.05 : 0.42 }

    static func isOwner(_ distances: [Float], limit: Float) -> Bool {
        let close = distances.sorted().prefix(2)
        return close.count == 2 && close.reduce(0, +) / 2 <= limit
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

/// When closing the unlock box counts as an intruder. A wrong password or finger always does, and so does a box
/// left open. Pressing Cancel yourself doesn't, but a stranger can't use it over and over to stay quiet.
enum UnlockFailure {
    static let grace: TimeInterval = 10   // to take your hand off the mouse after Cancel

    static func isAlarming(cancelled: Bool, ownerInView: Bool, sinceLastCancel: TimeInterval) -> Bool {
        !cancelled || (!ownerInView && sinceLastCancel < 300)
    }
}

/// Photos are kept three days, whether or not you guard again.
enum GuardPhotos {
    static func clearOld(in folder: URL, now: Date = Date()) {
        let files = FileManager.default
        for url in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where url.lastPathComponent.hasPrefix("guard-") {
            let made = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
            if now.timeIntervalSince(made) > 3 * 86_400 { try? files.removeItem(at: url) }
        }
    }
}

enum GuardText {
    /// "A Niraj Kumar" is Niraj, not A.
    static func firstName(_ full: String) -> String {
        full.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }.first { $0.count > 1 } ?? ""
    }

    static func greeting(owner: String) -> String {
        "Excuse me, what's up? I'm on watch for \(owner.isEmpty ? "the owner" : owner), so do you have a message?"
    }

    /// Only says the owner is being told when there is somewhere to send it.
    static func warning(alerting: Bool) -> String {
        "Whoa, hands off! Say cheese, \(alerting ? "your photo is going to the owner" : "I've taken your photo")."
    }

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
