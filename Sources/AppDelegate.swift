import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // At login it starts tucked away in the menu bar, not on top of what you are doing.
        if LoginItem.openedThisLaunch, UserDefaults.standard.bool(forKey: SetupView.doneKey) {
            ListeningHUD.shared.docked = true
        } else {
            AgentWindowController.shared.show()
        }
        AgentWindowController.shared.startVoice()
    }

    /// Quitting right after a paste must not cost you your clipboard.
    func applicationWillTerminate(_ notification: Notification) { ClipboardPaste.restore() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AgentWindowController.shared.show()
        return true
    }
}
