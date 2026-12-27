import AppKit
import SwiftUI

/// Shows the day ahead when you first use the Mac each day, and lets the mascot read it out.
@MainActor
final class DayAheadControl: ObservableObject {
    static let shared = DayAheadControl()
    static let enabledKey = "OpenClickDayAhead"
    private static let shownKey = "OpenClickDayAheadShown"

    @Published private(set) var day = DayAhead(items: [])
    @Published private(set) var line = DayAhead.Line(text: "", row: nil)
    @Published private(set) var talking = false
    @Published private(set) var needsAccess = false
    private var panel: NSPanel?
    private var timer: Timer?
    private var reading: Task<Void, Never>?
    private var opening = false

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    var isShowing: Bool { panel != nil }

    func start() {
        timer?.invalidate()
        timer = nil
        guard Self.enabled else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    private func check() {
        let defaults = UserDefaults.standard, voice = VoiceCommandController.shared
        guard defaults.string(forKey: Self.shownKey) != DayAhead.day(Date()), defaults.bool(forKey: SetupView.doneKey),
              !opening, !GuardControl.shared.armed, !AgentWindowController.shared.agent.isRunning,
              !voice.onCall, !voice.listening, !voice.awake, !Speaker.shared.isSpeaking else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard DayAhead.isTime(Date(), shown: defaults.string(forKey: Self.shownKey), idle: idle, visible: Self.visible) else { return }
        show()
    }

    /// Not asleep with the lid closed, not on the lock screen, not another user's turn.
    private static var visible: Bool {
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0, let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true && session[kCGSessionOnConsoleKey as String] as? Bool != false
    }

    /// Also when you ask for it.
    func show() {
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            await load()
            guard !GuardControl.shared.armed else { return }
            UserDefaults.standard.set(DayAhead.day(Date()), forKey: Self.shownKey)
            present()
            read()
        }
    }

    func close() {
        guard panel != nil else { return }
        reading?.cancel()
        if talking { Speaker.shared.stop() }
        talking = false
        panel?.close()
        panel = nil
    }

    /// Only from the button on the card: macOS asks for permission here.
    func allow() {
        Task {
            await AgendaControl.shared.askToRead()
            await load()
            present()
            read()
        }
    }

    private func load() async {
        day = await AgendaControl.shared.dayAhead()
        needsAccess = !AgendaControl.canRead
    }

    /// The mascot goes through it line by line. In Silent mode the lines just pass by.
    func read() {
        reading?.cancel()
        let lines = day.script(greeting: DayAhead.greeting(at: Date(), name: GuardText.firstName(NSFullUserName())), canRead: !needsAccess) {
            $0.formatted(date: .omitted, time: .shortened)
        }
        reading = Task {
            talking = true
            for next in lines {
                line = next
                guard Speaker.shared.enabled else {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if Task.isCancelled { return }
                    continue
                }
                Speaker.shared.say(next.text)
                let stops = Speaker.shared.stops
                // "Stop", or something else being said, ends the reading; the card stays.
                while Speaker.shared.isSpeaking, Speaker.shared.stops == stops {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if Task.isCancelled { return }
                }
                if Speaker.shared.stops != stops { break }
            }
            guard !Task.isCancelled else { return }
            talking = false
            line.row = nil
        }
    }

    /// Stops the reading; the card stays.
    func hush() {
        reading?.cancel()
        Speaker.shared.stop()
        talking = false
        line.row = nil
    }

    private func present() {
        panel?.close()
        guard let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let host = NSHostingView(rootView: DayAheadView(control: self))
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(x: screen.maxX - size.width - 8, y: screen.maxY - size.height - 4, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        OwnWindows.hideFromAI(panel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

struct DayAheadView: View {
    @ObservedObject var control: DayAheadControl

    var body: some View {
        DayAheadCard(day: control.day, line: control.line, talking: control.talking, needsAccess: control.needsAccess,
                     allow: control.allow, again: control.read, hush: control.hush, close: control.close)
    }
}

struct DayAheadCard: View {
    let day: DayAhead
    let line: DayAhead.Line
    let talking: Bool
    let needsAccess: Bool
    var allow: () -> Void = {}
    var again: () -> Void = {}
    var hush: () -> Void = {}
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                MascotView(size: 62, mood: talking ? "happy" : "idle").frame(width: 92, height: 92)
                Text(line.text)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black)
                    .lineLimit(4).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.white))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.white).frame(width: 11, height: 11).rotationEffect(.degrees(45)).offset(x: -5)
                    }
            }
            .frame(height: 96)
            HStack(alignment: .firstTextBaseline) {
                Text("Your day ahead").font(.system(size: 15, weight: .bold, design: .rounded))
                Spacer()
                Text(Date().formatted(.dateTime.weekday(.wide).day().month())).font(.system(size: 11)).opacity(0.65)
            }
            if day.items.isEmpty {
                Text(needsAccess ? "I can't see your calendar and reminders yet." : "Nothing planned. Enjoy it.")
                    .font(.system(size: 12)).opacity(0.75)
            }
            VStack(spacing: 5) {
                ForEach(Array(day.items.enumerated()), id: \.offset) { index, item in row(item, on: line.row == index) }
            }
            if day.hidden > 0 { Text("+\(day.hidden) more").font(.system(size: 11)).opacity(0.65) }
            if !day.habits.isEmpty {
                Label("Nudges: " + day.habits.joined(separator: ", "), systemImage: "heart.fill")
                    .font(.system(size: 11)).opacity(0.65).lineLimit(2)
            }
            HStack(spacing: 8) {
                if needsAccess {
                    Button(action: allow) { Label("Show my calendar", systemImage: "calendar") }.buttonStyle(DayButton())
                } else if talking {
                    Button(action: hush) { Label("Stop reading", systemImage: "speaker.slash.fill") }.buttonStyle(DayButton())
                } else {
                    Button(action: again) { Label("Read again", systemImage: "speaker.wave.2.fill") }.buttonStyle(DayButton())
                }
                Spacer()
                Button(action: close) { Label("Got it", systemImage: "checkmark") }.buttonStyle(DayButton(main: true))
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: 330)
        .background(RoundedRectangle(cornerRadius: 22).fill(Color(red: 0.08, green: 0.07, blue: 0.13).opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(PanelStyle.gradient, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(7).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).padding(5).accessibilityLabel("Close")
        }
        .padding(8)
        .environment(\.colorScheme, .dark)
    }

    private func row(_ item: DayAhead.Item, on: Bool) -> some View {
        let (icon, color): (String, Color) = {
            switch item.kind {
            case .overdue: return ("exclamationmark", .red)
            case .pinned: return ("pin.fill", PanelStyle.pink)
            case .event: return ("calendar", .blue)
            case .reminder: return ("bell.fill", PanelStyle.orange)
            }
        }()
        return HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22)
                .background(Circle().fill(color.opacity(0.85)))
            Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            Text(item.kind == .overdue ? "Overdue" : item.time?.formatted(date: .omitted, time: .shortened) ?? (item.kind == .event ? "All day" : "Today"))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(item.kind == .overdue ? Color(red: 1, green: 0.55, blue: 0.5) : .white.opacity(0.7)).fixedSize()
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .glassCard(radius: 10, highlight: on)
        .accessibilityElement(children: .combine)
    }
}

/// The card's own buttons: a bright one for the main thing, a quiet one beside it.
private struct DayButton: ButtonStyle {
    var main = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(main ? AnyShapeStyle(PanelStyle.gradient) : AnyShapeStyle(Color.white.opacity(0.1))))
            .overlay(Capsule().strokeBorder(Color.white.opacity(main ? 0 : 0.22), lineWidth: 1))
            .shadow(color: main ? PanelStyle.orange.opacity(0.45) : .clear, radius: 8, y: 2)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}
