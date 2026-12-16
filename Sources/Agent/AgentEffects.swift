import SwiftUI

/// Slowly drifting colored blobs behind the whole window; speeds up while active.
struct AuroraBackground: View {
    var active: Bool

    var body: some View {
        // A slow drift behind a heavy blur: a few frames a second look the same and cost far less.
        TimelineView(.animation(minimumInterval: active ? 1.0 / 30 : 1.0 / 10)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate * (active ? 0.9 : 0.3)
            ZStack {
                Color(red: 0.08, green: 0.07, blue: 0.13)
                blob(Color(red: 1.0, green: 0.5, blue: 0.2), x: sin(t) * 140 - 80, y: cos(t * 0.8) * 90 - 120, r: 220)
                blob(Color(red: 0.45, green: 0.3, blue: 0.95), x: cos(t * 0.7) * 160 + 100, y: sin(t * 0.9) * 110 + 60, r: 260)
                blob(Color(red: 0.2, green: 0.75, blue: 0.6), x: sin(t * 1.1) * 120, y: cos(t * 0.6) * 140 + 160, r: 200)
            }
            .blur(radius: 70)
            .opacity(0.55)
            .clipped()
        }
        .ignoresSafeArea()
    }

    private func blob(_ color: Color, x: Double, y: Double, r: CGFloat) -> some View {
        Circle().fill(color).frame(width: r, height: r).offset(x: x, y: y)
    }
}

/// Pulsing rings behind the mascot while listening or working.
struct PulseRings: View {
    var active: Bool
    var color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t * 0.8 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(color.opacity(active ? (1 - phase) * 0.5 : 0), lineWidth: 2)
                        .scaleEffect(0.6 + phase * 0.9)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Bouncing equalizer bars shown while the mic is open.
struct WaveformBars: View {
    /// Mic level 0...1: bars stay flat when it's quiet and jump when you speak.
    var level: Double

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<9, id: \.self) { i in
                    let wobble = 0.55 + 0.45 * abs(sin(t * 9 + Double(i) * 0.8))
                    let h = 4 + level * 26 * wobble
                    Capsule()
                        .fill(LinearGradient(colors: [.orange, .pink], startPoint: .bottom, endPoint: .top))
                        .frame(width: 4, height: h)
                }
            }
            .frame(height: 30)
            .animation(.easeOut(duration: 0.08), value: level)
        }
    }
}

/// Status chip with a pulsing dot.
struct StatusPill: View {
    var text: String
    var color: Color
    var pulsing: Bool

    var body: some View {
        HStack(spacing: 6) {
            TimelineView(.animation) { ctx in
                let s = pulsing ? 1 + 0.4 * sin(ctx.date.timeIntervalSinceReferenceDate * 6) : 1
                Circle().fill(color).frame(width: 8, height: 8).scaleEffect(s)
            }
            Text(text).font(.caption).lineLimit(2)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.18)))
        .animation(.easeInOut(duration: 0.25), value: text)
    }
}
