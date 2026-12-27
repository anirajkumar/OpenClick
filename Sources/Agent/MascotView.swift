import SwiftUI

/// "Clicky": OpenClick's mascot, an orange with a leaf and a cursor-arrow antenna that bobs,
/// blinks, and looks around; when `working` it bounces and its eyes dart.
struct MascotView: View {
    static let use3DKey = "OpenClickMascot3D"

    var working: Bool = false
    var size: CGFloat = 96
    var mood: String = "idle"
    @AppStorage(MascotView.use3DKey) private var use3D = true

    var body: some View {
        // The tiny ones (top bar, menu bar) stay flat: cheaper, and their taps belong to the bar.
        if size < 60 {
            Mascot2DView(working: working, size: size, mood: mood, playful: false)
        } else if use3D {
            Mascot3DView(mood: mood == "idle" && working ? "working" : mood, points: size * 1.75)
                .frame(width: size * 1.75, height: size * 1.75)
                .accessibilityLabel("OpenClick mascot")
        } else {
            Mascot2DView(working: working, size: size, mood: mood, playful: true)
        }
    }
}

private struct Mascot2DView: View {
    var working: Bool
    var size: CGFloat
    var mood: String
    var playful: Bool
    @State private var tappedAt = 0.0
    @State private var noAt = 0.0
    @State private var probe = GazeProbe()
    @Environment(\.unseen) private var unseen

    var body: some View {
        mascot
            .background(GazeAnchor(probe: probe))
            .contentShape(Rectangle())
            .gesture(TapGesture().onEnded { tap() }, including: playful ? .all : .none)
    }

    /// One tap: a squeeze and jump. Two quick ones: "No no!".
    private func tap() {
        let now = Date.timeIntervalSinceReferenceDate
        if now - tappedAt < 0.45 {
            noAt = now
            Speaker.shared.sayNoNo()
        }
        tappedAt = now
    }

    private var mascot: some View {
        // Menu bar and top bar: every frame there is re-rendered off screen by AppKit, so stay
        // still when idle and animate slowly otherwise.
        let tiny = size < 30
        let still = tiny && !working && mood == "idle"
        return TimelineView(.animation(minimumInterval: tiny ? 0.1 : playful ? nil : working ? 1.0 / 24 : 1.0 / 12, paused: still || unseen)) { context in
            let t = still ? 1 : context.date.timeIntervalSinceReferenceDate
            let speed = working ? 6.0 : 2.0
            let bob = still ? 0 : sin(t * speed) * (working ? 5 : 3)
            let squish = 1 + sin(t * speed * 2) * (working ? 0.04 : 0.015)
            // Blink for ~0.15s every ~3.5s.
            let blink = (t.truncatingRemainder(dividingBy: 3.5)) < 0.15
            // Eyes follow the mouse; they dart about while working.
            let gaze = probe.direction()
            let look = working ? CGSize(width: cos(t * 4) * 3, height: sin(t * 5) * 2)
                : CGSize(width: gaze.x * size * 0.06, height: -gaze.y * size * 0.06)
            let poke = t - tappedAt, no = t - noAt < 2
            let jump = !no && poke < 0.6 ? sin(poke / 0.6 * .pi) * size * 0.22 : 0
            let wink = !no && (t.truncatingRemainder(dividingBy: 9)) < 0.5
            let wave = sin(t * (working ? 10 : 3)) * (working ? 14 : 6)

            ZStack {
                // Antenna cursor
                CursorShape()
                    .fill(Color.white)
                    .overlay(CursorShape().stroke(Color(red: 0.16, green: 0.12, blue: 0.1), lineWidth: 2))
                    .frame(width: size * 0.26, height: size * 0.32)
                    .rotationEffect(.degrees(-15 + wave), anchor: .bottomLeading)
                    .offset(x: size * 0.1, y: -size * 0.58)

                // Leaf
                Ellipse()
                    .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.78, blue: 0.3),
                                                  Color(red: 0.25, green: 0.58, blue: 0.2)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.3, height: size * 0.15)
                    .rotationEffect(.degrees(-28 - wave * 0.3), anchor: .trailing)
                    .offset(x: -size * 0.14, y: -size * 0.5)

                // Body
                RoundedRectangle(cornerRadius: size * 0.5, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.3),
                                                  Color(red: 0.93, green: 0.4, blue: 0.2)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: size, height: size * 0.94)
                    .scaleEffect(x: 1 / squish, y: squish, anchor: .bottom)

                // Cheeks
                HStack(spacing: size * 0.46) {
                    Circle().fill(Color.white.opacity(0.22)).frame(width: size * 0.14)
                    Circle().fill(Color.white.opacity(0.22)).frame(width: size * 0.14)
                }
                .offset(y: size * 0.12)

                // Eyes
                HStack(spacing: size * 0.2) {
                    eye(blink: blink, look: look)
                    eye(blink: blink || wink, look: look)
                }
                .offset(y: -size * 0.02)

                // Mouth
                MouthShape(open: working || mood == "happy")
                    .stroke(Color(red: 0.16, green: 0.12, blue: 0.1),
                            style: StrokeStyle(lineWidth: size * 0.035, lineCap: .round))
                    .frame(width: size * 0.2, height: size * 0.1)
                    .scaleEffect(y: mood == "sad" || no ? -1 : 1)
                    .offset(y: size * 0.2)

                if no {   // a white-gloved finger wagging
                    ZStack {
                        Capsule().fill(Color.white).frame(width: size * 0.09, height: size * 0.3).offset(x: size * 0.04, y: -size * 0.16)
                        Circle().fill(Color.white).frame(width: size * 0.24)
                        Capsule().fill(Color.white).frame(width: size * 0.16, height: size * 0.12).offset(y: size * 0.16)
                    }
                    .rotationEffect(.radians(sin(t * 13) * 0.4), anchor: .bottom)
                    .offset(x: -size * 0.55, y: size * 0.05)
                    Text("No no!")
                        .font(.system(size: size * 0.16, weight: .bold, design: .rounded))
                        .offset(y: size * 0.6)
                }
            }
            .frame(width: size * 1.3, height: size * 1.3)
            .rotationEffect(.radians(no ? sin(t * 13) * 0.08 : 0))
            .offset(y: bob - jump)
            .shadow(color: .black.opacity(tiny ? 0 : 0.18), radius: tiny ? 0 : 8, y: tiny ? 0 : 6)
        }
        .accessibilityLabel("OpenClick mascot")
    }

    private func eye(blink: Bool, look: CGSize) -> some View {
        ZStack {
            Ellipse().fill(Color.white)
                .frame(width: size * 0.2, height: blink ? size * 0.02 : size * 0.24)
            if !blink {
                Circle().fill(Color(red: 0.16, green: 0.12, blue: 0.1))
                    .frame(width: size * 0.1)
                    .offset(look)
            }
        }
    }
}

private struct CursorShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY * 0.85))
        p.addLine(to: CGPoint(x: r.maxX * 0.3, y: r.maxY * 0.65))
        p.addLine(to: CGPoint(x: r.maxX * 0.55, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX * 0.72, y: r.maxY * 0.9))
        p.addLine(to: CGPoint(x: r.maxX * 0.47, y: r.maxY * 0.56))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY * 0.52))
        p.closeSubpath()
        return p
    }
}

private struct MouthShape: Shape {
    var open: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY),
                       control: CGPoint(x: r.midX, y: open ? r.maxY * 2 : r.maxY * 1.4))
        return p
    }
}
