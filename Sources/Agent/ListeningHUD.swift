import AppKit
import Combine
import SwiftUI

/// The floating HUD: when it shows, how big it is and where it sits. What it looks like is in HUDViews.
@MainActor
final class ListeningHUD: ObservableObject {
    static let shared = ListeningHUD()
    private var panel: NSPanel?
    private var cancellable: AnyCancellable?
    private var hideTimer: Timer?
    private var shown = false
    private var shownAt = Date.distantPast

    @Published private(set) var facts = HUDFacts()
    /// A reply is being read out, and how much of it so far.
    @Published private(set) var talking = false
    @Published private(set) var spoken = ""
    /// Only a thin line: nothing to say, and something under it may be wanted.
    @Published private(set) var folded = false
    /// The parts you can press, from the top left of the panel. Everywhere else clicks go to what is underneath.
    var solid: [CGRect] = [] { didSet { followPointer() } }
    private var onSince: Date?, offSince: Date?
    private var pointerMonitors: [Any] = []

    private func followPointer() {
        guard shown, let panel else { return }
        // The AI's own click must never land here.
        if ComputerActionExecutor.isAside { panel.ignoresMouseEvents = true; return }
        let mouse = NSEvent.mouseLocation, spot = CGPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
        let on = grab != nil || solid.contains { $0.contains(spot) }
        if panel.ignoresMouseEvents == on { panel.ignoresMouseEvents = !on }
        if on { offSince = nil; onSince = onSince ?? Date() } else { onSince = nil; offSince = offSince ?? Date() }
    }

    private func watchPointer(_ on: Bool) {
        if !on { pointerMonitors.forEach(NSEvent.removeMonitor); pointerMonitors = []; onSince = nil; offSince = nil; return }
        guard pointerMonitors.isEmpty else { return }
        pointerMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in MainActor.assumeIsolated { self?.followPointer() } },
            NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in MainActor.assumeIsolated { self?.followPointer() }; return event },
        ].compactMap { $0 }
    }

    /// The pointer is on it: a result doesn't vanish under your hand.
    var hovering = false
    private var size = CGSize(width: 430, height: 70)
    private var factsAt = Date.distantPast
    private var grab: (mouse: NSPoint, origin: NSPoint)?

    private var style: HUDStyle { HUDStyle.from(UserDefaults.standard.string(forKey: HUDStyle.key)) }
    private var spotKey: String { "OpenClickHUDSpot-" + style.rawValue }
    /// Where you dropped it: the middle of its top edge.
    private var spot: NSPoint? {
        guard style.movable, let saved = UserDefaults.standard.string(forKey: spotKey).map(NSPointFromString),
              NSScreen.screens.contains(where: { $0.frame.contains(saved) }) else { return nil }
        return saved
    }

    /// Its frame at its present size: where you put it, or centred under the menu-bar mascot.
    private func place() -> NSRect {
        let icon = StatusItemController.shared.iconFrame
        let top = spot ?? icon.map { NSPoint(x: $0.midX, y: $0.minY) }
        let screen = (NSScreen.screens.first { top != nil && $0.frame.contains(top!) } ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        return HUDStyle.frame(size, under: top ?? NSPoint(x: screen.midX, y: screen.maxY), in: screen)
    }

    /// The card's own size changed: the panel follows, its top edge staying put.
    func fit(_ new: CGSize) {
        guard new.width > 1, new.height > 1, new != size else { return }
        size = new
        if shown, grab == nil { panel?.setFrame(place(), display: true) }
    }

    func drag() {
        guard let panel, style.movable else { return }
        let mouse = NSEvent.mouseLocation
        if grab == nil { grab = (mouse, panel.frame.origin) }
        guard let grab else { return }
        panel.setFrameOrigin(NSPoint(x: grab.origin.x + mouse.x - grab.mouse.x, y: grab.origin.y + mouse.y - grab.mouse.y))
    }

    func drop() {
        guard grab != nil, let panel else { return }
        grab = nil
        let top = panel.screen?.visibleFrame.maxY ?? panel.frame.maxY
        UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: panel.frame.midX, y: min(panel.frame.maxY, top - 1))), forKey: spotKey)
        panel.setFrame(place(), display: true)   // never lost off the edge
    }

    func moveBack() {
        UserDefaults.standard.removeObject(forKey: spotKey)
        panel?.setFrame(place(), display: true)
    }

    /// A suggestion, as if you had said it.
    func ask(_ text: String) { VoiceCommandController.shared.onCommand?(text) }

    func perform(_ action: HUDContent.Action) {
        let window = AgentWindowController.shared, agent = window.agent, voice = VoiceCommandController.shared
        switch action {
        case .talk: Speaker.shared.stop(); voice.tapToTalk()
        case .myDay: DayAheadControl.shared.show()
        case .cancel: if voice.listening { voice.dropTalk() } else { voice.endConversation() }
        case .type, .window: if voice.listening { voice.dropTalk() } else { voice.endConversation() }; window.show()
        case .pause: _ = agent.pause()
        case .carryOn: agent.carryOn()
        case .hush: Speaker.shared.stop()
        case .again: Speaker.shared.say(Speaker.shared.lastSpoken.isEmpty ? agent.finalReply : Speaker.shared.lastSpoken, force: true)
        case .dismiss: agent.dismissResult()
        case .start, .stop: window.barTapped()
        }
        refresh()
    }

    /// The day's facts change slowly: a few times a minute, and only while it shows.
    private func updateFacts() {
        guard Date().timeIntervalSince(factsAt) > 30 else { return }
        factsAt = Date()
        Task {
            var new = HUDFacts()
            if let item = await AgendaControl.shared.dayAhead().items.first(where: { $0.kind != .overdue && ($0.time ?? .distantPast) > Date() }) {
                new.next = item.title
                new.nextTime = item.time?.formatted(date: .omitted, time: .shortened)
            }
            if let nudge = WellbeingControl.shared.nextNudge {
                new.nudge = nudge.title
                new.nudgeIn = "in \(nudge.minutes) min"
            }
            let used = WellbeingControl.shared.today.seconds.values.reduce(0, +)
            if UserDefaults.standard.bool(forKey: WellbeingControl.trackKey), used >= 60, WellbeingControl.shared.today.day == UsageLog.day(Date()) {
                new.screen = Wellbeing.Day.span(used)
            }
            if new != facts { facts = new }
        }
    }

    func start() {
        let voice = VoiceCommandController.shared
        let agent = AgentWindowController.shared.agent
        cancellable = Publishers.Merge(voice.objectWillChange, agent.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
        // The window can be hidden without any event we observe, so check it a few times a second.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    private var pollTimer: Timer?
    /// Set when the window is shrinking into the bar: the bar then fades in where the window lands.
    var fadeInPlace = false
    /// True while the window is tucked away: the bar then stays up showing listening / not listening.
    var docked = false
    /// Set by closing the window: no bar at all until something is listening or running again.
    var dismissed = false

    /// Where the window shrinks to and grows from: the HUD, or the icon when the HUD is hidden.
    func barRect() -> NSRect {
        if BarMode.current == .hidden, let icon = StatusItemController.shared.iconFrame { return icon }
        return place()
    }

    /// An app fills the screen the HUD is on.
    private var filled = false
    private var filledAt = Date.distantPast

    private func checkFullScreen() {
        guard Date().timeIntervalSince(filledAt) > 1 else { return }
        filledAt = Date()
        let spot = place()
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: spot.midX, y: spot.midY)) }
        guard let id = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return }
        Task {
            let now = await Task.detached {   // reading the list can take 30 ms
                FullScreen.fills(CGDisplayBounds(id), Displays.windows().filter { $0.pid != getpid() && $0.alpha > 0 }.map { .init(rect: $0.rect, layer: $0.layer) })
            }.value
            if now != filled { filled = now; refresh() }
        }
    }

    func refresh() {
        checkFullScreen()
        let voice = VoiceCommandController.shared
        let agent = AgentWindowController.shared.agent
        let reads = !agent.isRunning && Speaker.shared.isSpeaking
        if talking != reads { talking = reads }
        let words = reads ? SpokenText.soFar(Speaker.shared.lastSpoken, progress: Speaker.shared.progress) : ""
        if spoken != words { spoken = words }
        // Auto-hide: nothing to show while it only waits for "Hey Click".
        let idle = !agent.isRunning && !voice.awake && !voice.listening && !voice.muted && !Speaker.shared.isSpeaking
        // Never over a film or a presentation, unless you are talking to it or it has something to show.
        let aside = filled && idle && agent.phase == .idle
        FloatingMascot.shared.stepAside(aside)
        // Only one of window / bar at a time: the bar appears when the window is tucked away.
        if AgentWindowController.shared.windowVisible {
            hideTimer?.invalidate(); hideTimer = nil
            hide()
            return
        }
        if voice.micOpen || agent.isRunning { dismissed = false }
        // "Okay, going quiet." stays long enough to read, and until it has been said.
        let leaving = voice.hushed && shown && (Speaker.shared.isSpeaking || Date().timeIntervalSince(voice.hushedAt) < 1.5)
        if aside || dismissed || BarMode.current == .hidden || (voice.hushed && !leaving && !voice.awake && !voice.listening && !agent.isRunning) || (BarMode.current == .auto && idle && agent.phase == .idle) {
            hideTimer?.invalidate(); hideTimer = nil
            hide()
            return
        }
        let hasResult: Bool
        switch agent.phase { case .idle, .running: hasResult = false; default: hasResult = true }
        let justSlept = voice.sleeping && Date().timeIntervalSince(voice.sleptAt) < 8
        if voice.micOpen || agent.isRunning || justSlept || docked {
            show()
        } else if hasResult {
            show()
        } else {
            hide()
            return
        }
        followPointer()
        let fold = HUDFold.next(folded: folded, waiting: style.folds && idle && !voice.hushed && agent.phase == .idle && !UserDefaults.standard.bool(forKey: HUDPart.bigKey),
                                on: onSince.map { Date().timeIntervalSince($0) }, off: offSince.map { Date().timeIntervalSince($0) }, shown: Date().timeIntervalSince(shownAt))
        if fold != folded { folded = fold }
        // The icon it hangs from may have moved.
        if shown, grab == nil, Date().timeIntervalSince(shownAt) > 0.6, let panel, panel.frame != place() { panel.setFrame(place(), display: true) }
        // A finished/stopped result stays up for a few seconds, then clears so the bar goes back to
        // "Say Hey Click" (or hides when nothing is listening).
        if hasResult && !agent.isRunning {
            guard hideTimer == nil else { return }
            hideTimer = Timer.scheduledTimer(withTimeInterval: 7 + Double(min(agent.finalReply.count, 140)) / 20, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.hideTimer = nil
                    // Not while it is still being read out, or while you are on it.
                    if Speaker.shared.isSpeaking || self?.hovering == true { self?.refresh(); return }
                    AgentWindowController.shared.agent.dismissResult()
                    self?.refresh()
                }
            }
        } else {
            hideTimer?.invalidate(); hideTimer = nil
        }
    }

    private func show() {
        updateFacts()
        if panel == nil {
            let p = NSPanel(contentRect: place(),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true   // until the pointer is on something you can press
            OwnWindows.hideFromAI(p)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let host = NSHostingView(rootView: HUDView())
            host.sizingOptions = []   // `fit` sizes the panel
            p.contentView = host
            panel = p
        }
        guard let p = panel else { return }
        guard !shown else { return }
        shown = true
        shownAt = Date()
        folded = false
        watchPointer(true)
        p.setFrame(place(), display: false)
        if fadeInPlace {   // the window just shrank into this spot
            fadeInPlace = false
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.3; p.animator().alphaValue = 1 }
            return
        }
        // Drop in from the menu bar, or just appear where you put it.
        let target = p.frame
        if spot == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { p.setFrameOrigin(NSPoint(x: target.minX, y: target.minY + 22)) }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.2, 0.4, 1)
            p.animator().alphaValue = 1
            p.animator().setFrameOrigin(target.origin)
        }
    }

    private func hide() {
        guard shown, let p = panel else { return }
        shown = false
        hovering = false
        watchPointer(false)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 },
                                             completionHandler: { Task { @MainActor in if !self.shown { p.orderOut(nil); p.contentView = nil; if self.panel === p { self.panel = nil } } } })
    }
}
