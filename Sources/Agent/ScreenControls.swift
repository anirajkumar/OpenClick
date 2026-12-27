import AppKit
import ApplicationServices

/// The front window's buttons, links and fields with their positions, read through Accessibility,
/// so the model can click accurately without searching the screenshot. Names only, never field values.
enum ScreenControls {
    private static let roles: Set<String> = ["AXButton", "AXLink", "AXTextField", "AXTextArea", "AXCheckBox",
                                             "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXTab"]

    static func summary(scaling: ScreenScaling) -> String {
        if PrivateApps.isInFront { return "" }
        let lines = Array(find(budget: 0.15).lazy.compactMap { line($0, scaling: scaling) }.prefix(60))
        return lines.isEmpty ? "" : "Controls in the front window (name and x,y to click):\n" + lines.joined(separator: "\n")
    }

    /// Presses the named control. False when it isn't there, is ambiguous or looks consequential.
    static func press(_ wanted: String) -> Bool {
        guard Safety.controlAllowed else { return false }
        let controls = find(budget: 0.4)
        guard let index = ClickCommand.pick(wanted, from: controls.map(\.name)) else { return false }
        return AXUIElementPerformAction(controls[index].element, kAXPressAction as CFString) == .success
    }

    /// The names of everything that can be pressed in the front window.
    static func names() -> [String] { find(budget: 0.25).map(\.name) }

    private typealias Control = (element: AXUIElement, role: String, name: String)

    /// Named controls of the front window. Speed first: a hard time and size budget, whatever it holds.
    private static func find(budget: TimeInterval) -> [Control] {
        guard let app = NSWorkspace.shared.frontmostApplication else { return [] }
        // macOS answers for our own windows on this very thread, and drawing them off the main one crashes.
        guard Thread.isMainThread || app.processIdentifier != getpid() else { return [] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.05)
        guard let window: AXUIElement = attribute(root, kAXFocusedWindowAttribute) else { return [] }

        let deadline = Date().addingTimeInterval(budget)
        var queue = [window], index = 0, controls: [Control] = []
        while index < queue.count, index < 1500, Date() < deadline {
            let element = queue[index]
            index += 1
            AXUIElementSetMessagingTimeout(element, 0.05)
            if let role: String = attribute(element, kAXRoleAttribute), roles.contains(role),
               let name = [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue"]
                   .lazy.compactMap({ attribute(element, $0) as String? }).first(where: { !$0.isEmpty }) {
                controls.append((element, role, name))
            }
            if let children: [AXUIElement] = attribute(element, kAXChildrenAttribute) { queue += children }
        }
        return controls
    }

    private static func line(_ control: Control, scaling: ScreenScaling) -> String? {
        guard let positionValue: AXValue = attribute(control.element, kAXPositionAttribute),
              let sizeValue: AXValue = attribute(control.element, kAXSizeAttribute) else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(positionValue, .cgPoint, &position)
        AXValueGetValue(sizeValue, .cgSize, &size)
        let center = CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
        return ControlLine.make(role: control.role, name: control.name, center: center, scaling: scaling)
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
