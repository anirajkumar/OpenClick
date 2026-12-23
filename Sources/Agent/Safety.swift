import AppKit
import ApplicationServices
import SwiftUI

/// Asks before the agent sends, deletes, pays or types a password. No answer in time means no.
/// The same for commands in a terminal, payments, and web addresses that could carry something private.
/// It judges by what the control is called, so an unlabelled button isn't caught; the model is
/// also told to ask.
@MainActor
enum Safety {
    nonisolated static var controlAllowed: Bool { UserDefaults.standard.object(forKey: SafetyRules.driveKey) as? Bool ?? true }
    static var tolerance: CGFloat { SafetyRules.tolerance(UserDefaults.standard.string(forKey: SafetyRules.toleranceKey) ?? "") }
    private static var countdown: Int {
        let seconds = UserDefaults.standard.integer(forKey: SafetyRules.countdownKey)
        return seconds == 0 ? 10 : seconds
    }

    /// What needs a yes before this action, or nil when nothing does.
    static func question(for action: ComputerAction, scaling: ScreenScaling, task: String) -> String? {
        guard UserDefaults.standard.object(forKey: SafetyRules.askKey) as? Bool ?? true else { return nil }
        switch action {
        case .leftClick(let point), .doubleClick(let point), .tripleClick(let point), .middleClick(let point):
            let target = point.map { scaling.screenPoint(fromImage: $0) } ?? ComputerActionExecutor.currentCursorLocation()
            let name = label(at: target)
            return SafetyRules.isConsequential(label: name) ? "Click “\(name.prefix(60))”?" : nil
        case .drag(_, let to):
            return SafetyRules.isTrash(label(at: scaling.screenPoint(fromImage: to))) ? "Move this to the Trash?" : nil
        case .key(let key):
            let app = NSWorkspace.shared.frontmostApplication, name = app?.localizedName ?? ""
            let focus = focused(), field = focus.map(title) ?? ""
            if SafetyRules.isConsequential(key: key, app: name, field: field) {
                return SafetyRules.isTerminal(name, field: field) ? "Run this command in \(name)?" : "Press \(key) in \(name)?"
            }
            let enter = SafetyRules.isReturn(key)
            guard enter || key.lowercased() == "space" else { return nil }
            // On a button, Return and Space click it. In a dialog, Return clicks the highlighted one.
            if let focus, value(focus, kAXRoleAttribute) as String? == kAXButtonRole {
                return SafetyRules.isConsequential(label: field) ? "Click “\(field.prefix(60))”?" : nil
            }
            guard enter, let app else { return nil }
            let window: AXUIElement? = value(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute)
            if let button: AXUIElement = window.flatMap({ value($0, kAXDefaultButtonAttribute) }), case let name = title(button),
               SafetyRules.isConsequential(label: name) { return "Click “\(name.prefix(60))”?" }
            // Return in a payment form sends it. A search box on the same page doesn't.
            if let focus, FastCommandParser.isBrowser(bundleID: app.bundleIdentifier ?? ""), isInPage(focus),
               value(focus, kAXSubroleAttribute) as String? != kAXSearchFieldSubrole, value(focus, kAXRoleAttribute) as String? != kAXTextAreaRole,
               let pay = ScreenControls.names().first(where: SafetyRules.isPaying) { return "Submit this page? It has “\(pay.prefix(40))”." }
            return nil
        case .type(let text):
            let app = NSWorkspace.shared.frontmostApplication, name = app?.localizedName ?? ""
            let focus = focused(), field = focus.map(title) ?? ""
            if SafetyRules.isConsequential(typing: text, app: name, field: field) {
                return SafetyRules.isTerminal(name, field: field) ? "Run this command in \(name)?" : "Send this message in \(name)?"
            }
            if FastCommandParser.isBrowser(bundleID: app?.bundleIdentifier ?? ""), let url = SafetyRules.typedAddress(text),
               let asks = question(for: .openURL(url, app: nil), task: task) { return asks }
            return focus.flatMap { value($0, kAXSubroleAttribute) as String? } == kAXSecureTextFieldSubrole ? "Type into a password field?" : nil
        default:
            return nil
        }
    }

    /// A web address that carries information to a site you didn't name.
    static func question(for action: SystemAction, task: String) -> String? {
        guard UserDefaults.standard.object(forKey: SafetyRules.askKey) as? Bool ?? true,
              case .openURL(let url, _) = action, SafetyRules.mayLeak(url, task: task) else { return nil }
        return "Open \((url.host ?? "this site").prefix(60)) and pass information to it in the address?"
    }

    private static func focused() -> AXUIElement? { value(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute) }

    private static func title(_ element: AXUIElement) -> String {
        [kAXTitleAttribute, kAXDescriptionAttribute].lazy.compactMap { value(element, $0) as String? }.first { !$0.isEmpty } ?? ""
    }

    /// Inside a web page, not the browser's own address bar.
    private static func isInPage(_ element: AXUIElement) -> Bool {
        var current = element
        for _ in 0..<40 {
            if value(current, kAXRoleAttribute) as String? == "AXWebArea" { return true }
            guard let parent: AXUIElement = value(current, kAXParentAttribute) else { return false }
            current = parent
        }
        return false
    }

    private static func label(at point: CGPoint) -> String {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success,
              var element = found else { return "" }
        // The click often lands on the text or icon inside a button.
        var chain: [(role: String, names: [String])] = []
        for _ in 0..<6 {
            chain.append((value(element, kAXRoleAttribute) ?? "", [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
                .compactMap { value(element, $0) as String? }.filter { !$0.isEmpty && $0.count < 60 }))
            guard let parent: AXUIElement = value(element, kAXParentAttribute) else { break }
            element = parent
        }
        return SafetyRules.clickLabel(chain)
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

    private static weak var waiting: Choice?
    static var isAsking: Bool { waiting != nil }
    /// "No" may be said aloud. A yes has to be pressed, as a voice is not proof enough.
    static func decline() { waiting?.answer = false }

    /// Shows the card and waits. It never takes focus from the app being driven.
    /// `abandon` ends the wait early: you said something else instead.
    static func approve(_ question: String, abandon: () -> Bool = { false }) async -> Bool {
        let choice = Choice()
        choice.left = countdown
        waiting = choice
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "OpenClick"
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: Card(question: question, choice: choice))
        panel.center()
        panel.orderFrontRegardless()
        defer { panel.close(); waiting = nil }
        Speaker.shared.say(question)
        let end = Date().addingTimeInterval(TimeInterval(countdown))
        while choice.answer == nil, Date() < end, !Task.isCancelled, !abandon() {
            try? await Task.sleep(nanoseconds: 100_000_000)
            let left = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
            if left != choice.left { choice.left = left }
        }
        return choice.answer == true && !Task.isCancelled
    }
}
