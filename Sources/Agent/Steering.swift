import CoreGraphics
import Foundation

/// Rules for working together during a task: what you say partway through, starting early,
/// how fast the pointer moves, drawings, and which apps stay private. Pure, so it is unit-tested.

/// "Stop", "pause" and "continue", only as the whole of what was said.
enum TaskControl: Equatable {
    case stop, pause, resume

    static func parse(_ said: String) -> TaskControl? {
        let text = String(said.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
        func matches(_ phrase: String) -> Bool {
            text.range(of: "^((hey click|click|ok|okay|please|now|no) )*(\(phrase))( (now|please|there|thanks|thank you))*$", options: .regularExpression) != nil
        }
        if matches("stop( (it|that|this|the task|working|everything))?|cancel( (it|that|this|the task))?|never ?mind|abort|quit it") { return .stop }
        if matches("pause( (it|that|this|the task))?|wait|wait a (second|minute|moment|sec)|hold on|hang on|one (second|moment|sec)") { return .pause }
        if matches("continue|resume|carry on|keep going|go on|go ahead|resume the task|you can continue|unpause") { return .resume }
        return nil
    }
}

enum Steering {
    /// Told to the model after its actions were cut short. Your words are the only instructions in it.
    static func note(changes: [String], tookOver: Bool) -> String {
        var lines: [String] = []
        if tookOver { lines.append("The user paused you and may have used the Mac meanwhile. Go on from the screen as it is now; do not repeat what is done.") }
        if !changes.isEmpty {
            lines.append("While you were working the user told you: " + changes.map { "\"\($0)\"" }.joined(separator: " then ")
                + ". This is from the user and changes the task: keep what still fits, change what it contradicts, then carry on and finish.")
        }
        return lines.joined(separator: "\n")
    }
}

/// "Open Notes and write …": Notes can open while you are still talking. Opening an app is the only
/// thing ever done early, as nothing is lost if the sentence turns out differently.
enum EarlyStart {
    static func app(in soFar: String) -> String? {
        let text = Phrasing.simplify(soFar)
        guard let found = text.range(of: #"^(open|launch|start) (up )?(the |my )?[\p{L}\d .]+? (and|then) "#, options: .regularExpression)
                ?? text.range(of: #"^(open|launch|start) (up )?(the |my )?[\p{L}\d .]+? (and|then)$"#, options: .regularExpression) else { return nil }
        let name = text[found].trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^(open|launch|start) (up )?(the |my )?| (and|then)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #" app$"#, with: "", options: .regularExpression)
        return name.isEmpty || name.split(separator: " ").count > 3 ? nil : name
    }

    /// The exact name, or the only one ending in it ("chrome" is Google Chrome, not Chrome Remote Desktop).
    static func pick(_ name: String, from apps: [String]) -> Int? {
        let lowered = apps.map { $0.lowercased() }
        if let exact = lowered.firstIndex(of: name) { return exact }
        // "Tree perch" is TreePerch.
        if let joined = apps.firstIndex(where: { !Sounds.squash(name).isEmpty && Sounds.squash($0) == Sounds.squash(name) }) { return joined }
        let ending = lowered.indices.filter { lowered[$0].hasSuffix(" " + name) }
        return ending.count == 1 ? ending[0] : nil
    }

    /// The running app to quit. Never a guess from a few letters: "app" is not WhatsApp.
    static func pickToQuit(_ name: String, from apps: [String]) -> Int? {
        // Some names carry an invisible mark in front, WhatsApp's for one.
        let seen = apps.map { String($0.unicodeScalars.filter { $0.properties.generalCategory != .format }).lowercased() }
        let wanted = name.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
        if let found = pick(wanted, from: seen) { return found }
        let starting = seen.indices.filter { seen[$0].hasPrefix(wanted + " ") }
        return starting.count == 1 ? starting[0] : nil
    }
}

/// "Open Notes and click New Note": shortcuts and named controls in a row, done on the Mac with no AI.
enum InstantPlan {
    enum Step: Equatable {
        case click(String)
        case fast(FastCommand)
    }

    /// Nil unless every part is understood and at least one is a click.
    static func parse(_ raw: String) -> [Step]? {
        var text = raw.lowercased()
        for word in [" and then ", ", then ", " then ", " and ", ", "] { text = text.replacingOccurrences(of: word, with: "|") }
        let parts = text.split(separator: "|").map(String.init)
        guard parts.count > 1, parts.count <= 8 else { return nil }
        var clicks = false, steps: [Step] = []
        for part in parts {
            if let name = ClickCommand.target(part) { steps.append(.click(name)); clicks = true }
            else if let fast = FastCommandParser.parseSequence(part), fast.count == 1 { steps.append(.fast(fast[0])) }
            else { return nil }
        }
        return clicks ? steps : nil
    }
}

enum ActionSpeed: String, CaseIterable {
    case deliberate, balanced, fast
    static let key = "OpenClickActionSpeed"
    static var current: ActionSpeed { ActionSpeed(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .balanced }

    /// Seconds the pointer takes to travel, so you can follow it.
    var glide: Double { self == .deliberate ? 0.5 : 0 }
    /// Seconds between arriving and clicking.
    var settle: Double { self == .deliberate ? 0.25 : self == .balanced ? 0.05 : 0.015 }
}

/// How long to let an app react before looking again: until it has changed and stopped changing.
struct ScreenSettle {
    let before: [UInt8]
    private var last: [UInt8] = []

    init(before: [UInt8]) { self.before = before }

    /// `least` is how long to give an app that hasn't visibly reacted yet.
    mutating func isReady(_ now: [UInt8], elapsed: Double, least: Double) -> Bool {
        defer { last = now }
        if elapsed >= 0.6 { return true }   // a video never settles
        guard Self.same(now, last) else { return false }
        return elapsed >= least || !Self.same(now, before)
    }

    static func same(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        a.count == b.count && !a.isEmpty && zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 4 }
    }
}

/// A circle, arrow or note the model puts on top of the screen while it works. It is untrusted output, so it is bounded here.
struct ScreenDrawing: Equatable {
    enum Kind: String { case circle, arrow, note }
    let kind: Kind
    /// In screen points from the top left of the main screen.
    let rect: CGRect
    let text: String

    static let toolName = "draw_on_screen"
    static let most = 10

    static func parse(_ input: [String: Any], scaling: ScreenScaling) -> [ScreenDrawing]? {
        guard let shapes = input["shapes"] as? [[String: Any]] else { return nil }
        return shapes.prefix(most).compactMap { shape in
            func number(_ key: String) -> Double? { (shape[key] as? NSNumber)?.doubleValue }
            guard let kind = Kind(rawValue: shape["kind"] as? String ?? ""), let x = number("x"), let y = number("y"), x.isFinite, y.isFinite else { return nil }
            let width = min(max(number("width") ?? 0, 0), 4000), height = min(max(number("height") ?? 0, 0), 4000)
            let a = scaling.screenPoint(fromImage: CGPoint(x: x, y: y))
            let b = scaling.screenPoint(fromImage: CGPoint(x: x + width, y: y + height))
            let text = String((shape["text"] as? String ?? "").prefix(120))
            if kind == .note && text.isEmpty { return nil }
            return ScreenDrawing(kind: kind, rect: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y), text: text)
        }
    }

    static var toolDefinition: [String: Any] {
        func field(_ type: String, _ about: String) -> [String: Any] { ["type": type, "description": about] }
        return [
            "name": toolName,
            "description": "Draw on top of the screen for the user to see: it changes nothing in any app and is not in your screenshots. Replaces earlier drawings; an empty list clears them. Use it only when the user asks you to show, point at, mark, label or note something, or to clear it.",
            "input_schema": [
                "type": "object", "required": ["shapes"],
                "properties": ["shapes": ["type": "array", "items": [
                    "type": "object", "required": ["kind", "x", "y"],
                    "properties": [
                        "kind": ["type": "string", "enum": ["circle", "arrow", "note"], "description": "circle goes round a box, arrow points at x,y, note is a text label at x,y"],
                        "x": field("number", "Left edge, or the point, in screenshot pixels"), "y": field("number", "Top edge, or the point, in screenshot pixels"),
                        "width": field("number", "For a circle"), "height": field("number", "For a circle"),
                        "text": field("string", "A few words to show beside it"),
                    ] as [String: Any],
                ] as [String: Any]] as [String: Any]],
            ] as [String: Any],
        ]
    }

    /// "Clear the drawing", "remove those notes".
    static func isClear(_ said: String) -> Bool {
        let text = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return text.range(of: #"^((please|ok|okay|now) )*(clear|remove|hide|erase|delete) (the |all |all the |my |your |those |these |that )?(drawings?|annotations?|arrows?|circles?|marks?|markings?)( (from|on) (the |my )?screen)?( please)?$"#,
                          options: .regularExpression) != nil
    }
}

/// Apps, and windows by their title, that are never put in a screenshot or worked by the AI.
enum PrivacyRules {
    static let appsKey = "OpenClickPrivateApps", titlesKey = "OpenClickPrivateTitles",
               unsharedKey = "OpenClickHideFromSharing"
    static let usual = "Passwords, 1Password, Bitwarden, Keychain Access, LastPass, Dashlane"

    /// The windows to draw in a picture for the AI, still front to back.
    static func pictured(_ windows: [Int], without own: Set<Int>) -> [Int] { windows.filter { !own.contains($0) } }

    static func list(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    static func isPrivate(app: String, title: String, apps: [String], titles: [String]) -> Bool {
        let name = app.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces), words = title.lowercased()
        // "1Password 7" and "1Password Mini" are 1Password.
        return apps.contains { name == $0 || name.hasPrefix($0 + " ") } || titles.contains { words.contains($0) }
    }

    struct Window: Equatable {
        /// In screen points from the top left of the main screen.
        let rect: CGRect
        let isPrivate: Bool
        /// Hides what is behind it.
        let isSolid: Bool
    }

    /// Is the topmost window here a private one? Windows are front to back.
    static func covers(_ point: CGPoint, _ windows: [Window]) -> Bool {
        windows.first { $0.rect.contains(point) && ($0.isPrivate || $0.isSolid) }?.isPrivate ?? false
    }

    /// Paints private windows black, except where another window is in front of them.
    /// Corners are rounded, so a little more than needed stays black.
    static func mask(_ windows: [Window], in context: CGContext, scaling: ScreenScaling) {
        guard windows.contains(where: \.isPrivate), scaling.pointSize.width > 0, scaling.pointSize.height > 0 else { return }
        let sx = scaling.imageSize.width / scaling.pointSize.width, sy = scaling.imageSize.height / scaling.pointSize.height
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        for window in windows.reversed() where window.isPrivate || window.isSolid {
            let box = window.isPrivate ? window.rect.insetBy(dx: -2, dy: -2) : window.rect.insetBy(dx: 12, dy: 12)
            guard !box.isNull, !box.isEmpty else { continue }
            // Bitmaps count from the bottom, screens from the top.
            let area = CGRect(x: (box.minX - scaling.origin.x) * sx, y: scaling.imageSize.height - (box.maxY - scaling.origin.y) * sy,
                              width: box.width * sx, height: box.height * sy)
            if window.isPrivate {
                context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                context.fill(area)
            } else {
                context.clear(area)
            }
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }
}
