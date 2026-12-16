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

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { show() } else { panel?.orderOut(nil); panel = nil; cancellable = nil }
    }

    func startIfEnabled() { if enabled { show() } }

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
        panel.sharingType = .none   // stays out of the screenshots sent to Claude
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

    private var mood: String {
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
        }
        .frame(width: 120, height: 120)
    }
}
