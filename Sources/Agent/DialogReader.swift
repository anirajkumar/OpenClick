import AppKit
import ApplicationServices

/// Finds a dialog that is waiting for an answer, so it can be read aloud and answered by voice.
/// Its text is only ever read out; a button is pressed only when you say its name. No AI.
@MainActor
enum DialogReader {
    private typealias Dialog = (app: String, text: [String], buttons: [(name: String, element: AXUIElement)])
    private static var waiting: (dialog: Dialog, asked: Date)?

    /// Reads the first dialog found. Nil when there is none.
    static func ask() -> String? {
        guard let dialog = find() else { return nil }
        waiting = (dialog, Date())
        let words = dialog.text.joined(separator: ". ").prefix(300)
        let choices = dialog.buttons.map(\.name).joined(separator: ", ")
        return "\(dialog.app) is asking: \(words). Your choices are: \(choices). Which one?"
    }

    /// Presses the named button of the dialog just read. Nil means these words weren't an answer.
    static func answer(_ said: String) -> String? {
        guard let (dialog, asked) = waiting else { return nil }
        waiting = nil
        guard Date().timeIntervalSince(asked) < 120,
              let index = DialogChoice.pick(said, from: dialog.buttons.map(\.name)) else { return nil }
        let button = dialog.buttons[index]
        return AXUIElementPerformAction(button.element, kAXPressAction as CFString) == .success
            ? "I chose \(button.name)." : "I couldn't press \(button.name)."
    }

    private static func find() -> Dialog? {
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.1)
            for window in value(root, kAXWindowsAttribute) as [AXUIElement]? ?? [] {
                let sheet = (value(window, kAXChildrenAttribute) as [AXUIElement]? ?? [])
                    .first { value($0, kAXRoleAttribute) as String? == "AXSheet" }
                let subrole: String? = value(window, kAXSubroleAttribute)
                guard let box = sheet ?? (subrole == "AXDialog" || subrole == "AXSystemDialog" ? window : nil) else { continue }
                var queue = [box], index = 0
                var dialog: Dialog = (app.localizedName ?? "An app", [], [])
                while index < queue.count, index < 200 {
                    let element = queue[index]
                    index += 1
                    let role: String? = value(element, kAXRoleAttribute)
                    if role == "AXStaticText", let text: String = value(element, kAXValueAttribute), !text.isEmpty {
                        dialog.text.append(text)
                    } else if role == "AXButton", let name: String = value(element, kAXTitleAttribute), !name.isEmpty {
                        dialog.buttons.append((name, element))
                    }
                    queue += value(element, kAXChildrenAttribute) as [AXUIElement]? ?? []
                }
                // Big dialog-style windows (settings, file pickers) are not questions.
                if !dialog.text.isEmpty, (1...5).contains(dialog.buttons.count) { return dialog }
            }
        }
        return nil
    }

    private static func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var out: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success else { return nil }
        return out as? T
    }
}
