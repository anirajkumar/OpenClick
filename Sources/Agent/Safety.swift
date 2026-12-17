import AppKit
import ApplicationServices
import SwiftUI

/// Asks before the agent sends, deletes, pays or types a password. No answer in time means no.
/// It judges by what the control is called, so an unlabelled button isn't caught; the model is
/// also told to ask.
@MainActor
enum Safety {
    static var controlAllowed: Bool { UserDefaults.standard.object(forKey: SafetyRules.driveKey) as? Bool ?? true }
    static var tolerance: CGFloat { SafetyRules.tolerance(UserDefaults.standard.string(forKey: SafetyRules.toleranceKey) ?? "") }
    private static var countdown: Int {
        let seconds = UserDefaults.standard.integer(forKey: SafetyRules.countdownKey)
        return seconds == 0 ? 10 : seconds
    }

    /// What needs a yes before this action, or nil when nothing does.
    static func question(for action: ComputerAction, scaling: ScreenScaling) -> String? {
        guard UserDefaults.standard.object(forKey: SafetyRules.askKey) as? Bool ?? true else { return nil }
        switch action {
        case .leftClick(let point), .doubleClick(let point):
            let target = point.map { scaling.screenPoint(fromImage: $0) } ?? ComputerActionExecutor.currentCursorLocation()
            let name = label(at: target)
            return SafetyRules.isConsequential(label: name) ? "Click “\(name.prefix(60))”?" : nil
        case .key(let key):
            let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
            return SafetyRules.isConsequential(key: key, app: app) ? "Press \(key) in \(app)?" : nil
        case .type(let text):
            let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
            if SafetyRules.isConsequential(typing: text, app: app) { return "Send this message in \(app)?" }
            let focused: AXUIElement? = value(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)
            let subrole: String? = focused.flatMap { value($0, kAXSubroleAttribute) }
            return subrole == "AXSecureTextField" ? "Type into a password field?" : nil
        default:
            return nil
        }
    }

    private static func label(at point: CGPoint) -> String {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success,
              var element = found else { return "" }
        // The click often lands on the text or icon inside a button.
        for _ in 0..<3 {
            for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
                if let text: String = value(element, name), !text.isEmpty, text.count < 60 { return text }
            }
            guard let parent: AXUIElement = value(element, kAXParentAttribute) else { break }
            element = parent
        }
        return ""
    }

    private static func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var out: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success else { return nil }
        return out as? T
    }

    // MARK: - The card

    private final class Choice: ObservableObject {
        @Published var left = 0
        var answer: Bool?
    }

    private struct Card: View {
        let question: String
        @ObservedObject var choice: Choice

        var body: some View {
            VStack(spacing: 10) {
                Text(question).font(.system(size: 14, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                Text("Not done in \(choice.left) s unless you choose Now.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                HStack {
                    Button("Don’t") { choice.answer = false }
                    Button("Now") { choice.answer = true }.buttonStyle(.borderedProminent).tint(.orange)
                }
            }
            .padding(16).frame(width: 300)
        }
    }

    /// Shows the card and waits. It never takes focus from the app being driven.
    static func approve(_ question: String) async -> Bool {
        let choice = Choice()
        choice.left = countdown
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "OpenClick"
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: Card(question: question, choice: choice))
        panel.center()
        panel.orderFrontRegardless()
        defer { panel.close() }
        Speaker.shared.say(question)
        let end = Date().addingTimeInterval(TimeInterval(countdown))
        while choice.answer == nil, Date() < end, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
            let left = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
            if left != choice.left { choice.left = left }
        }
        return choice.answer == true && !Task.isCancelled
    }
}
