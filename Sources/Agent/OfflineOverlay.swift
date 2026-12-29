import AppKit
import Network
import SwiftUI

/// A card with a worried mascot while there is no network, and a happy one when it returns.
/// It never takes focus; the ✕ closes it.
@MainActor
final class OfflineOverlay {
    static let shared = OfflineOverlay()
    private let monitor = NWPathMonitor()
    private var panel: NSPanel?
    private var change: Task<Void, Never>?
    private var notice = ConnectionNotice()

    func start() {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in OfflineOverlay.shared.update(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "OpenClick.network"))
    }

    private func update(online: Bool) {
        change?.cancel()
        change = Task {
            // Ignore blinks while switching networks.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            // Also runs once at launch: keep the offline phrases ready while there's a network.
            if online { Speaker.shared.saveOfflineClips() }
            PhoneRemote.shared.networkChanged()
            guard notice.isNews(online: online) else { return }
            show(online: online)
            guard online, let shown = panel else { return }
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                shown.close()
                if panel === shown { panel = nil }
            }
        }
    }

    private func show(online: Bool) {
        panel?.close()
        guard let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let size = NSSize(width: 320, height: 250)
        let panel = NSPanel(contentRect: NSRect(x: screen.maxX - size.width - 20, y: screen.minY + 20,
                                                width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        OwnWindows.hideFromAI(panel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: OfflineView(online: online) { [weak self, weak panel] in
            panel?.close()
            if self?.panel === panel { self?.panel = nil }
        })
        panel.orderFrontRegardless()
        self.panel = panel
        Speaker.shared.say(online ? "We're back online." : "We're offline.")
    }
}

struct OfflineView: View {
    let online: Bool
    var close: () -> Void
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                ForEach(0..<3, id: \.self) { ring in
                    Circle()
                        .stroke(online ? Color.green : PanelStyle.pink, lineWidth: 2)
                        .frame(width: 70, height: 70)
                        .scaleEffect(pulse ? 1.9 : 0.8)
                        .opacity(pulse ? 0 : 0.8)
                        .animation(.easeOut(duration: 1.8).repeatForever(autoreverses: false).delay(Double(ring) * 0.6), value: pulse)
                }
                MascotView(size: 58, mood: online ? "happy" : "sad")
                    .offset(y: pulse && !online ? 4 : -2)
                    .animation(.easeInOut(duration: 1).repeatForever(), value: pulse)
                Image(systemName: online ? "wifi" : "wifi.slash")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(online ? Color.green : PanelStyle.pink)
                    .offset(x: 46, y: -30)
                    .opacity(pulse || online ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.8).repeatForever(), value: pulse)
            }
            .frame(height: 130)
            Text(online ? "Back online" : "You're offline")
                .font(.system(size: 18, weight: .bold, design: .rounded))
            Text(online ? "Ready when you are." : "Turn Wi-Fi on from the menu bar, or say “turn on Wi-Fi”.")
                .font(.system(size: 12, design: .rounded))
                .multilineTextAlignment(.center)
                .opacity(0.75)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(width: 300, height: 230)
        .background(RoundedRectangle(cornerRadius: 24).fill(Color(red: 0.08, green: 0.07, blue: 0.13).opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(PanelStyle.gradient, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                    .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.14))).contentShape(Circle())
            }
            .buttonStyle(.plain).padding(10).accessibilityLabel("Close")
        }
        .padding(10)
        .onAppear { pulse = true }
    }
}
