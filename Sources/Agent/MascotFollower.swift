import AppKit
import Combine
import SwiftUI

/// While OpenClick is using the mouse, a small mascot rides beside the pointer, so you can see it's not you.
/// Clicks pass through it and it is left out of screenshots.
@MainActor
final class MascotFollower: ObservableObject {
    static let shared = MascotFollower()
    private static let side: CGFloat = 56
    @Published fileprivate var pressed = false
    private var panel: NSPanel?
    private var timer: Timer?
    private var watch: AnyCancellable?

    /// The agent moved (or clicked with) the pointer.
    func ride(clicked: Bool = false) {
        if panel == nil { show() }
        guard clicked else { return }
        pressed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in self?.pressed = false }
    }

    private var target: NSPoint {
        let mouse = NSEvent.mouseLocation   // below and to the right, clear of what is being clicked
        return NSPoint(x: mouse.x + 14, y: mouse.y - Self.side - 6)
    }

    private func show() {
        let panel = NSPanel(contentRect: NSRect(origin: target, size: CGSize(width: Self.side, height: Self.side)),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: FollowerView(follower: self))
        panel.orderFrontRegardless()
        self.panel = panel

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                let now = panel.frame.origin, goal = self.target
                panel.setFrameOrigin(NSPoint(x: now.x + (goal.x - now.x) * 0.3, y: now.y + (goal.y - now.y) * 0.3))
            }
        }
        // Gone as soon as the task ends, including when you take the mouse or press Esc.
        watch = AgentWindowController.shared.agent.$phase.sink { [weak self] phase in
            if case .running = phase { return }
            self?.hide()
        }
    }

    private func hide() {
        timer?.invalidate()
        timer = nil
        watch = nil
        panel?.close()
        panel = nil
    }
}

private struct FollowerView: View {
    @ObservedObject var follower: MascotFollower

    var body: some View {
        MascotView(working: true, size: 44, mood: "working")
            .scaleEffect(follower.pressed ? 0.75 : 1)
            .animation(.spring(response: 0.18, dampingFraction: 0.5), value: follower.pressed)
            .frame(width: 56, height: 56)
    }
}
