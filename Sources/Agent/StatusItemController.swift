import AppKit
import SwiftUI

/// Hosting view that never steals clicks from the status-bar button beneath it.
private final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The menu-bar icon: the animated mascot. Click toggles the window; right-click shows a menu.
@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()
    private var item: NSStatusItem?

    /// Screen frame of the icon, used to anchor the status bulb beneath it.
    var iconFrame: NSRect? { item?.button?.window?.frame }

    func start() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: 34)
        guard let button = item.button else { return }
        let host = PassthroughHostingView(rootView: StatusIconView())
        host.frame = NSRect(x: 0, y: 0, width: 34, height: 22)
        button.addSubview(host)
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        self.item = item
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            let show = NSMenuItem(title: "Show OpenClick", action: #selector(showWindow), keyEquivalent: "")
            show.target = self
            menu.addItem(show)
            if !VoiceCommandController.shared.handsFreeActive {
                let start = NSMenuItem(title: "Start listening", action: #selector(startListening), keyEquivalent: "")
                start.target = self
                menu.addItem(start)
            }
            if isActive {
                let stop = NSMenuItem(title: "Stop listening", action: #selector(goQuiet), keyEquivalent: "")
                stop.target = self
                menu.addItem(stop)
            }
            if VoiceCommandController.shared.micOpen {
                let off = NSMenuItem(title: "Turn microphone off", action: #selector(stopAll), keyEquivalent: "")
                off.target = self
                menu.addItem(off)
            }
            let float = NSMenuItem(title: "Floating mascot", action: #selector(toggleFloating), keyEquivalent: "")
            float.target = self
            float.state = FloatingMascot.shared.enabled ? .on : .off
            menu.addItem(float)
            let bar = NSMenuItem(title: "HUD", action: nil, keyEquivalent: "")
            let choices = NSMenu()
            for mode in BarMode.allCases {
                let choice = NSMenuItem(title: mode.title, action: #selector(setBar), keyEquivalent: "")
                choice.target = self
                choice.representedObject = mode.rawValue
                choice.state = BarMode.current == mode ? .on : .off
                choices.addItem(choice)
            }
            choices.addItem(.separator())
            for style in HUDStyle.allCases {
                let choice = NSMenuItem(title: style.title, action: #selector(setStyle), keyEquivalent: "")
                choice.target = self
                choice.representedObject = style.rawValue
                choice.state = HUDStyle.from(UserDefaults.standard.string(forKey: HUDStyle.key)) == style ? .on : .off
                choices.addItem(choice)
            }
            choices.addItem(.separator())
            let big = NSMenuItem(title: "Big", action: #selector(toggleBig), keyEquivalent: "")
            big.target = self
            big.state = UserDefaults.standard.bool(forKey: HUDPart.bigKey) ? .on : .off
            choices.addItem(big)
            bar.submenu = choices
            menu.addItem(bar)
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit OpenClick", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item?.menu = menu
            item?.button?.performClick(nil)
            item?.menu = nil
        } else {
            // The icon always opens / tucks away the window; listening is toggled on the top bar.
            AgentWindowController.shared.toggle()
        }
    }

    private var isActive: Bool {
        VoiceCommandController.shared.micOpen || AgentWindowController.shared.agent.isRunning
    }

    @objc private func startListening() { VoiceCommandController.shared.resume() }
    @objc private func goQuiet() { AgentWindowController.shared.hush() }
    @objc private func stopAll() { AgentWindowController.shared.stopEverything() }

    @objc private func toggleFloating() { FloatingMascot.shared.setEnabled(!FloatingMascot.shared.enabled) }
    @objc private func setBar(_ choice: NSMenuItem) {
        UserDefaults.standard.set(choice.representedObject as? String, forKey: BarMode.key)
        ListeningHUD.shared.refresh()
    }
    @objc private func setStyle(_ choice: NSMenuItem) { UserDefaults.standard.set(choice.representedObject as? String, forKey: HUDStyle.key) }
    @objc private func toggleBig() { UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: HUDPart.bigKey), forKey: HUDPart.bigKey) }
    @objc private func showWindow() { AgentWindowController.shared.show() }
}

private struct StatusIconView: View {
    @ObservedObject var voice = VoiceCommandController.shared
    @ObservedObject var agent = AgentWindowController.shared.agent

    var body: some View {
        // Grey and still while it only waits for the wake word; colour and jumping once it has it.
        let excited = voice.awake || voice.listening || voice.muted || agent.isRunning
        MascotView(working: excited, size: 13)
            .grayscale(excited ? 0 : 1)
            .opacity(excited ? 1 : 0.8)
            .frame(width: 34, height: 22)
    }
}
