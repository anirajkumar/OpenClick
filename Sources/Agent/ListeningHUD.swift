import AppKit
import Combine
import SwiftUI

/// Status "bulb" that hangs below the menu-bar mascot: a glowing light plus a
/// line of text for what OpenClick is doing (listening, working, done, error).
@MainActor
final class ListeningHUD {
    static let shared = ListeningHUD()
    private var panel: NSPanel?
    private var cancellable: AnyCancellable?
    private var hideTimer: Timer?
    private var shown = false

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

    /// Where the status capsule sits (below the menu-bar mascot, top centre). The window animates to and from here.
    func barRect() -> NSRect {
        let size = NSSize(width: 360, height: 50)
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.frame ?? .zero
        if let icon = StatusItemController.shared.iconFrame {
            return NSRect(x: icon.midX - size.width / 2, y: icon.minY - size.height - 4, width: size.width, height: size.height)
        }
        return NSRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 34, width: size.width, height: size.height)
    }

    func refresh() {
        let voice = VoiceCommandController.shared
        let agent = AgentWindowController.shared.agent
        // Only one of window / bar at a time: the bar appears when the window is tucked away.
        if AgentWindowController.shared.windowVisible {
            hideTimer?.invalidate(); hideTimer = nil
            hide()
            return
        }
        if voice.micOpen || agent.isRunning { dismissed = false }
        // Auto-hide: nothing to show while it only waits for "Hey Click".
        let idle = !agent.isRunning && !voice.awake && !voice.listening && !voice.muted && !Speaker.shared.isSpeaking
        if dismissed || BarMode.current == .hidden || (voice.hushed && !voice.awake && !voice.listening && !agent.isRunning) || (BarMode.current == .auto && idle && agent.phase == .idle) {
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
        // A finished/stopped result stays up for a few seconds, then clears so the bar goes back to
        // "Say Hey Click" (or hides when nothing is listening).
        if hasResult && !agent.isRunning {
            guard hideTimer == nil else { return }
            hideTimer = Timer.scheduledTimer(withTimeInterval: 7 + Double(min(agent.finalReply.count, 140)) / 20, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    self?.hideTimer = nil
                    // Not while it is still being read out.
                    if Speaker.shared.isSpeaking { self?.refresh(); return }
                    AgentWindowController.shared.agent.dismissResult()
                    self?.refresh()
                }
            }
        } else {
            hideTimer?.invalidate(); hideTimer = nil
        }
    }

    private func show() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 72),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = false
            p.sharingType = .none   // stays out of the screenshots sent to the AI
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.contentView = NSHostingView(rootView: StatusBulbView().onTapGesture { AgentWindowController.shared.barTapped() }.help("Click to stop or start listening")
                .contextMenu {
                    Button("Auto-hide") {
                        UserDefaults.standard.set(BarMode.auto.rawValue, forKey: BarMode.key)
                        ListeningHUD.shared.refresh()
                    }
                    Button("Hide this bar") {
                        UserDefaults.standard.set(BarMode.hidden.rawValue, forKey: BarMode.key)
                        ListeningHUD.shared.refresh()
                    }
                })
            panel = p
        }
        guard let p = panel else { return }
        guard !shown else { return }
        shown = true
        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        if let icon = StatusItemController.shared.iconFrame {
            let x = min(max(icon.midX - p.frame.width / 2, screenFrame.minX + 8), screenFrame.maxX - p.frame.width - 8)
            p.setFrameOrigin(NSPoint(x: x, y: icon.minY - p.frame.height + 6))
        } else {
            p.setFrameOrigin(NSPoint(x: screenFrame.midX - p.frame.width / 2, y: screenFrame.maxY - p.frame.height))
        }
        if fadeInPlace {   // the window just shrank into this spot
            fadeInPlace = false
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.3; p.animator().alphaValue = 1 }
            return
        }
        // Drop in from the menu-bar mascot.
        let target = p.frame
        p.setFrameOrigin(NSPoint(x: target.minX, y: target.minY + 26))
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
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 },
                                             completionHandler: { if !self.shown { p.orderOut(nil) } })
    }
}

private struct StatusBulbView: View {
    @ObservedObject var voice = VoiceCommandController.shared
    @ObservedObject var agent = AgentWindowController.shared.agent

    private struct Look { var text: String; var color: Color; var pulse: Double }

    private var look: Look {
        if voice.muted && !agent.isRunning {
            let reply = agent.finalReply.isEmpty ? "Speaking…" : SpokenText.shorten(agent.finalReply, limit: 140)
            return Look(text: reply, color: .green, pulse: 0.8)
        }
        if voice.sleeping && !voice.micOpen && !agent.isRunning {
            return Look(text: "Paused · tap to resume", color: .gray, pulse: 0)
        }
        if !agent.isRunning && (voice.awake || voice.listening) {
            return Look(text: voice.heard.isEmpty ? (voice.notice.isEmpty ? "Listening…" : voice.notice) : "“\(voice.heard)”", color: Brand.orange, pulse: 1.4)
        }
        switch agent.phase {
        case .running: return Look(text: ActivityText.from(log: agent.taskLog), color: Brand.pink, pulse: 1.0)
        case .finished: return Look(text: agent.finalReply.isEmpty ? "Done" : SpokenText.shorten(agent.finalReply, limit: 140), color: .green, pulse: 0)
        case .stopped(let r): return Look(text: r, color: .yellow, pulse: 0)
        case .failed(let m): return Look(text: m, color: .red, pulse: 0)
        case .idle: break
        }
        if !voice.micOpen {
            let text = voice.handsFree ? "Paused · tap to resume" : "Tap to start listening"
            return Look(text: text, color: .gray, pulse: 0)
        }
        return Look(text: "Say “Hey Click”…", color: Brand.orange.opacity(0.6), pulse: 0.5)
    }

    private var speaking: Bool {
        guard !agent.isRunning else { return false }
        if voice.muted { return true }
        if case .finished = agent.phase { return Speaker.shared.isSpeaking }
        return false
    }

    private var working: Bool { agent.isRunning || (voice.micOpen && voice.speaking) }

    var body: some View {
        let l = look
        VStack(spacing: 0) {
            // Little connector so the bar reads as hanging from the menu-bar mascot.
            Capsule().fill(Brand.orange.opacity(0.7)).frame(width: 3, height: 8)
            HStack(spacing: 10) {
                MascotBadge(color: l.color, pulse: l.pulse, working: working)
                Group {
                    // What is being said scrolls along with the voice.
                    if speaking {
                        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                            Text(SpokenText.soFar(Speaker.shared.lastSpoken, progress: Speaker.shared.progress))
                                .lineLimit(1).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    // Your own words keep the newest end in view; everything else reads from the start.
                    } else if !agent.isRunning && (voice.awake || voice.listening) {
                        Text(l.text).lineLimit(1).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Ticker(text: l.text).id(l.text)
                    }
                }
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                if voice.micOpen { WaveformBars(level: voice.level).scaleEffect(0.6).frame(width: 40) }
                // What a tap does: stop while it listens or works, otherwise start / resume listening.
                Image(systemName: voice.micOpen || agent.isRunning ? "stop.fill" : (voice.handsFree ? "play.fill" : "mic.fill"))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(.white.opacity(0.14)))
            }
            .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 0.19, green: 0.11, blue: 0.07),
                                                  Color(red: 0.09, green: 0.06, blue: 0.11)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Capsule().stroke(LinearGradient(colors: [Brand.orange, Brand.pink.opacity(0.7)],
                                                             startPoint: .leading, endPoint: .trailing), lineWidth: 1.2))
                    .shadow(color: Brand.orange.opacity(0.35), radius: 10, y: 2)
            )
            .animation(.easeInOut(duration: 0.2), value: l.text)
        }
        .frame(width: 360)
        .padding(.horizontal, 10)
    }
}

/// One line. What doesn't fit slides past once, after a moment to read the start.
private struct Ticker: View {
    let text: String
    @State private var shownAt = Date()

    private var width: CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? font
        return ceil((text as NSString).size(withAttributes: [.font: rounded]).width) + 4
    }

    var body: some View {
        GeometryReader { room in
            let extra = max(0, width - room.size.width)
            TimelineView(.animation(paused: extra == 0)) { now in
                Text(text).lineLimit(1).fixedSize()
                    .offset(x: -min(extra, max(0, now.date.timeIntervalSince(shownAt) - 1.5) * 55))
                    .frame(width: room.size.width, height: room.size.height, alignment: .leading)
            }
        }
        .frame(height: 18)
        .clipped()
    }
}

private enum Brand {
    static let orange = Color(red: 1.0, green: 0.55, blue: 0.2)
    static let pink = Color(red: 1.0, green: 0.35, blue: 0.5)
}

/// Mascot with a state-coloured ring that ripples while active.
private struct MascotBadge: View {
    var color: Color
    var pulse: Double
    var working: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: pulse == 0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let p = pulse > 0 ? (t * pulse).truncatingRemainder(dividingBy: 1) : 1
            ZStack {
                if pulse > 0 {
                    Circle().stroke(color.opacity(0.8 * (1 - p)), lineWidth: 2)
                        .frame(width: 30, height: 30).scaleEffect(1 + p * 0.5)
                }
                Circle().fill(color.opacity(0.18)).frame(width: 32, height: 32)
                Circle().stroke(color.opacity(0.9), lineWidth: 1.5).frame(width: 32, height: 32)
                MascotView(working: working, size: 24)
            }
            .frame(width: 40, height: 40)
        }
    }
}
