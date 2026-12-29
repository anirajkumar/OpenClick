import AppKit
import CoreGraphics
import Foundation

/// Mouse and keyboard control is switched off in Settings.
struct ControlOff: LocalizedError {
    var errorDescription: String? { "Mouse and keyboard control is off. Turn it on in Settings, under Safety." }
}

/// Performs computer-use actions on the real desktop using CoreGraphics events.
/// Needs Accessibility (to post events) and Screen Recording (to capture).
final class ComputerActionExecutor {
    struct Capture {
        let base64JPEG: String
        let scaling: ScreenScaling
        /// Which screen this is, for the model; empty when there is only one.
        let note: String
        /// A tiny grey copy, to tell whether the screen has changed.
        let signature: [UInt8]
    }

    enum ExecutorError: Error, LocalizedError {
        case captureFailed
        case eventFailed
        case unknownKey(String)

        var errorDescription: String? {
            switch self {
            case .captureFailed:
                return "Could not capture the screen. Check Screen Recording permission."
            case .eventFailed:
                return "Could not post input event. Check Accessibility permission."
            case .unknownKey(let key):
                return "Unknown key: \(key)"
            }
        }
    }

    private let source = CGEventSource(stateID: .hidSystemState)

    /// Where the agent last put the cursor. Used to detect the user taking over.
    private(set) var lastAgentCursor: CGPoint?

    /// Forget where the previous run left the cursor, so moving the mouse between runs isn't a takeover.
    func resetCursorTracking() { lastAgentCursor = nil }

    /// From here on, moving the mouse counts as taking over, even if the agent only uses the keyboard.
    func holdCursor() { if lastAgentCursor == nil { lastAgentCursor = Self.currentCursorLocation() } }

    /// Keys held for the action under way.
    private var holding: CGEventFlags = []
    private func post(_ event: CGEvent) {
        if !holding.isEmpty { event.flags = holding }
        event.post(tap: .cghidEventTap)
    }

    // MARK: - Screen

    static func mainDisplayPointSize() -> CGSize {
        CGDisplayBounds(CGMainDisplayID()).size
    }

    /// The screen the model asked to see; nil follows the app in use.
    private var chosen: CGDirectDisplayID?

    func followFront() { chosen = nil }

    /// False when there is no such screen.
    func look(at number: Int) -> Bool {
        let all = Displays.all()
        guard all.indices.contains(number - 1) else { return false }
        chosen = all[number - 1]
        return true
    }

    private func display() -> CGDirectDisplayID {
        if let chosen, Displays.all().contains(chosen) { return chosen }
        return Displays.inUse()
    }

    private static func signature(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 64 * 40)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 64,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .low
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 40))
        }
        return pixels
    }

    func signatureNow() -> [UInt8] { OwnWindows.picture(of: display()).map(Self.signature) ?? [] }

    /// What the next screenshot will measure, so the controls can be read while it is taken.
    func scalingNow() -> ScreenScaling {
        let bounds = CGDisplayBounds(display())
        return ScreenScaling(pointSize: bounds.size, imageSize: ScreenScaling.imageSize(for: bounds.size), origin: bounds.origin)
    }

    /// One screen, with private apps blacked out. Nothing is returned if it can't tell what is private.
    func captureScreen() throws -> Capture {
        let id = display(), bounds = CGDisplayBounds(id)
        // Before and after, in case a window moves in between.
        guard let windows = PrivateApps.windows(), let image = OwnWindows.picture(of: id), let after = PrivateApps.windows() else {
            throw ExecutorError.captureFailed
        }
        let pointSize = bounds.size
        let targetSize = ScreenScaling.imageSize(for: pointSize)
        guard targetSize.width > 0,
              let context = CGContext(
                data: nil,
                width: Int(targetSize.width),
                height: Int(targetSize.height),
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            throw ExecutorError.captureFailed
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: targetSize))
        let scaling = ScreenScaling(pointSize: pointSize, imageSize: targetSize, origin: bounds.origin)
        PrivacyRules.mask(windows, in: context, scaling: scaling)
        if after != windows { PrivacyRules.mask(after, in: context, scaling: scaling) }
        guard let scaled = context.makeImage() else { throw ExecutorError.captureFailed }

        let rep = NSBitmapImageRep(cgImage: scaled)
        guard let jpeg = rep.representation(
            using: .jpeg,
            properties: [.compressionFactor: 0.6]
        ) else {
            throw ExecutorError.captureFailed
        }
        let all = Displays.all()
        var note = ""
        if all.count > 1, let number = all.firstIndex(of: id) {
            note = "This is screen \(number + 1) of \(all.count); coordinates are for this picture only."
            if let front = all.firstIndex(of: Displays.inUse()), front != number { note += " The app in use is on screen \(front + 1)." }
        }
        return Capture(base64JPEG: jpeg.base64EncodedString(), scaling: scaling, note: note, signature: Self.signature(image))
    }

    static func currentCursorLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    // MARK: - Actions

    /// Runs one action. Returns a short text result for the model, if any.
    /// `held`: keys such as "shift" to hold during a click, drag or scroll.
    func perform(_ action: ComputerAction, scaling: ScreenScaling, held: [String] = []) throws -> String? {
        holding = held.compactMap(KeyMap.modifier).reduce(into: []) { $0.insert($1) }
        defer { holding = [] }
        switch action {
        case .screenshot, .cursorPosition, .wait: break
        default:
            if !(UserDefaults.standard.object(forKey: SafetyRules.driveKey) as? Bool ?? true) {
                throw ControlOff()
            }
        }
        var aside = false
        switch action {
        case .screenshot, .cursorPosition, .wait, .key, .type: break
        default: aside = Self.onMain { Self.stepAside() }
        }
        defer {
            // The click is delivered a moment after it is posted.
            if aside { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Self.comeBack() } }
        }
        switch action {
        case .screenshot:
            return nil
        case .cursorPosition:
            let location = Self.currentCursorLocation()
            let at = scaling.imagePoint(fromScreen: location)
            return "Cursor at (\(Int(at.x)), \(Int(at.y)))"
        case .mouseMove(let point):
            try move(to: scaling.screenPoint(fromImage: point))
        case .leftClick(let point):
            try click(button: .left, at: point, scaling: scaling, count: 1)
        case .rightClick(let point):
            try click(button: .right, at: point, scaling: scaling, count: 1)
        case .middleClick(let point):
            try click(button: .center, at: point, scaling: scaling, count: 1)
        case .doubleClick(let point):
            try click(button: .left, at: point, scaling: scaling, count: 2)
        case .tripleClick(let point):
            try click(button: .left, at: point, scaling: scaling, count: 3)
        case .drag(let from, let to):
            try drag(
                from: scaling.screenPoint(fromImage: from),
                to: scaling.screenPoint(fromImage: to)
            )
        case .key(let combo):
            ClipboardPaste.restore()   // Cmd+V pastes the user's own clipboard, not what was just typed for them
            try pressKeyCombo(combo)
        case .type(let text):
            try typeText(text)
        case .scroll(let point, let direction, let amount):
            if let point = point { try move(to: scaling.screenPoint(fromImage: point)) }
            try scroll(direction: direction, amount: amount)
        case .wait:
            break   // the agent waits itself, so that Stop and Esc keep working meanwhile
        }
        return nil
    }

    // MARK: - OpenClick's own windows

    /// The AI can't see OpenClick's bar and window, so its clicks go through them to what it does see.
    /// Only for the moment of the click: Stop has to keep working the rest of the time.
    @MainActor private static var asideCount = 0
    @MainActor static var isAside: Bool { asideCount > 0 }
    @MainActor private static func stepAside() -> Bool {
        let windows = NSApp.windows.filter { $0.isVisible && OwnWindows.hidden.contains($0) && (!$0.ignoresMouseEvents || steppedAside.contains($0)) }
        asideCount += 1
        steppedAside.formUnion(windows)
        for window in windows { window.ignoresMouseEvents = true }
        return true
    }

    @MainActor private static var steppedAside: Set<NSWindow> = []
    @MainActor private static func comeBack() {
        asideCount -= 1
        guard asideCount == 0 else { return }   // another click is under way
        for window in steppedAside { window.ignoresMouseEvents = false }
        steppedAside = []
    }

    static func onMain<T>(_ work: @MainActor () -> T) -> T {
        Thread.isMainThread ? MainActor.assumeIsolated(work) : DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }

    // MARK: - Mouse

    private func move(to point: CGPoint) throws {
        guard let event = CGEvent(
            mouseEventSource: source, mouseType: .mouseMoved,
            mouseCursorPosition: point, mouseButton: .left
        ) else { throw ExecutorError.eventFailed }
        event.post(tap: .cghidEventTap)
        lastAgentCursor = point
        Task { @MainActor in MascotFollower.shared.ride() }
        Thread.sleep(forTimeInterval: ActionSpeed.current.settle)
    }

    /// Where the pointer has to go first, if anywhere.
    static func start(of action: ComputerAction) -> CGPoint? {
        switch action {
        case .mouseMove(let point), .drag(let point, _): return point
        case .leftClick(let point), .rightClick(let point), .middleClick(let point), .doubleClick(let point),
             .tripleClick(let point), .scroll(let point, _, _): return point
        default: return nil
        }
    }

    /// Moves the pointer there slowly enough to follow, when Deliberate is chosen. False if you took the mouse.
    func glide(to target: CGPoint, tolerance: CGFloat) async throws -> Bool {
        let seconds = ActionSpeed.current.glide, start = Self.currentCursorLocation(), steps = Int(seconds * 60)
        guard steps > 1, Displays.holding(start) == Displays.holding(target) else { return true }
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps), eased = t * t * (3 - 2 * t)
            let point = CGPoint(x: start.x + (target.x - start.x) * eased, y: start.y + (target.y - start.y) * eased)
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
            lastAgentCursor = point
            if step % 6 == 1 { Task { @MainActor in MascotFollower.shared.ride() } }
            try await Task.sleep(nanoseconds: 16_000_000)
            let now = Self.currentCursorLocation()
            if hypot(now.x - point.x, now.y - point.y) > tolerance { return false }
        }
        return true
    }

    private func click(
        button: CGMouseButton,
        at imagePoint: CGPoint?,
        scaling: ScreenScaling,
        count: Int
    ) throws {
        if let imagePoint = imagePoint {
            try move(to: scaling.screenPoint(fromImage: imagePoint))
        }
        let location = lastAgentCursor ?? Self.currentCursorLocation()
        let downType: CGEventType
        let upType: CGEventType
        switch button {
        case .left: downType = .leftMouseDown; upType = .leftMouseUp
        case .right: downType = .rightMouseDown; upType = .rightMouseUp
        default: downType = .otherMouseDown; upType = .otherMouseUp
        }
        Task { @MainActor in MascotFollower.shared.ride(clicked: true) }
        for index in 1...max(1, count) {
            guard let down = CGEvent(
                mouseEventSource: source, mouseType: downType,
                mouseCursorPosition: location, mouseButton: button
            ), let up = CGEvent(
                mouseEventSource: source, mouseType: upType,
                mouseCursorPosition: location, mouseButton: button
            ) else { throw ExecutorError.eventFailed }
            down.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(index))
            post(down)
            post(up)
            Thread.sleep(forTimeInterval: 0.03)
        }
    }

    private func drag(from start: CGPoint, to end: CGPoint) throws {
        try move(to: start)
        guard let down = CGEvent(
            mouseEventSource: source, mouseType: .leftMouseDown,
            mouseCursorPosition: start, mouseButton: .left
        ) else { throw ExecutorError.eventFailed }
        post(down)
        Task { @MainActor in MascotFollower.shared.ride(clicked: true) }

        let steps = 12
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            guard let dragged = CGEvent(
                mouseEventSource: source, mouseType: .leftMouseDragged,
                mouseCursorPosition: point, mouseButton: .left
            ) else { throw ExecutorError.eventFailed }
            post(dragged)
            lastAgentCursor = point
            Thread.sleep(forTimeInterval: 0.01)
        }

        guard let up = CGEvent(
            mouseEventSource: source, mouseType: .leftMouseUp,
            mouseCursorPosition: end, mouseButton: .left
        ) else { throw ExecutorError.eventFailed }
        post(up)
    }

    private func scroll(direction: ScrollDirection, amount: Int) throws {
        var vertical: Int32 = 0
        var horizontal: Int32 = 0
        switch direction {
        case .up: vertical = Int32(amount)
        case .down: vertical = -Int32(amount)
        case .left: horizontal = Int32(amount)
        case .right: horizontal = -Int32(amount)
        }
        guard let event = CGEvent(
            scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
            wheel1: vertical, wheel2: horizontal, wheel3: 0
        ) else { throw ExecutorError.eventFailed }
        post(event)
    }

    // MARK: - Keyboard

    private func typeText(_ text: String) throws {
        if ClipboardPaste.shouldPaste(text) {
            try ClipboardPaste.with(text: text) { try pressKeyCombo("cmd+v") }
            return
        }
        // Unicode injection avoids depending on the active keyboard layout.
        let units = Array(text.utf16)
        let chunkSize = 16
        var index = 0
        while index < units.count {
            let end = min(index + chunkSize, units.count)
            var chunk = Array(units[index..<end])
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                throw ExecutorError.eventFailed
            }
            down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
            up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.012)
            index = end
        }
    }

    private func pressKeyCombo(_ combo: String) throws {
        // xdotool-style: "cmd+c", "ctrl+shift+t", "Return", "Escape".
        let parts = combo.split(separator: "+").map { String($0) }
        guard let keyName = parts.last else { throw ExecutorError.unknownKey(combo) }
        var flags: CGEventFlags = []
        for modifier in parts.dropLast() {
            guard let flag = KeyMap.modifier(modifier) else {
                throw ExecutorError.unknownKey(modifier)
            }
            flags.insert(flag)
        }
        guard let code = KeyMap.keyCode(keyName) else { throw ExecutorError.unknownKey(keyName) }
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else {
            throw ExecutorError.eventFailed
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.03)
    }
}

enum KeyMap {
    static func modifier(_ name: String) -> CGEventFlags? {
        switch name.lowercased() {
        case "cmd", "command", "super", "meta": return .maskCommand
        case "ctrl", "control": return .maskControl
        case "alt", "option", "opt": return .maskAlternate
        case "shift": return .maskShift
        default: return nil
        }
    }

    // ANSI virtual key codes.
    private static let table: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "backspace": 51, "delete": 51,
        "escape": 53, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "home": 115, "end": 119, "page_up": 116, "pageup": 116, "page_down": 121, "pagedown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    static func keyCode(_ name: String) -> CGKeyCode? {
        table[name.lowercased()]
    }
}
