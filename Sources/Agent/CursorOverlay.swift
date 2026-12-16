import AppKit
import SwiftUI

/// A click-through ripple that follows the real mouse pointer while the agent is moving it,
/// so you can see the pointer is being driven by OpenClick. Bursts brighter on each click.
@MainActor
final class CursorOverlay: ObservableObject {
    static let shared = CursorOverlay()

    @Published private(set) var burstAt = Date.distantPast
    private var panel: NSPanel?
    private var timer: Timer?
    private let side: CGFloat = 160

    func start() {
        guard timer == nil else { return }
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.sharingType = .none   // keep the effect out of the screenshots sent to Claude
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.contentView = NSHostingView(rootView: CursorRippleView(model: self))
            panel = p
        }
        panel?.alphaValue = 1
        follow()
        panel?.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.follow() }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        guard let p = panel else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 },
                                             completionHandler: { Task { @MainActor in if self.timer == nil { p.orderOut(nil) } } })
    }

    func burst() { burstAt = Date() }

    private func follow() {
        let m = NSEvent.mouseLocation
        panel?.setFrameOrigin(NSPoint(x: m.x - side / 2, y: m.y - side / 2))
    }
}

private struct CursorRippleView: View {
    @ObservedObject var model: CursorOverlay
    private let orange = Color(red: 1.0, green: 0.55, blue: 0.2)
    private let pink = Color(red: 1.0, green: 0.35, blue: 0.5)

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let b = ctx.date.timeIntervalSince(model.burstAt)
            ZStack {
                // Constant soft ripples while the agent is driving the pointer.
                ForEach(0..<2, id: \.self) { i in
                    let p = (t / 1.1 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                    Circle().stroke(orange.opacity(0.55 * (1 - p)), lineWidth: 2)
                        .frame(width: 26 + p * 80, height: 26 + p * 80)
                }
                Circle()
                    .fill(RadialGradient(colors: [orange.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 22))
                    .frame(width: 44, height: 44)
                // Bigger burst on a click.
                if b >= 0 && b < 0.6 {
                    let q = b / 0.6
                    Circle().stroke(pink.opacity(1 - q), lineWidth: 3).frame(width: 20 + q * 130, height: 20 + q * 130)
                    Circle().fill(orange.opacity(0.4 * (1 - q))).frame(width: 16 + q * 60, height: 16 + q * 60)
                }
            }
            .frame(width: 160, height: 160)
        }
    }
}
