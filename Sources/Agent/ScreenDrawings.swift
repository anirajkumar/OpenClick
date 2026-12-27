import AppKit
import SwiftUI

/// Circles, arrows and notes on top of every app while a task goes on. Clicks go straight through, and they
/// are left out of screenshots. They stay for two minutes, until Esc, or until you say "clear the drawings".
@MainActor
final class ScreenDrawings {
    static let shared = ScreenDrawings()
    private var panels: [NSPanel] = []
    private var monitors: [Any] = []
    private var ending: Task<Void, Never>?

    var isShowing: Bool { !panels.isEmpty }

    func show(_ drawings: [ScreenDrawing]) {
        clear()
        for id in Displays.all() {
            let area = CGDisplayBounds(id)
            let here = drawings.filter { area.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
                .map { ScreenDrawing(kind: $0.kind, rect: $0.rect.offsetBy(dx: -area.minX, dy: -area.minY), text: $0.text) }
            guard !here.isEmpty, let screen = Displays.screen(id) else { continue }
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .statusBar
            OwnWindows.hideFromAI(panel)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: DrawingsView(drawings: here))
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        guard isShowing else { return }
        // Not the Escape the agent itself presses.
        let escape: (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == 53, event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }
            Task { @MainActor in self?.clear() }
        }
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: escape),
                    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { escape($0); return $0 }].compactMap { $0 }
        ending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            if !Task.isCancelled { self?.clear() }
        }
    }

    func clear() {
        ending?.cancel(); ending = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panels.forEach { $0.close() }
        panels = []
    }
}

private struct DrawingsView: View {
    let drawings: [ScreenDrawing]
    @State private var drawn: CGFloat = 0

    var body: some View {
        GeometryReader { space in
            let origin = space.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                ForEach(Array(drawings.enumerated()), id: \.offset) { _, drawing in shape(drawing, in: space.size) }
            }
            .offset(x: -origin.x, y: -origin.y)
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.easeInOut(duration: 0.5)) { drawn = 1 } }
    }

    @ViewBuilder private func shape(_ drawing: ScreenDrawing, in size: CGSize) -> some View {
        let box = drawing.rect
        switch drawing.kind {
        case .circle:
            let ring = CGRect(x: box.midX, y: box.midY, width: 0, height: 0).insetBy(dx: -max(box.width, 24) / 2 - 8, dy: -max(box.height, 24) / 2 - 8)
            RoundedRectangle(cornerRadius: min(ring.height, ring.width) * 0.35)
                .trim(from: 0, to: drawn)
                .stroke(Color.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .shadow(color: .black.opacity(0.5), radius: 3)
                .frame(width: ring.width, height: ring.height)
                .position(x: ring.midX, y: ring.midY)
            label(drawing.text, at: CGPoint(x: ring.midX, y: ring.minY > 34 ? ring.minY - 16 : ring.maxY + 18), in: size)
        case .arrow:
            // It comes from whichever side has room.
            let dx: CGFloat = box.minX > size.width / 2 ? -90 : 90, dy: CGFloat = box.minY > size.height / 2 ? -70 : 70
            let tail = CGPoint(x: box.minX + dx, y: box.minY + dy)
            Arrow(from: tail, to: box.origin)
                .trim(from: 0, to: drawn)
                .stroke(Color.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.5), radius: 3)
            label(drawing.text, at: CGPoint(x: tail.x, y: tail.y + (dy > 0 ? 16 : -16)), in: size)
        case .note:
            label(drawing.text, at: CGPoint(x: box.minX, y: box.minY), in: size)
        }
    }

    @ViewBuilder private func label(_ text: String, at point: CGPoint, in size: CGSize) -> some View {
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.black)
                .multilineTextAlignment(.center).lineLimit(4)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.yellow))
                .frame(maxWidth: 260)
                .position(x: min(max(point.x, 135), max(135, size.width - 135)), y: min(max(point.y, 40), max(40, size.height - 40)))
        }
    }
}

private struct Arrow: Shape {
    let from, to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        let angle = atan2(to.y - from.y, to.x - from.x)
        for side in [CGFloat.pi * 0.82, -CGFloat.pi * 0.82] {
            path.move(to: to)
            path.addLine(to: CGPoint(x: to.x + cos(angle + side) * 22, y: to.y + sin(angle + side) * 22))
        }
        return path
    }
}

/// Shown while a task is paused. It never takes focus from the app you are using.
@MainActor
enum PauseCard {
    private static var panel: NSPanel?

    static func show(_ why: String, resume: @escaping () -> Void, stop: @escaping () -> Void) {
        close()
        let card = VStack(spacing: 10) {
            Text(why).font(.system(size: 14, weight: .semibold, design: .rounded)).multilineTextAlignment(.center)
            Text("Say “continue”, or tell me what to change.").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack {
                Button("Stop", action: stop)
                Button("Continue", action: resume).buttonStyle(.borderedProminent).tint(.orange)
            }
        }
        .padding(16).frame(width: 300)
        let new = NSPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        new.title = "OpenClick"
        new.level = .statusBar
        new.isReleasedWhenClosed = false
        OwnWindows.hideFromAI(new)
        new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        new.contentViewController = NSHostingController(rootView: card)
        // Top right, out of the way of what you paused it to do.
        let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        new.layoutIfNeeded()
        new.setFrameTopLeftPoint(NSPoint(x: area.maxX - new.frame.width - 20, y: area.maxY - 20))
        new.orderFrontRegardless()
        panel = new
    }

    static func close() { panel?.close(); panel = nil }
}
