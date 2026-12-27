import Foundation

/// The four looks of the floating HUD.
enum HUDStyle: String, CaseIterable {
    case island, orbit, aura, buddy
    static let key = "OpenClickHUDStyle"

    static func from(_ stored: String?) -> HUDStyle { stored.flatMap(HUDStyle.init) ?? .aura }

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var about: String {
        switch self {
        case .island: return "A pill under the menu bar"
        case .orbit: return "A ring round the mascot"
        case .aura: return "A glow along the top edge"
        case .buddy: return "The mascot with cards"
        }
    }
    var symbol: String {
        switch self {
        case .island: return "capsule.fill"
        case .orbit: return "circle.dashed"
        case .aura: return "sun.horizon.fill"
        case .buddy: return "bubble.left.fill"
        }
    }
    /// Hanging from `top`, inside the screen, and never over the menu bar: its icons slide about when an app leaves full screen.
    static func frame(_ size: CGSize, under top: CGPoint, in screen: CGRect) -> CGRect {
        CGRect(x: min(max(top.x - size.width / 2, screen.minX), max(screen.minX, screen.maxX - size.width)),
               y: max(min(top.y, screen.maxY) - size.height, screen.minY), width: size.width, height: size.height)
    }
    /// These two float freely, so you can put them where you like.
    var movable: Bool { self == .orbit || self == .buddy }
    var folds: Bool { !movable }
}

/// Aura and Island fold up to a thin line while they only wait, so what is under them can be used. Pure.
enum HUDFold {
    /// `on` and `off`: how long the pointer has been on it, or away from it. `shown`: since the HUD came up.
    static func next(folded: Bool, waiting: Bool, on: Double?, off: Double?, shown: Double) -> Bool {
        guard waiting else { return false }
        if folded { return (on ?? 0) < 0.25 }                 // passing over it on the way to the menu bar doesn't open it
        return (off ?? 0) > 0.8 && shown > 4                  // long enough to read "Say Hey Click"
    }
}

/// What you can hide from the big HUD, by right-clicking it.
enum HUDPart: String, CaseIterable {
    case said, progress, next, care, suggestions, hint
    static let key = "OpenClickHUDHidden", bigKey = "OpenClickHUDBig"

    var title: String {
        switch self {
        case .said: return "What you said"
        case .progress: return "Progress"
        case .next: return "Next event"
        case .care: return "Timer and nudges"
        case .suggestions: return "Suggestions"
        case .hint: return "Esc key notice"
        }
    }

    /// Kept in preferences as "hint,next".
    static func hidden(_ stored: String) -> Set<HUDPart> { Set(stored.split(separator: ",").compactMap { HUDPart(rawValue: String($0)) }) }
    static func toggled(_ part: HUDPart, in stored: String) -> String {
        hidden(stored).symmetricDifference([part]).map(\.rawValue).sorted().joined(separator: ",")
    }
}

/// What the HUD says and offers right now. Pure.
struct HUDContent: Equatable {
    enum State { case idle, off, listening, working, paused, speaking, done, stopped, failed }
    enum Action { case talk, myDay, cancel, type, pause, carryOn, stop, hush, again, window, start, dismiss }

    struct Button: Equatable {
        var title: String, symbol: String, action: Action
    }

    /// What is known about the assistant at this moment.
    struct Input {
        enum Result { case done, stopped(String), failed(String) }
        var running = false, paused = false, canPause = false, step = 0
        /// Told to stop listening: the HUD is on its way out.
        var quiet = false
        var micOpen = false, handsFree = false, awake = false, speaking = false
        var heard = "", notice = "", activity = "", ask = "", reply = "", spoken = ""
        var result: Result?
    }

    var state: State
    var title: String
    var detail = ""
    /// Your words: live while listening, then what it is working on.
    var said = ""
    /// 0 heard, 1 thinking, 2 doing, 3 done; nil when there is nothing under way.
    var stage: Int?
    var buttons: [Button] = []

    /// Said and shown when you tell it to stop listening.
    static let goodbye = "Okay, going quiet."
    static let stages = ["Heard", "Thinking", "Doing", "Done"]

    init(_ now: Input) {
        let window = Button(title: "Open window", symbol: "macwindow", action: .window)
        if now.running {
            state = now.paused ? .paused : .working
            title = now.activity
            detail = now.step > 0 ? "Step \(now.step)" : ""
            said = now.ask
            stage = now.step > 0 ? 2 : 1
            let stop = Button(title: "Stop", symbol: "stop.fill", action: .stop)
            let other = now.paused ? Button(title: "Continue", symbol: "play.fill", action: .carryOn) : Button(title: "Pause", symbol: "pause.fill", action: .pause)
            buttons = now.canPause ? [stop, other] : [stop, window]
        } else if now.speaking {
            state = .speaking
            title = "Speaking"
            detail = now.spoken.isEmpty ? now.reply : now.spoken
            said = now.ask
            buttons = [Button(title: "Stop talking", symbol: "speaker.slash.fill", action: .hush), window]
        } else if now.awake {
            state = .listening
            title = now.heard.isEmpty && !now.notice.isEmpty ? now.notice : "Listening…"
            said = now.heard
            stage = 0
            buttons = [Button(title: "Cancel", symbol: "xmark", action: .cancel), Button(title: "Type instead", symbol: "keyboard", action: .type)]
        } else if let result = now.result {
            switch result {
            case .done:
                (state, title, detail, stage) = (.done, "Done", now.reply, 3)
                buttons = [Button(title: "Say it again", symbol: "speaker.wave.2.fill", action: .again), window]
            case .stopped(let why): (state, title, detail) = (.stopped, "Stopped", why)
            case .failed(let why): (state, title, detail) = (.failed, "That didn't work", why)
            }
            said = now.ask
            if buttons.isEmpty { buttons = [window, Button(title: "Close", symbol: "xmark", action: .dismiss)] }
        } else if now.quiet {
            state = .idle
            title = Self.goodbye
        } else if !now.micOpen {
            state = .off
            title = now.handsFree ? "Paused" : "Microphone off"
            detail = "I'm not listening."
            buttons = [Button(title: "Start listening", symbol: "mic.fill", action: .start), window]
        } else {
            state = .idle
            title = "Say “Hey Click”"
            buttons = [Button(title: "Talk", symbol: "mic.fill", action: .talk), Button(title: "My day", symbol: "sun.max.fill", action: .myDay)]
        }
    }

    /// The one line of the small HUD: your own words as they are heard, or what is going on.
    var line: String {
        switch state {
        case .listening: return said.isEmpty ? title : "“\(said)”"
        case .speaking, .done, .stopped, .failed: return detail.isEmpty ? title : detail
        default: return title
        }
    }

    /// Its newest words matter most, so the start gives way.
    var showsEnd: Bool { state == .listening || state == .speaking }
}

/// Which way a click on the menu-bar mascot goes.
enum IconClick {
    enum Move { case show, tuck }
    /// On another desktop counts as not showing: you clicked to see it.
    static func move(visible: Bool, here: Bool, shrinking: Bool) -> Move { visible && here && !shrinking ? .tuck : .show }
}

/// Is a film, a presentation or any other app filling the whole screen? Pure.
enum FullScreen {
    struct Window { var rect: CGRect, layer: Int }

    /// `windows`: what is showing now, without our own. Layer 0 is an app's window, 24 the menu bar.
    static func fills(_ screen: CGRect, _ windows: [Window]) -> Bool {
        let menuBar = windows.contains { $0.layer == 24 && $0.rect.intersects(screen) }
        // Beside a camera notch, a full-screen window starts just below it. With the menu bar showing it is only a large window.
        let top = screen.minY + (menuBar ? 0 : 45)
        return windows.contains { $0.layer == 0 && $0.rect.minX <= screen.minX && $0.rect.maxX >= screen.maxX && $0.rect.minY <= top && $0.rect.maxY >= screen.maxY }
    }
}
