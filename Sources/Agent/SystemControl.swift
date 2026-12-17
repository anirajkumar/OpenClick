import AppKit
import CoreWLAN

/// Carries out a `SystemCommand`. Returns what to say.
@MainActor
enum SystemControl {
    private static var pending: (action: SystemCommand.Power, asked: Date)?

    /// Any other command drops a waiting question, so a later "confirm" can't hit it.
    static func forget() { pending = nil }

    static var isWaiting: Bool {
        pending.map { Date().timeIntervalSince($0.asked) <= SystemCommand.confirmWindow } ?? false
    }

    static func cancel() -> String {
        pending = nil
        return "Okay, cancelled."
    }

    static func run(_ command: SystemCommand) -> String {
        if command != .confirm { pending = nil }
        switch command {
        case .power(let action):
            guard action.needsConfirmation else { return perform(action) }
            pending = (action, Date())
            return "Should I \(action.rawValue)? You have thirty seconds to answer."
        case .confirm:
            defer { pending = nil }
            guard let waiting = pending, Date().timeIntervalSince(waiting.asked) <= SystemCommand.confirmWindow else {
                return "There's nothing waiting to be confirmed."
            }
            return perform(waiting.action)
        case .wifi(let on):
            guard let interface = CWWiFiClient.shared().interface(), (try? interface.setPower(on)) != nil else {
                return "I couldn't change Wi-Fi."
            }
            return on ? "Wi-Fi is on." : "Wi-Fi is off."
        case .airDrop:
            let app = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
            return NSWorkspace.shared.open(app) ? "AirDrop is open. Choose who can see you there." : "I couldn't open AirDrop."
        case .bluetooth:
            let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!
            return NSWorkspace.shared.open(url) ? "Here are the Bluetooth settings." : "I couldn't open Bluetooth settings."
        }
    }

    private static func perform(_ action: SystemCommand.Power) -> String {
        if action == .sleep {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["sleepnow"]
            return (try? process.run()) != nil ? "Going to sleep." : "I couldn't put the Mac to sleep."
        }
        // The same as choosing it in the Apple menu: apps with unsaved work can still stop it.
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"System Events\" to \(action.rawValue)")?.executeAndReturnError(&error)
        return error == nil ? "Okay." : "I couldn't \(action.rawValue). Allow OpenClick to control System Events in Privacy & Security."
    }
}
