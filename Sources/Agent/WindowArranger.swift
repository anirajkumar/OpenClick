import AppKit
import ApplicationServices

/// Carries out a WindowPlan: opens what was asked for and moves the front window into place.
@MainActor
enum WindowArranger {
    static func run(_ steps: [WindowPlan.Step], press: (ComputerAction) throws -> Void) async throws {
        if NSApp.isActive { NSApp.deactivate() }
        try await pause(300)
        for step in steps {
            try Task.checkCancellation()
            switch step.target {
            case .current:
                break
            case .newWindow:
                try await newBrowserWindow(url: nil, press: press)
            case .url(let url):
                try await newBrowserWindow(url: url, press: press)
            case .folder(let name):
                let home = FileManager.default.homeDirectoryForCurrentUser
                let url = name == "home" ? home
                    : name == "applications" ? URL(fileURLWithPath: "/Applications")
                    : home.appendingPathComponent(name.capitalized)
                NSWorkspace.shared.open(url)
                try await pause(600)
            case .app(let name):
                _ = try await SystemActionExecutor.perform(.openApp(name))
                try await pause(700)
            }
            if let slot = step.slot { try move(to: slot) }
            try await pause(150)
        }
    }

    private static func pause(_ milliseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }

    /// The browser in front, else your default browser; a new window so it can be placed on its own.
    private static func newBrowserWindow(url: URL?, press: (ComputerAction) throws -> Void) async throws {
        let known = ["com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac", "com.brave.Browser", "org.mozilla.firefox"]
        let front = NSWorkspace.shared.frontmostApplication
        let app: URL
        if let front, known.contains(front.bundleIdentifier ?? ""), let location = front.bundleURL {
            app = location
        } else if let fallback = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) {
            app = fallback
        } else {
            throw ArrangeError.noBrowser
        }
        let wasRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == app.path }
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        try await pause(wasRunning ? 350 : 1500)
        if wasRunning {
            try press(.key("cmd+n"))
            try await pause(450)
        }
        guard let url else { return }
        for action in [ComputerAction.key("cmd+l"), .type(url.absoluteString), .key("Return")] {
            try press(action)
            try await pause(120)
        }
    }

    private static func move(to slot: WindowPlan.Slot) throws {
        guard let app = NSWorkspace.shared.frontmostApplication, let screen = NSScreen.main,
              let primary = NSScreen.screens.first else { throw ArrangeError.noWindow }
        var value: CFTypeRef?
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let window = value, CFGetTypeID(window) == AXUIElementGetTypeID() else { throw ArrangeError.noWindow }
        // Accessibility measures from the top left of the main display; AppKit from the bottom left.
        let visible = screen.visibleFrame
        let area = CGRect(x: visible.minX, y: primary.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
        var frame = slot.frame(in: area)
        guard let position = AXValueCreate(.cgPoint, &frame.origin), let size = AXValueCreate(.cgSize, &frame.size) else { return }
        let target = window as! AXUIElement
        // Position, size, position: macOS may clamp the first move while the window is still large.
        for (attribute, newValue) in [(kAXPositionAttribute, position), (kAXSizeAttribute, size), (kAXPositionAttribute, position)] {
            AXUIElementSetAttributeValue(target, attribute as CFString, newValue)
        }
    }

    enum ArrangeError: LocalizedError {
        case noBrowser, noWindow
        var errorDescription: String? {
            switch self {
            case .noBrowser: return "I couldn't find a web browser."
            case .noWindow: return "I couldn't find a window to move."
            }
        }
    }
}
