import AppKit
import SwiftUI

/// The guide: a small window at the side that stays on top without taking focus. While following
/// along it watches for your click or Return, looks at the screen again and gives the next step.
@MainActor
final class TutorialGuide: ObservableObject {
    static let shared = TutorialGuide()
    @Published private(set) var tutorial: Tutorial?
    @Published private(set) var step = 0
    @Published private(set) var status = ""
    @Published var following = UserDefaults.standard.object(forKey: "OpenClickTutorialPoints") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(following, forKey: "OpenClickTutorialPoints")
            if following { start() } else { stopFollowing(); written() }
        }
    }
    private var outline: Tutorial?
    private var window: NSPanel?
    private var search: Task<Void, Never>?
    private var monitors: [Any] = []
    private var looks = 0
    private var finished = false
    private var lastStep = Date()
    private var misses = 0   // looks that gave nothing new
    /// Set by the app: what to do next, judged from the screen.
    var follow: ((String) async -> Tutorial.Progress?)?
    /// Set by the app: OpenClick does the guide's task itself, explaining.
    var takeOver: ((String) -> Void)?

    var isOpen: Bool { window?.isVisible == true }

    func show(_ new: Tutorial) {
        stopFollowing()
        outline = new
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
        if following { start() } else { written() }
    }

    func perform(_ command: Tutorial.Command) {
        guard let tutorial else { if command == .close { window?.close() }; return }
        switch command {
        case .next where following && step == tutorial.steps.count - 1:
            lastStep = Date()
            misses = 0
            look(after: 0)
        case .next where step < tutorial.steps.count - 1: step += 1; speak()
        case .next: Speaker.shared.say("That was the last step. Did it work?")
        case .back: step = max(0, step - 1); speak()
        case .again: speak()
        case .show:
            lastStep = Date()
            misses = 0
            if following { look(after: 0) } else { following = true }
        case .youDoIt: let topic = tutorial.title; perform(.close); takeOver?(topic)
        case .close: closed(); window?.close()
        }
    }

    /// The window is going away, however it was closed.
    func closed() {
        Speaker.shared.stop()
        stopFollowing()
    }

    /// The guide as written in advance, with no looking at the screen.
    private func written() {
        tutorial = outline
        step = 0
        speak()
    }

    private func start() {
        guard let outline, isOpen else { return }
        stopFollowing()
        tutorial = Tutorial(title: outline.title, steps: [])
        step = 0
        looks = 0
        finished = false
        lastStep = Date()
        misses = 0
        // Only that a click or Return happened is noticed, never what is typed.
        // These don't see OpenClick's own windows.
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor in self?.acted() }
        }, NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if [36, 76].contains(event.keyCode) { Task { @MainActor in self?.acted() } }
        }].compactMap { $0 }
        look(after: 0)
    }

    private func stopFollowing() {
        search?.cancel()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        status = ""
        ScreenTourOverlay.shared.close()
    }

    private func acted() {
        guard isOpen, following, !finished else { return }
        guard !Tutorial.isStalled(sinceStep: Date().timeIntervalSince(lastStep), misses: misses) else {
            search?.cancel()
            ScreenTourOverlay.shared.close()
            status = "Paused, so I'm not watching. Say “show me” to carry on."
            return
        }
        look(after: 1.2)   // let the app react, and let a quick second click replace this look
    }

    private func look(after delay: TimeInterval) {
        guard let outline, let follow, !finished else { return }
        search?.cancel()
        ScreenTourOverlay.shared.close()
        search = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.isOpen else { return }
            guard self.looks < Tutorial.maxLooks else {
                self.status = "That's a lot of steps, so I stopped looking. Close and ask again."
                return
            }
            self.looks += 1
            self.status = "Looking at your screen…"
            let given = self.tutorial?.steps ?? []
            let progress = await follow(Tutorial.followPrompt(goal: outline.title, outline: outline.steps, given: given))
            guard !Task.isCancelled, self.isOpen else { return }
            self.status = ""
            switch progress {
            case .done:
                self.finished = true
                self.status = "Done. You did it."
                Speaker.shared.say("That's it, you did it.")
            case .step(let next, let circle):
                var steps = self.tutorial?.steps ?? []
                let repeated = steps.last?.title == next.title
                if repeated { steps[steps.count - 1] = next } else { steps.append(next) }
                if repeated { self.misses += 1 } else { self.misses = 0; self.lastStep = Date() }
                self.tutorial = Tutorial(title: outline.title, steps: steps)
                self.step = steps.count - 1
                if let circle { ScreenTourOverlay.shared.show(circle, quiet: true) }
                if !repeated { self.speak() }
            case nil:
                self.status = "I couldn't work out the next step. Say show me to try again."
            }
        }
    }

    private func speak() {
        guard let tutorial, tutorial.steps.indices.contains(step) else { return }
        Speaker.shared.say("Step \(step + 1). \(tutorial.steps[step].detail)")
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
                Toggle("Follow my screen and circle each step", isOn: $guide.following).font(.system(size: 11)).toggleStyle(.checkbox)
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
                if (note.object as? NSWindow)?.title == "OpenClick guide" { guide.closed() }
            }
        }
    }
}
