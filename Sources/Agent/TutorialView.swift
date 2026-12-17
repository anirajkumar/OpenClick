import AppKit
import SwiftUI

/// The guide: a small window at the side that stays on top without taking focus,
/// so you can follow along in the app it is about.
@MainActor
final class TutorialGuide: ObservableObject {
    static let shared = TutorialGuide()
    @Published private(set) var tutorial: Tutorial?
    @Published private(set) var step = 0
    private var window: NSPanel?
    /// Set by the app: finds the current step on screen.
    var locate: ((String) async -> ScreenTour?)?
    @Published var pointing = UserDefaults.standard.object(forKey: "OpenClickTutorialPoints") as? Bool ?? true {
        didSet { UserDefaults.standard.set(pointing, forKey: "OpenClickTutorialPoints") }
    }
    @Published private(set) var status = ""
    private var search: Task<Void, Never>?

    /// Set by the app: OpenClick does the guide's task itself, explaining.
    var takeOver: ((String) -> Void)?

    var isOpen: Bool { window?.isVisible == true }

    func show(_ new: Tutorial) {
        tutorial = new
        step = 0
        if window == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 460),
                                styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "OpenClick guide"
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentViewController = NSHostingController(rootView: TutorialView(guide: self))
            panel.setContentSize(NSSize(width: 360, height: 460))
            if let area = NSScreen.main?.visibleFrame {
                panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - 376, y: area.maxY - 16))
            }
            window = panel
        }
        window?.orderFrontRegardless()
        speak()
    }

    func perform(_ command: Tutorial.Command) {
        guard let tutorial else { return }
        switch command {
        case .next where step < tutorial.steps.count - 1: step += 1; speak()
        case .next: Speaker.shared.say("That was the last step. Did it work?")
        case .back: step = max(0, step - 1); speak()
        case .again: speak()
        case .show: point(asked: true)
        case .youDoIt: perform(.close); takeOver?(tutorial.title)
        case .close: Speaker.shared.stop(); clear(); window?.close()
        }
    }

    private func speak() {
        guard let tutorial else { return }
        Speaker.shared.say("Step \(step + 1). \(tutorial.steps[step].detail)")
        if pointing { point(asked: false) } else { clear() }
    }

    private func clear() {
        search?.cancel()
        status = ""
        ScreenTourOverlay.shared.close()
    }

    /// Circles the thing this step is about. A newer step drops the older search.
    private func point(asked: Bool) {
        guard let tutorial, let locate else { return }
        clear()
        let text = tutorial.steps[step].title + ". " + tutorial.steps[step].detail
        status = "Looking for it on your screen…"
        search = Task { [weak self] in
            let found = await locate(text)
            guard let self, !Task.isCancelled, self.isOpen else { return }
            if let found {
                self.status = ""
                ScreenTourOverlay.shared.show(found, quiet: true)
            } else {
                self.status = "Not on screen yet. Get there, then press Show me."
                if asked { Speaker.shared.say("I can't see it yet. Open that screen, then say show me.") }
            }
        }
    }
}

private struct TutorialView: View {
    @ObservedObject var guide: TutorialGuide

    var body: some View {
        if let tutorial = guide.tutorial {
            VStack(alignment: .leading, spacing: 10) {
                Text("GUIDING · you click").font(.system(size: 10, weight: .bold)).foregroundStyle(.orange)
                Text(tutorial.title).font(.system(size: 16, weight: .bold, design: .rounded))
                ScrollViewReader { list in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(tutorial.steps.indices, id: \.self) { i in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(i + 1). \(tutorial.steps[i].title)").font(.system(size: 13, weight: .semibold))
                                    if i == guide.step {
                                        Text(tutorial.steps[i].detail).font(.system(size: 12)).textSelection(.enabled)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 10)
                                    .fill(Color.orange.opacity(i == guide.step ? 0.22 : 0.06)))
                                .opacity(i < guide.step ? 0.55 : 1)
                                .id(i)
                            }
                        }
                    }
                    .onChange(of: guide.step) { step in withAnimation { list.scrollTo(step) } }
                }
                Toggle("Point on my screen", isOn: $guide.pointing).font(.system(size: 11)).toggleStyle(.checkbox)
                if !guide.status.isEmpty { Text(guide.status).font(.system(size: 11)).foregroundStyle(.secondary) }
                HStack {
                    Button("Back") { guide.perform(.back) }.disabled(guide.step == 0)
                    Button("Repeat") { guide.perform(.again) }
                    Button("Show me") { guide.perform(.show) }
                    Spacer()
                    Button("Next") { guide.perform(.next) }.buttonStyle(.borderedProminent).tint(.orange)
                }
                Text("Or say “next”, “back”, “repeat”, “show me”, “you do it” or “close the guide”. Menus can differ from this.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(minWidth: 320, minHeight: 300)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                if (note.object as? NSWindow)?.title == "OpenClick guide" { ScreenTourOverlay.shared.close(); Speaker.shared.stop() }
            }
        }
    }
}
