import AppKit
import SwiftUI

/// Draws the walkthrough over the whole screen. Clicks go straight through; Esc ends it.
@MainActor
final class ScreenTourOverlay: ObservableObject {
    static let shared = ScreenTourOverlay()
    @Published private(set) var step = 0
    private var window: NSPanel?
    private var run: Task<Void, Never>?
    private var monitors: [Any] = []

    /// `quiet` draws without speaking or "Esc to close" timing, for a tutorial step that speaks for itself.
    func show(_ tour: ScreenTour, quiet: Bool = false) {
        close()
        // The screen that was captured: the one holding the marks, which are measured from the main screen.
        let id = tour.marks.first.flatMap { Displays.holding(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) } ?? CGMainDisplayID()
        guard let screen = Displays.screen(id) ?? NSScreen.screens.first else { return }
        let area = CGDisplayBounds(id)
        let tour = ScreenTour(summary: tour.summary, marks: tour.marks.map {
            ScreenTour.Mark(rect: $0.rect.offsetBy(dx: -area.minX, dy: -area.minY), label: $0.label, explanation: $0.explanation)
        })
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        step = 0
        panel.contentView = NSHostingView(rootView: ScreenTourView(tour: tour, overlay: self))
        panel.orderFrontRegardless()
        window = panel

        let escape: (NSEvent) -> Void = { [weak self] event in
            if event.keyCode == 53 { Task { @MainActor in Speaker.shared.stop(); self?.close() } }
        }
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: escape),
                    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { escape($0); return $0 }].compactMap { $0 }

        run = Task { [weak self] in
            if quiet {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if !Task.isCancelled { self?.close() }
                return
            }
            for (index, mark) in tour.marks.enumerated() {
                self?.step = index
                Speaker.shared.say(mark.explanation)
                // Long enough to read or hear it.
                let words = Double(mark.explanation.split(separator: " ").count)
                try? await Task.sleep(nanoseconds: UInt64(max(4, words * 0.4) * 1_000_000_000))
                while Speaker.shared.isSpeaking && !Task.isCancelled { try? await Task.sleep(nanoseconds: 200_000_000) }
                if Task.isCancelled { return }
            }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { self?.close() }
        }
    }

    func close() {
        run?.cancel()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        window?.close()
        window = nil
    }
}

struct ScreenTourView: View {
    let tour: ScreenTour
    @ObservedObject var overlay: ScreenTourOverlay

    var body: some View {
        GeometryReader { space in
            // The window may sit below the menu bar; shift so marks land on the right pixels.
            let origin = space.frame(in: .global).origin
            let current = tour.marks[min(overlay.step, tour.marks.count - 1)]
            ZStack(alignment: .topLeading) {
                ForEach(0...min(overlay.step, tour.marks.count - 1), id: \.self) { i in
                    MarkRing(mark: tour.marks[i], number: i + 1, active: i == overlay.step)
                }
                MascotView(working: true, size: 52, mood: "happy")   // our mascot does the pointing
                    .shadow(color: .orange, radius: 8)
                    .position(x: current.rect.maxX + 18, y: current.rect.maxY + 24)
                    .animation(.spring(response: 0.6, dampingFraction: 0.75), value: overlay.step)
            }
            .offset(x: -origin.x, y: -origin.y)
            .overlay(alignment: current.rect.midY > space.size.height * 0.65 ? .top : .bottom) {
                VStack(spacing: 4) {
                    Text("\(overlay.step + 1) of \(tour.marks.count) · \(current.label)")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(current.explanation).font(.system(size: 14))
                    Text("Esc to close").font(.system(size: 10)).opacity(0.6)
                }
                .multilineTextAlignment(.center).foregroundStyle(.white)
                .padding(14).frame(maxWidth: 560)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.85)))
                .padding(60)
            }
        }
        .ignoresSafeArea()
    }
}

/// A ring that draws itself around the area, with its number and label.
private struct MarkRing: View {
    let mark: ScreenTour.Mark
    let number: Int
    let active: Bool
    @State private var drawn: CGFloat = 0

    var body: some View {
        let box = mark.rect.insetBy(dx: -8, dy: -8)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: min(box.height, box.width) * 0.3)
                .trim(from: 0, to: drawn)
                .stroke(Color.orange, style: StrokeStyle(lineWidth: active ? 4 : 2, lineCap: .round))
                .shadow(color: .black.opacity(0.5), radius: 3)
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
            Text("\(number)  \(mark.label)")
                .font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.black)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.yellow))
                .fixedSize()
                .position(x: box.midX, y: max(14, box.minY - 13))
        }
        .opacity(active ? 1 : 0.55)
        .onAppear { withAnimation(.easeInOut(duration: 0.7)) { drawn = 1 } }
    }
}
