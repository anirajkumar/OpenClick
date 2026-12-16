import AppKit
import SwiftUI

/// Brand colors shared by the panel pieces.
enum PanelStyle {
    static let orange = Color(red: 1.0, green: 0.55, blue: 0.2)
    static let pink = Color(red: 1.0, green: 0.35, blue: 0.5)
    static let gradient = LinearGradient(colors: [orange, pink], startPoint: .topLeading, endPoint: .bottomTrailing)
    /// How solid the window is: 0 = pure frosted glass, 1 = not see-through at all.
    static let tintOpacity = 0.55
}

/// Real behind-window blur, so the desktop shows softly through.
struct FrostedGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct PanelBackground: View {
    var active: Bool
    var body: some View {
        ZStack {
            FrostedGlass()
            AuroraBackground(active: active).opacity(PanelStyle.tintOpacity)
        }
        .ignoresSafeArea()
    }
}

/// A rounded glass surface with a hairline edge.
struct GlassCard: ViewModifier {
    var radius: CGFloat = 16
    var highlight: Bool = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(0.07)))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(highlight ? AnyShapeStyle(PanelStyle.gradient) : AnyShapeStyle(Color.white.opacity(0.12)),
                            lineWidth: highlight ? 1.5 : 1)
            )
    }
}

extension View {
    func glassCard(radius: CGFloat = 16, highlight: Bool = false) -> some View {
        modifier(GlassCard(radius: radius, highlight: highlight))
    }
}

/// An on/off setting as a tappable tile.
struct ToggleTile: View {
    var icon: String
    var title: String
    var subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isOn ? AnyShapeStyle(PanelStyle.gradient) : AnyShapeStyle(Color.white.opacity(0.1))))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold, design: .rounded))
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .contentShape(Rectangle())
            .glassCard(radius: 14, highlight: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// One entry of the activity feed, with an icon that says what kind of line it is.
struct ActivityRow: View {
    var line: String

    private var parts: (icon: String, color: Color, text: String) {
        func strip(_ prefix: String) -> String { String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
        if line.hasPrefix("Task:") { return ("person.fill", PanelStyle.orange, strip("Task:")) }
        if line.hasPrefix("Claude:") { return ("sparkles", PanelStyle.pink, strip("Claude:")) }
        if line.hasPrefix("Step") { return ("cursorarrow.rays", .blue, line) }
        if line.hasPrefix("Done") { return ("checkmark", .green, line) }
        if line.hasPrefix("Error") { return ("exclamationmark.triangle.fill", .red, line) }
        return ("info", .gray, line)
    }

    var body: some View {
        let p = parts
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: p.icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(p.color)
                .frame(width: 18, height: 18)
                .background(Circle().fill(p.color.opacity(0.18)))
            Text(p.text)
                .font(.system(size: 12, design: .rounded))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
