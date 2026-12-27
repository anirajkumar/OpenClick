import AppKit
import Combine
import SwiftUI

/// Just the mascot, floating over everything: drag it anywhere, tap it to speak, tap again to send.
@MainActor
final class FloatingMascot {
    static let shared = FloatingMascot()
    static let enabledKey = "OpenClickFloatingMascot"
    private static let originKey = "OpenClickFloatingMascotOrigin"
    private static let side: CGFloat = 120
    private var panel: NSPanel?
    private var cancellable: AnyCancellable?
    private var bubble: NSPanel?

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { show() } else { hide() }
    }

    /// Out of sight while an app fills the screen, unless it is telling you something.
    func stepAside(_ aside: Bool) {
        guard let panel else { return }
        let hidden = aside && bubble == nil
        if hidden, panel.isVisible { panel.orderOut(nil) } else if !hidden, !panel.isVisible { panel.orderFrontRegardless() }
    }

    func startIfEnabled() { if enabled { show() } }

    /// Says it in a bubble above the mascot, bringing the mascot out just for this if it's switched off.
    func speak(_ text: String) {
        present(SpeechBubble {
            Text(text).font(.system(size: 14, weight: .bold, design: .rounded))
        })
    }

    func countDown(to end: Date) {
        present(SpeechBubble { Countdown(end: end) })
    }

    func dismissBubble() {
        closeBubble()
        if !enabled { hide() }
    }

    private func present(_ view: some View) {
        show()
        closeBubble()
        guard let panel else { return }
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(panel.frame.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        let above = panel.frame.maxY + size.height <= screen.maxY
        let y = above ? panel.frame.maxY - 8 : panel.frame.minY - size.height + 8
        let bubble = NSPanel(contentRect: NSRect(x: x, y: y, width: size.width, height: size.height),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bubble.level = .floating
        bubble.isOpaque = false
        bubble.backgroundColor = .clear
        OwnWindows.hideFromAI(bubble)
        bubble.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let content = NSView(frame: host.frame)
        let click = DragHandle(frame: host.frame)
        click.onTap = { AgendaControl.shared.acknowledge() }
        content.addSubview(host)
        content.addSubview(click)
        bubble.contentView = content
        panel.addChildWindow(bubble, ordered: .above)   // moves with the mascot
        self.bubble = bubble
    }

    private func closeBubble() {
        if let bubble { panel?.removeChildWindow(bubble); bubble.orderOut(nil) }
        bubble = nil
    }

    private func hide() {
        closeBubble()
        panel?.orderOut(nil)
        panel = nil
        cancellable = nil
    }

    private func show() {
        guard panel == nil else { return }
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        var origin = NSPoint(x: screen.maxX - Self.side - 24, y: screen.minY + 24)
        if let saved = UserDefaults.standard.string(forKey: Self.originKey).map(NSPointFromString),
           NSScreen.screens.contains(where: { $0.frame.intersects(NSRect(origin: saved, size: CGSize(width: Self.side, height: Self.side))) }) {
            origin = saved
        }
        let panel = NSPanel(contentRect: NSRect(origin: origin, size: CGSize(width: Self.side, height: Self.side)),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        OwnWindows.hideFromAI(panel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let content = NSView(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        let mascot = NSHostingView(rootView: FloatingMascotView())
        mascot.frame = content.bounds
        let handle = DragHandle(frame: content.bounds)   // on top, so it gets every click
        handle.onTap = { FloatingMascot.tapped() }
        handle.onDrop = { UserDefaults.standard.set(NSStringFromPoint($0), forKey: Self.originKey) }
        content.addSubview(mascot)
        content.addSubview(handle)
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel

        // While a task runs, clicks go through it, so it can't get in the agent's way. Esc still stops.
        cancellable = AgentWindowController.shared.agent.$phase.sink { [weak panel] phase in
            let running: Bool
            if case .running = phase { running = true } else { running = false }
            panel?.ignoresMouseEvents = running
            panel?.alphaValue = running ? 0.55 : 1
        }
    }

    private static func tapped() {
        Speaker.shared.stop()
        VoiceCommandController.shared.tapToTalk()
    }
}

private final class DragHandle: NSView {
    var onTap: () -> Void = {}
    var onDrop: (NSPoint) -> Void = { _ in }
    private var start = NSPoint.zero
    private var origin = NSPoint.zero
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = NSEvent.mouseLocation
        origin = window?.frame.origin ?? .zero
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        if hypot(dx, dy) > 4 { dragged = true }
        if dragged { window?.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy)) }
    }

    override func mouseUp(with event: NSEvent) {
        if dragged { onDrop(window?.frame.origin ?? .zero) } else { onTap() }
    }
}

private struct FloatingMascotView: View {
    @ObservedObject var voice = VoiceCommandController.shared
    @ObservedObject var agent = AgentWindowController.shared.agent

    @ObservedObject var agenda = AgendaControl.shared

    private var mood: String {
        if agenda.announcement != nil { return "happy" }
        if agent.isRunning { return "working" }
        if voice.micOpen && (voice.listening || voice.awake) { return "listening" }
        switch agent.phase {
        case .finished: return "happy"
        case .stopped, .failed: return "sad"
        default: return "idle"
        }
    }

    var body: some View {
        ZStack {
            PulseRings(active: voice.listening || voice.awake, color: PanelStyle.pink)
            MascotView(working: agent.isRunning, size: 64, mood: mood)
                .modifier(Jumping(on: agenda.jumping))
        }
        .frame(width: 120, height: 120)
    }
}

private struct SpeechBubble<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .foregroundStyle(.black)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 230)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(PanelStyle.orange, lineWidth: 2))
            .padding(6)
    }
}

struct Countdown: View {
    let end: Date

    var body: some View {
        TimelineView(.animation) { now in
            Text(Agenda.clock(end.timeIntervalSince(now.date)))
                .font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit())
        }
    }
}

/// Up and down on the spot, to get your attention.
struct Jumping: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: !on)) { now in
            content.offset(y: on ? -abs(sin(now.date.timeIntervalSinceReferenceDate * 6)) * 16 : 0)
        }
    }
}
