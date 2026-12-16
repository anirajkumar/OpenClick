import AVFoundation
import Combine
import Speech
import SwiftUI

/// The first-run guide: one idea per screen, nothing asked for before it is explained.
struct SetupView: View {
    static let doneKey = "OpenClickSetupDone"

    @Binding var apiKey: String
    @Binding var connected: Bool
    var finish: () -> Void
    @State var step = 0
    @State private var allowed: [Bool] = [false, false, false, false]
    @ObservedObject private var voice = VoiceCommandController.shared
    @AppStorage(Speaker.enabledKey) private var speakReplies = true
    @AppStorage(FloatingMascot.enabledKey) private var floating = false

    private static let names = ["Your AI", "Privacy", "Permissions", "Voice", "Ready"]
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @AppStorage(AIProvider.defaultsKey) private var chosen = AIProvider.claude.rawValue
    private var provider: AIProvider { AIProvider(rawValue: chosen) ?? .claude }
    private var key: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            if step == 0 {
                welcome
            } else {
                progress
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { page }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 26).padding(.bottom, 12)
                }
                footer
            }
        }
        .animation(.easeInOut(duration: 0.2), value: step)
        .onReceive(tick) { _ in refresh() }
        .onAppear { refresh() }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Spacer()
            MascotView(size: 130)
            Text("OpenClick").font(.system(size: 40, weight: .heavy, design: .rounded))
            Text("Say what you want done.\nOpenClick does the clicking.")
                .font(.system(size: 17, design: .rounded)).multilineTextAlignment(.center)
            primary("Get started") { step = 1 }.padding(.top, 10)
            Spacer()
            note("Five short steps. Change anything later in Settings.")
            Button("Skip setup", action: finish).buttonStyle(.link).font(.caption)
        }
        .padding(24)
    }

    private var progress: some View {
        HStack(spacing: 5) {
            ForEach(1...Self.names.count, id: \.self) { i in
                Capsule()
                    .fill(i <= step ? AnyShapeStyle(PanelStyle.gradient) : AnyShapeStyle(Color.white.opacity(0.18)))
                    .frame(width: i == step ? 26 : 12, height: 5)
            }
            Text("\(step) of \(Self.names.count) · \(Self.names[step - 1])")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 6)
            Spacer()
        }
        .padding(.horizontal, 26).padding(.vertical, 12)
    }

    @ViewBuilder private var page: some View {
        switch step {
        case 1:
            art("sparkles")
            title("Choose your AI", "It plans each step on your screen.")
            ProviderFields(apiKey: $apiKey)
            note("Simple commands like “open Notes” work without a key.")
        case 2:
            art("arrow.up.forward.app")
            title("What is sent, and to whom", "So there are no surprises.")
            fact("display", provider == .ollama ? "Your screen stays on your Mac" : "Your screen goes to \(provider == .custom ? "your service" : provider.title)",
                 "Screenshots and your request, only while it works on a task.")
            fact("ear", "“Hey Click” stays on your Mac", "English speech is recognised on device.")
            fact("globe", "Other languages and cloud voices", "Only if you choose them: Cartesia or ElevenLabs get that audio or text.")
            fact("iphone", "Phone remote is your choice", "Off until you switch it on in Settings.")
        case 3:
            art("lock.open")
            title("Let it see, hear and act", "Allow what you want. You can do the rest later.")
            permission(0, "hand.tap", "Accessibility", "Click and type for you.")
            permission(1, "rectangle.dashed.badge.record", "Screen Recording", "See where to click. Takes effect after reopening.")
            permission(2, "mic", "Microphone", "Hear your commands.")
            permission(3, "waveform", "Speech Recognition", "Turn speech into text.")
        case 4:
            art("waveform.and.mic")
            title("Talk to it", "Three ways, in any app.")
            fact("option", "Hold Right ⌥ to command", "Say it, let go, done.")
            fact("command", "Hold Right ⌘ to dictate", "Your words are typed where the cursor is.")
            ToggleTile(icon: "ear", title: "Hands-free", subtitle: "Say “Hey Click”", isOn: $voice.handsFree)
            ToggleTile(icon: "speaker.wave.2.fill", title: "Spoken replies", subtitle: "Read answers aloud", isOn: $speakReplies)
            Button("Play a test reply") { Speaker.shared.say("Hi, I'm Clicky. Ready when you are.", force: true) }
        default:
            MascotView(size: 90, mood: "happy").frame(maxWidth: .infinity)
            title("You're ready", "Try “open three new tabs” or “what can you do?”")
            fact("escape", "Stop any time", "Press Esc, or just take the mouse.")
            fact("iphone", "Your iPhone as a remote", "Settings → Phone remote.")
            ToggleTile(icon: "face.smiling", title: "Floating mascot", subtitle: "Tap it to speak",
                       isOn: Binding(get: { floating }, set: { FloatingMascot.shared.setEnabled($0) }))
        }
    }

    private var missingKey: Bool { provider.needsKey && key.isEmpty }

    private var footer: some View {
        HStack {
            Button { step -= 1 } label: { Label("Back", systemImage: "chevron.left") }.buttonStyle(.plain)
            Spacer()
            if step == 1 && missingKey { Button("Skip") { step += 1 }.buttonStyle(.plain).foregroundStyle(.secondary) }
            if step == 3 { note("\(allowed.filter { $0 }.count) of \(allowed.count) allowed") }
            primary(step == 2 ? "I understand" : step == Self.names.count ? "Done" : "Continue", action: next)
                .disabled(step == 1 && missingKey)
                .opacity(step == 1 && missingKey ? 0.4 : 1)
        }
        .padding(.horizontal, 26).padding(.vertical, 14)
    }

    private func next() {
        if step == 1 {
            AppSettingsStorage.save(key, account: ComputerUseAgent.apiKeyAccount)
            connected = true
        }
        if step == Self.names.count { finish() } else { step += 1 }
    }

    private func refresh() {
        allowed = [AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(),
                   AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                   SFSpeechRecognizer.authorizationStatus() == .authorized]
    }

    /// Asks macOS; if it was already refused (no prompt appears), the settings page is one click away.
    private func ask(_ index: Int) {
        // The window normally floats; step down so the system's prompt and settings aren't hidden behind it.
        NSApp.keyWindow?.level = .normal
        switch index {
        case 0: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case 1: if !CGRequestScreenCaptureAccess() { PermissionLinks.openPrivacyAndSecurity() }
        case 2:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in }
            } else { PermissionLinks.openPrivacyAndSecurity() }
        default:
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                SFSpeechRecognizer.requestAuthorization { @Sendable _ in }
            } else { PermissionLinks.openPrivacyAndSecurity() }
        }
    }

    private func permission(_ index: Int, _ icon: String, _ name: String, _ why: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16)).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .semibold, design: .rounded))
                note(why)
            }
            Spacer(minLength: 0)
            if allowed[index] {
                Label("Allowed", systemImage: "checkmark.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.green)
            } else {
                Button("Allow") { ask(index) }
            }
        }
        .padding(12)
        .glassCard(radius: 14, highlight: allowed[index])
    }

    private func art(_ icon: String) -> some View {
        ZStack {
            ForEach(1...3, id: \.self) { i in
                Circle().stroke(Color.white.opacity(0.16 / Double(i)), lineWidth: 1).frame(width: CGFloat(50 + i * 26))
            }
            Image(systemName: icon).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(PanelStyle.gradient))
        }
        .frame(maxWidth: .infinity, minHeight: 130)
    }

    private func title(_ heading: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).font(.system(size: 24, weight: .bold, design: .rounded))
            Text(sub).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }

    private func fact(_ icon: String, _ name: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(PanelStyle.orange).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .semibold, design: .rounded))
                note(detail)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassCard(radius: 14)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func primary(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                .padding(.horizontal, 22).padding(.vertical, 9)
                .background(Capsule().fill(PanelStyle.gradient))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }
}
