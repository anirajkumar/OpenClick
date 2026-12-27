import SwiftUI

/// The day's facts on the big HUD. Read a few times a minute, not on every frame.
struct HUDFacts: Equatable {
    var next: String?, nextTime: String?
    var timerEnd: Date?
    var nudge: String?, nudgeIn: String?
    var screen: String?
}

/// The live HUD: reads the voice, the agent and the day, and hands them to the card.
struct HUDView: View {
    @ObservedObject var hud = ListeningHUD.shared
    @ObservedObject private var voice = VoiceCommandController.shared
    @ObservedObject private var agent = AgentWindowController.shared.agent
    @ObservedObject private var agenda = AgendaControl.shared
    @AppStorage(HUDStyle.key) private var style = HUDStyle.aura.rawValue
    @AppStorage(HUDPart.bigKey) private var big = false
    @AppStorage(HUDPart.key) private var hidden = ""

    private var content: HUDContent {
        var now = HUDContent.Input()
        now.running = agent.isRunning
        now.paused = agent.isPaused
        now.quiet = voice.hushed
        now.canPause = agent.steerable
        now.step = agent.stepCount
        now.micOpen = voice.micOpen
        now.handsFree = voice.handsFree
        now.awake = voice.awake || voice.listening
        now.speaking = hud.talking
        now.heard = voice.heard
        now.notice = voice.notice
        now.activity = ActivityText.from(log: agent.taskLog)
        now.ask = String(agent.currentTask.prefix(160))
        now.reply = SpokenText.shorten(agent.finalReply, limit: 200)
        now.spoken = hud.spoken
        switch agent.phase {
        case .finished: now.result = .done
        case .stopped(let why): now.result = .stopped(why)
        case .failed(let why): now.result = .failed(why)
        default: break
        }
        return HUDContent(now)
    }

    var body: some View {
        var facts = hud.facts
        facts.timerEnd = agenda.timerEnd
        return HUDCard(style: HUDStyle.from(style), big: big, content: content, facts: facts, hidden: HUDPart.hidden(hidden),
                       level: voice.level, folded: hud.folded, act: ListeningHUD.shared.perform)
            .fixedSize()
            .background(GeometryReader { space in
                Color.clear.onAppear { hud.fit(space.size) }.onChange(of: space.size) { hud.fit($0) }
            })
            .onHover { hud.hovering = $0 }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .coordinateSpace(name: "hud")
            .onPreferenceChange(SolidKey.self) { hud.solid = $0 }
    }
}

/// Where the HUD can be pressed.
private struct SolidKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}
private extension View {
    func solid() -> some View {
        background(GeometryReader { space in Color.clear.preference(key: SolidKey.self, value: [space.frame(in: .named("hud"))]) })
    }
}

/// One card in any of the four styles and two sizes. Draws only what it is given.
struct HUDCard: View {
    let style: HUDStyle
    let big: Bool
    let content: HUDContent
    let facts: HUDFacts
    var hidden: Set<HUDPart> = []
    var level = 0.0
    var folded = false
    var act: (HUDContent.Action) -> Void = { _ in }

    static let ink = Color(red: 0.05, green: 0.043, blue: 0.07)
    private var accent: Color {
        switch content.state {
        case .idle: return PanelStyle.orange.opacity(0.75)
        case .listening: return PanelStyle.orange
        case .working: return PanelStyle.pink
        case .speaking, .done: return Color(red: 0.29, green: 0.87, blue: 0.5)
        case .paused, .stopped: return .yellow
        case .failed: return Color(red: 1, green: 0.4, blue: 0.36)
        case .off: return Color(white: 0.55)
        }
    }
    private var active: Bool { content.state == .listening || content.state == .working || content.state == .speaking }

    var body: some View {
        Group {
            if folded { line } else { switch (style, big) {
            case (.island, false): islandSmall
            case (.island, true): islandBig
            case (.orbit, false): orbitSmall
            case (.orbit, true): orbitBig
            case (.aura, false): auraSmall
            case (.aura, true): auraBig
            case (.buddy, false): buddySmall
            case (.buddy, true): buddyBig
            } }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .contextMenu { HUDMenu() }
        .animation(.easeOut(duration: 0.18), value: content.state)
    }

    /// Waiting: rest the pointer on it to open it, or press it for the big one.
    private var line: some View {
        Glow(color: accent, on: false, strength: 0).frame(width: 150, height: 5)
            .contentShape(Rectangle()).onTapGesture { grow(true) }.solid()
            .accessibilityElement().accessibilityLabel("OpenClick, \(content.title)").accessibilityAddTraits(.isButton)
            .padding(.horizontal, 12).padding(.bottom, 12)
    }

    // MARK: - Island

    private var islandSmall: some View {
        VStack(spacing: 0) {
            Capsule().fill(accent).frame(width: 3, height: 8)
            HStack(spacing: 11) {
                face(42)
                VStack(alignment: .leading, spacing: 1) {
                    line(content.line, 15)
                    if !under.isEmpty { Text(under).font(.system(size: 11)).opacity(0.7).lineLimit(1) }
                }
                .frame(width: 250, alignment: .leading)
                tail
            }
            .padding(.leading, 9).padding(.trailing, 12).frame(height: 60)
            .background(shell(30)).contentShape(Capsule()).onTapGesture { grow(true) }.solid()
        }
        .padding(.horizontal, 12).padding(.bottom, 14)
    }

    private var islandBig: some View {
        VStack(spacing: 0) {
            Capsule().fill(accent).frame(width: 3, height: 8)
            VStack(alignment: .leading, spacing: 11) {
                heading(46)
                said
                if content.state == .listening { waves(1).frame(maxWidth: .infinity) }
                progress
                buttons
                strip
                suggestions
                hint
            }
            .padding(14).frame(width: 344).background(shell(24)).solid()
        }
        .padding(.horizontal, 12).padding(.bottom, 16)
    }

    // MARK: - Orbit

    private func ring(_ size: CGFloat, mascot: CGFloat) -> some View {
        ZStack {
            Circle().fill(Self.ink)
            Circle().stroke(Color.white.opacity(0.15), lineWidth: 5)
            Circle().trim(from: 0, to: fill).stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.5), value: fill)
            if content.state == .working { Comet(color: .white) }
            face(mascot, ring: false)
        }
        .frame(width: size, height: size)
        .background(Ripples(color: accent, on: content.state == .listening, strength: level))
    }

    /// How full the ring is: your voice while listening, the stage while working.
    private var fill: CGFloat {
        switch content.state {
        case .listening: return max(0.06, min(1, level * 1.4))
        case .idle, .off: return 0
        default: return CGFloat((content.stage ?? 3) + 1) / 4
        }
    }

    private var orbitSmall: some View {
        VStack(spacing: 8) {
            ring(104, mascot: 74).solid()
            HStack(spacing: 9) {
                line(content.line, 14).frame(maxWidth: 240).fixedSize(horizontal: true, vertical: false)
                if active || content.state == .paused { stopper }
            }
            .padding(.leading, 14).padding(.trailing, active || content.state == .paused ? 6 : 14).padding(.vertical, active || content.state == .paused ? 5 : 8)
                .background(Capsule().fill(Self.ink)).overlay(Capsule().strokeBorder(Color.white.opacity(0.2))).solid()
        }
        .contentShape(Rectangle()).onTapGesture { grow(true) }
        .modifier(Draggable()).padding(22)
    }

    private var orbitBig: some View {
        ZStack {
            Circle().fill(Self.ink).overlay(Circle().strokeBorder(accent, lineWidth: 1.5)).shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            VStack(spacing: 6) {
                ring(84, mascot: 58)
                Text(content.title).font(.system(size: 15, weight: .heavy, design: .rounded)).lineLimit(1)
                Text(content.state == .listening && !content.said.isEmpty ? content.line : content.detail.isEmpty ? nextLine : content.detail)
                    .font(.system(size: 11)).opacity(0.8).lineLimit(3).truncationMode(content.showsEnd ? .head : .tail)
                    .multilineTextAlignment(.center).frame(width: 210, height: 42)
                // Its round shortcuts already cover the rest.
                buttons(content.buttons.filter { ![.window, .type, .talk, .myDay].contains($0.action) }).fixedSize()
                hint
            }
            .padding(.top, 4)
            satellite(-137, -78, "mic.fill", "Talk", .talk)
            satellite(137, -78, "sun.max.fill", "My day", .myDay)
            satellite(-137, 78, "macwindow", "Open window", .window)
            Button { grow(false) } label: { knob("arrow.down.right.and.arrow.up.left") }.buttonStyle(.plain).help("Smaller").accessibilityLabel("Smaller").offset(x: 137, y: 78)
        }
        .frame(width: 316, height: 316).solid().modifier(Draggable()).padding(20)
    }

    private func satellite(_ x: CGFloat, _ y: CGFloat, _ symbol: String, _ name: String, _ action: HUDContent.Action) -> some View {
        Button { act(action) } label: { knob(symbol) }.buttonStyle(.plain).help(name).accessibilityLabel(name).offset(x: x, y: y)
    }

    private func knob(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .bold)).frame(width: 44, height: 44)
            .background(Circle().fill(Self.ink)).overlay(Circle().strokeBorder(accent, lineWidth: 1.5)).contentShape(Circle())
    }

    // MARK: - Aura

    private func glow(_ width: CGFloat) -> some View {
        Glow(color: accent, on: active, strength: content.state == .listening ? level : 0.4).frame(width: width, height: 4)
    }

    private var auraSmall: some View {
        VStack(spacing: 0) {
            glow(430)
            HStack(spacing: 11) {
                face(34, ring: false)
                line(content.line, 15)
                    .frame(minWidth: 90, maxWidth: 300, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                tail
            }
            .padding(.leading, 12).padding(.trailing, 10).frame(height: 48)
            .background(BottomRounded(radius: 24).fill(Self.ink).shadow(color: .black.opacity(0.35), radius: 8, y: 4))
            .contentShape(Rectangle()).onTapGesture { grow(true) }.solid()
        }
        .padding(.horizontal, 24).padding(.bottom, 16)
    }

    private var auraBig: some View {
        VStack(spacing: 0) {
            glow(384)
            VStack(alignment: .leading, spacing: 11) {
                HStack { Text(content.title).font(.system(size: 14, weight: .heavy, design: .rounded)).lineLimit(1); Spacer(); corner }
                said
                HStack(alignment: .bottom, spacing: 9) {
                    face(36, ring: false)
                    Text(answer).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(Self.ink)
                        .lineLimit(5).truncationMode(content.showsEnd ? .head : .tail).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.white))
                    if content.state == .listening { waves(0.8) }
                    Spacer(minLength: 0)
                }
                progress
                suggestions
                strip
                HStack(spacing: 8) { hint; Spacer(minLength: 0); buttons.fixedSize() }
            }
            .padding(14).frame(width: 384)
            .background(BottomRounded(radius: 22).fill(Self.ink).shadow(color: .black.opacity(0.4), radius: 12, y: 6)).solid()
        }
        .padding(.horizontal, 24).padding(.bottom, 24)
    }

    /// The mascot's side of the chat.
    private var answer: String {
        switch content.state {
        case .idle: return "Ready when you are."
        case .listening: return content.said.isEmpty ? "Go ahead, I'm listening." : "I'm listening. Pause when you're done."
        default: return content.detail.isEmpty ? "On it." : content.detail
        }
    }

    // MARK: - Buddy

    private var buddySmall: some View {
        HStack(spacing: 4) {
            face(86, ring: false).background(Ripples(color: accent, on: content.state == .listening, strength: level))
            HStack(spacing: 8) {
                Text(content.line).font(.system(size: 15, weight: .bold, design: .rounded)).lineLimit(3)
                    .truncationMode(content.showsEnd ? .head : .tail).fixedSize(horizontal: false, vertical: true)
                if content.state == .working { Spinner(color: accent, track: .black.opacity(0.12)) }
                if active || content.state == .paused { stopper }
            }
            .foregroundStyle(Self.ink)
            .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: 270, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 18).fill(.white).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(accent, lineWidth: 2)))
        }
        .contentShape(Rectangle()).onTapGesture { grow(true) }.solid()
        .modifier(Draggable()).padding(16)
    }

    private func panel<Content: View>(_ edge: Color = .white.opacity(0.12), @ViewBuilder _ inside: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: inside).padding(13).frame(width: 326, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(Self.ink).shadow(color: .black.opacity(0.35), radius: 8, y: 4))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(edge, lineWidth: 1.5))
    }

    private var buddyBig: some View {
        VStack(spacing: 8) {
            panel(accent) {
                heading(46)
                said
                if content.state == .listening { waves(1).frame(maxWidth: .infinity) }
                progress
                buttons
                hint
            }
            if hasStrip { panel { strip } }
            if showsSuggestions { panel { suggestions } }
        }
        .solid()
        .modifier(Draggable()).padding(16)
    }

    // MARK: - Shared pieces

    private func face(_ size: CGFloat, ring: Bool = true) -> some View {
        // Drawn flat and enlarged, so a HUD that is always there stays cheap.
        MascotView(working: active, size: min(size, 58), mood: mood).scaleEffect(max(1, size / 58))
            .frame(width: size, height: size)
            .overlay { if ring { Circle().strokeBorder(accent, lineWidth: 1.5) } }
            .background(Ripples(color: accent, on: ring && content.state == .listening, strength: level))
            .accessibilityHidden(true)
    }

    private var mood: String {
        switch content.state {
        case .listening: return "listening"
        case .working: return "working"
        case .done, .speaking: return "happy"
        case .stopped, .failed: return "sad"
        default: return "idle"
        }
    }

    private func line(_ text: String, _ size: CGFloat) -> some View {
        Text(text).font(.system(size: size, weight: .bold, design: .rounded)).lineLimit(1)
            .truncationMode(content.showsEnd ? .head : .tail)
    }

    private var nextLine: String { facts.next.map { "Next: \($0)" + (facts.nextTime.map { ", \($0)" } ?? "") } ?? "" }
    private var under: String { content.state == .idle ? (hidden.contains(.next) ? "" : nextLine) : content.state == .working ? content.detail : "" }

    /// The small HUD's own button: one press stops, or starts listening again.
    private var tail: some View {
        HStack(spacing: 8) {
            if content.state == .listening { waves(0.65) }
            if content.state == .working { Spinner(color: accent, track: .white.opacity(0.18)) }
            stopper
        }
    }

    private var stopper: some View {
        let (symbol, name, action): (String, String, HUDContent.Action) = {
            switch content.state {
            case .off: return ("mic.fill", "Start listening", .start)
            case .idle: return ("stop.fill", "Turn the microphone off", .stop)
            case .listening: return ("xmark", "Cancel", .cancel)
            case .speaking: return ("speaker.slash.fill", "Stop talking", .hush)
            case .working, .paused: return ("stop.fill", "Stop", .stop)
            case .done, .stopped, .failed: return ("xmark", "Close", .dismiss)
            }
        }()
        return Button { act(action) } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                .frame(width: 28, height: 28).background(Circle().fill(style == .buddy ? Self.ink.opacity(0.1) : .white.opacity(0.14))).contentShape(Circle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name)
    }

    private func waves(_ scale: CGFloat) -> some View {
        WaveformBars(level: max(level, 0.05)).scaleEffect(scale).frame(width: 60 * scale, height: 30 * scale)
    }

    private func heading(_ size: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 12) {
            face(size)
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title).font(.system(size: 15, weight: .heavy, design: .rounded)).lineLimit(2)
                if !content.detail.isEmpty {
                    Text(content.detail).font(.system(size: 12)).opacity(0.78).lineLimit(4).truncationMode(content.showsEnd ? .head : .tail)
                }
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            corner
        }
    }

    private var corner: some View {
        HStack(spacing: 2) {
            small("macwindow", "Open the window") { act(.window) }
            small("chevron.up", "Smaller") { grow(false) }
        }
    }

    private func small(_ symbol: String, _ name: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).opacity(0.7).help(name).accessibilityLabel(name)
    }

    @ViewBuilder private var said: some View {
        if !hidden.contains(.said), !content.said.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                caption("You")
                Text(content.said).font(.system(size: 12)).lineLimit(3).truncationMode(.head).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 13).fill(.white.opacity(0.1)))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .modifier(Hideable(part: .said))
        }
    }

    @ViewBuilder private var progress: some View {
        if !hidden.contains(.progress), let stage = content.stage {
            HStack(spacing: 5) {
                ForEach(HUDContent.stages.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(index <= stage ? accent : .white.opacity(0.15)).frame(height: 5)
                            .overlay { if index == stage, content.state == .working { Shimmer().clipShape(Capsule()) } }
                        Text(HUDContent.stages[index]).font(.system(size: 10, weight: .bold)).opacity(index == stage ? 1 : 0.55)
                    }
                }
            }
            .modifier(Hideable(part: .progress))
        }
    }

    private var buttons: some View { buttons(content.buttons) }

    private func buttons(_ shown: [HUDContent.Button]) -> some View {
        HStack(spacing: 7) {
            ForEach(Array(shown.enumerated()), id: \.element.title) { index, button in
                Button { act(button.action) } label: { Label(button.title, systemImage: button.symbol) }.buttonStyle(PillButton(main: index == 0))
            }
        }
    }

    private var hasStrip: Bool {
        !hidden.contains(.next) && facts.next != nil || !hidden.contains(.care) && (facts.timerEnd != nil || facts.nudge != nil || facts.screen != nil)
    }

    @ViewBuilder private var strip: some View {
        if hasStrip {
            VStack(alignment: .leading, spacing: 8) {
                if !hidden.contains(.next), let next = facts.next {
                    HStack(spacing: 7) {
                        Image(systemName: "calendar").font(.system(size: 11, weight: .bold)).foregroundStyle(PanelStyle.orange)
                        Text(next).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(facts.nextTime ?? "Today").font(.system(size: 11, weight: .bold).monospacedDigit()).opacity(0.75)
                    }
                    .modifier(Hideable(part: .next))
                }
                if !hidden.contains(.care), facts.timerEnd != nil || facts.nudge != nil || facts.screen != nil {
                    HStack(alignment: .top, spacing: 14) {
                        if let end = facts.timerEnd {
                            VStack(alignment: .leading, spacing: 1) {
                                caption("Timer")
                                Text(timerInterval: Date()...max(end, Date()), countsDown: true).font(.system(size: 12, weight: .bold).monospacedDigit())
                            }
                        }
                        if let nudge = facts.nudge { fact(nudge, facts.nudgeIn ?? "") }
                        if let screen = facts.screen { fact("Screen today", screen) }
                    }
                    .modifier(Hideable(part: .care))
                }
            }
            .padding(.top, style == .buddy ? 0 : 9)
            .overlay(alignment: .top) { if style != .buddy { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) } }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.7).opacity(0.65).lineLimit(1)
    }
    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { caption(name); Text(value).font(.system(size: 12, weight: .bold).monospacedDigit()) }
    }

    private var showsSuggestions: Bool { !hidden.contains(.suggestions) && (content.state == .idle || content.state == .done) }

    @ViewBuilder private var suggestions: some View {
        if showsSuggestions {
            HStack(spacing: 6) {
                ForEach(["What can you do?", "Show my reminders"], id: \.self) { text in
                    Button { ListeningHUD.shared.ask(text) } label: {
                        Text(text).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 11).padding(.vertical, 7)
                            .background(Capsule().fill(.white.opacity(0.08))).overlay(Capsule().strokeBorder(.white.opacity(0.2))).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .modifier(Hideable(part: .suggestions))
        }
    }

    @ViewBuilder private var hint: some View {
        if !hidden.contains(.hint) {
            Text("Esc twice stops").font(.system(size: 10)).opacity(0.65).fixedSize().modifier(Hideable(part: .hint))
        }
    }

    private func shell(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Self.ink)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(accent, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.35), radius: 9, y: 4)
    }

    private func grow(_ big: Bool) { UserDefaults.standard.set(big, forKey: HUDPart.bigKey) }
}

/// Right-click a part of the big HUD to hide just that.
private struct Hideable: ViewModifier {
    let part: HUDPart
    func body(content: Content) -> some View { content.contentShape(Rectangle()).contextMenu { HUDMenu(part: part) } }
}

struct HUDMenu: View {
    var part: HUDPart?
    @AppStorage(HUDStyle.key) private var style = HUDStyle.aura.rawValue
    @AppStorage(HUDPart.bigKey) private var big = false
    @AppStorage(HUDPart.key) private var hidden = ""
    @AppStorage(BarMode.key) private var mode = BarMode.always.rawValue

    var body: some View {
        if let part {
            Button("Hide “\(part.title)”") { hidden = HUDPart.toggled(part, in: hidden) }
            Divider()
        }
        Button(big ? "Make it small" : "Make it big") { big.toggle() }
        Picker("Style", selection: $style) { ForEach(HUDStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
        Menu("Show in the big size") {
            ForEach(HUDPart.allCases, id: \.self) { part in
                Toggle(part.title, isOn: Binding(get: { !HUDPart.hidden(hidden).contains(part) }, set: { _ in hidden = HUDPart.toggled(part, in: hidden) }))
            }
        }
        if HUDStyle.from(style).movable { Button("Move back under the menu bar") { ListeningHUD.shared.moveBack() } }
        Divider()
        Button("Open window") { AgentWindowController.shared.show() }
        Button("Show only while busy") { mode = BarMode.auto.rawValue }.disabled(mode == BarMode.auto.rawValue)
        Button("Hide the HUD") { mode = BarMode.hidden.rawValue }
    }
}

// MARK: - Movement. Each stops when there is nothing to show, and for Reduce Motion.

private struct PillButton: ButtonStyle {
    var main = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11.5, weight: .bold, design: .rounded)).lineLimit(1).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(main ? AnyShapeStyle(PanelStyle.gradient) : AnyShapeStyle(Color.white.opacity(0.1))))
            .overlay(Capsule().strokeBorder(.white.opacity(main ? 0 : 0.22)))
            .scaleEffect(configuration.isPressed ? 0.95 : 1).contentShape(Capsule())
    }
}

private struct Ripples: View {
    let color: Color, on: Bool, strength: Double
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        if on {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: calm)) { now in
                let t = now.date.timeIntervalSinceReferenceDate / 1.6
                ZStack {
                    ForEach(0..<2, id: \.self) { ring in
                        let p = (t + Double(ring) / 2).truncatingRemainder(dividingBy: 1)
                        Circle().stroke(color.opacity((calm ? 0.5 : 1 - p) * 0.8), lineWidth: 2).scaleEffect(calm ? 1.1 : 1 + p * (0.22 + min(strength, 1) * 0.2))
                    }
                }
            }
        }
    }
}

private struct Glow: View {
    let color: Color, on: Bool, strength: Double
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !on || calm)) { now in
            let beat = on && !calm ? 0.5 + 0.5 * sin(now.date.timeIntervalSinceReferenceDate * 3.4) : 0.3
            Capsule().fill(color).shadow(color: color.opacity(on ? 0.95 : 0.4), radius: 5 + 6 * beat + 8 * min(strength, 1) * (on ? 1 : 0))
        }
    }
}

private struct Spinner: View {
    let color: Color, track: Color
    var body: some View { Circle().stroke(track, lineWidth: 2.5).overlay(Comet(color: color, width: 2.5)).frame(width: 16, height: 16) }
}

private struct Comet: View {
    let color: Color
    var width: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: calm)) { now in
            Circle().trim(from: 0, to: 0.22).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(now.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
        }
    }
}

private struct Shimmer: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        GeometryReader { space in
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: calm)) { now in
                let p = now.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                LinearGradient(colors: [.clear, .white.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 36).offset(x: calm ? 0 : -36 + (space.size.width + 36) * p)
            }
        }
    }
}

private struct BottomRounded: Shape {
    let radius: CGFloat
    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: radius)
        path.closeSubpath()
        return path
    }
}

/// Orbit and Buddy go where you drag them, and stay there.
private struct Draggable: ViewModifier {
    func body(content: Content) -> some View {
        content.simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { _ in ListeningHUD.shared.drag() }
            .onEnded { _ in ListeningHUD.shared.drop() })
    }
}
