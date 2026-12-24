import AppKit
import ServiceManagement
import SwiftUI

/// Opens OpenClick when you log in. macOS keeps the setting, so it always matches System Settings › Login Items.
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    /// Switched on here, but you turned it off (or have yet to allow it) in System Settings.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Nil when it worked, otherwise what to tell you.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch where !needsApproval {
            return "macOS didn't change it: \(error.localizedDescription)"
        } catch {}
        if on, needsApproval { SMAppService.openSystemSettingsLoginItems() }
        return nil
    }

    /// True when macOS opened the app at login, not you. Only known while the app is launching.
    static var openedThisLaunch: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}

struct LoginToggle: View {
    @State private var isOn = LoginItem.isOn
    @State private var problem: String?

    var body: some View {
        ToggleTile(icon: "power", title: "Open at login", subtitle: subtitle, isOn: Binding(get: { isOn }, set: {
            problem = LoginItem.set($0)
            isOn = LoginItem.isOn
        }))
        .help(problem ?? "Reminders and the phone remote work only while OpenClick is running")
        .onAppear { isOn = LoginItem.isOn }
        // Back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isOn = LoginItem.isOn }
    }

    private var subtitle: String {
        if let problem { return problem }
        if LoginItem.needsApproval { return "Allow it in System Settings › Login Items" }
        return "Starts quietly in the menu bar"
    }
}
