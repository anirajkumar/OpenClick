import AppKit
import AVFoundation
import IOKit.ps
import LocalAuthentication
import SwiftUI
import Vision

/// Guard mode: watches through the camera while you're away, covers the screen, greets or stays
/// silent, and messages you a photo. Faces are detected on this Mac; only your alerts leave it.
@MainActor
final class GuardControl: ObservableObject {
    static let shared = GuardControl()
    static let alertKey = "OpenClickGuardAlertTo"
    private static let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenClick Guard", isDirectory: true)

    /// True from "guard my laptop" until you unlock: the app obeys nothing else meanwhile.
    @Published private(set) var armed = false
    @Published private(set) var silent = false
    @Published private(set) var line = ""
    @Published private(set) var countdown = 0
    @Published private(set) var caught = 0
    private var badge: NSPanel?

    private var watching = false
    private var camera: GuardCamera?
    private var windows: [NSWindow] = []
    private var events: Any?
    private var timer: Timer?
    private var starting: Task<Void, Never>?
    private var touching: Task<Void, Never>?
    private var alerting: Task<Void, Never>?
    private var activity: NSObjectProtocol?
    private var watchdog: Process?
    private var screens: NSObjectProtocol?
    private var presence = Presence()
    private var pointerTravel: CGFloat = 0
    private var lastAlert = Date.distantPast
    private var lastTouch = Date.distantPast
    private var lastCancel = Date.distantPast
    private var quietUntil = Date.distantPast
    private var onPower = false
    private var wasAway = false
    private var lastPrompt = Date.distantPast
    private var wasHandsFree = false
    private var unlocking = false
    private var visitors = 0, touches = 0, sent = 0, failed = 0
    private var messages: [String] = []
    private var held: [() -> Void] = []

    private var owner: String { GuardText.firstName(NSFullUserName()) }
    private var alertTo: String? { GuardText.address(UserDefaults.standard.string(forKey: Self.alertKey) ?? "") }

    /// Reminders and the like are private: they wait until you're back.
    func hold(_ announce: @escaping () -> Void) { held.append(announce) }

    func start(silent: Bool) {
        guard !armed else { return }
        armed = true
        self.silent = silent
        visitors = 0; touches = 0; caught = 0; sent = 0; failed = 0; messages = []
        starting = Task {
            let camera = GuardCamera()
            guard await AVCaptureDevice.requestAccess(for: .video), camera.prepare() else {
                armed = false
                say("I can't use the camera, so I'm not guarding. Allow it in Privacy and Security.")
                return
            }
            let note = alertTo == nil ? " There's no number for alerts yet, so I'll only keep photos." : ""
            say("\(silent ? "Silent guard" : "Guard mode") starts in ten seconds.\(note)")
            showCountdown()
            for left in stride(from: 10, to: 0, by: -1) {
                countdown = left
                NSSound(named: left > 3 ? "Tink" : "Ping")?.play()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
            }
            badge?.close(); badge = nil
            arm(camera)
        }
    }

    /// A big number in the middle of the screen that doesn't get in your way.
    private func showCountdown() {
        let screen = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let panel = NSPanel(contentRect: NSRect(x: screen.midX - 130, y: screen.midY - 130, width: 260, height: 260),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: GuardCountdown(control: self))
        panel.orderFrontRegardless()
        badge = panel
    }

    private func arm(_ camera: GuardCamera) {
        self.camera = camera
        camera.start()
        watching = true
        DayAheadControl.shared.close()   // private
        presence = Presence()
        wasAway = false
        lastPrompt = .distantPast
        pointerTravel = 0
        lastAlert = .distantPast
        lastCancel = .distantPast
        quietUntil = .distantPast
        onPower = Self.isOnPower()
        line = GuardText.greeting(owner: owner)
        GuardPhotos.clearOld(in: Self.folder)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Guard mode")
        cover()
        // A display plugged in later must be covered too.
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // Hiding the Dock can report a change too.
                guard let self, Set(self.windows.map { NSStringFromRect($0.frame) }) != Set(NSScreen.screens.map { NSStringFromRect($0.frame) }) else { return }
                self.cover()
            }
        }
        startWatchdog()
        // The mic stays on so "Hey Click, I'm back" works; your own setting returns afterwards.
        wasHandsFree = VoiceCommandController.shared.handsFree
        listen()
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved]
        events = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.input(event) }
            // Keys go no further: ⌘Q must not end the guard.
            return event.type == .keyDown ? nil : event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func startWatchdog() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", GuardWatchdog.script, "sh", "\(getpid())", alertTo ?? "", Self.folder.path, Self.messageScript,
                             "OpenClick: Guard mode was closed without unlocking."]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil { watchdog = process }
    }

    private func cover() {
        let old = windows
        windows = []
        defer { old.forEach { $0.close() } }   // only after the new ones are up
        for screen in NSScreen.screens {
            let window = CoverWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = unlocking ? .floating : .screenSaver
            window.isReleasedWhenClosed = false
            window.backgroundColor = .black
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.contentView = NSHostingView(rootView: GuardCover(control: self))
            window.setFrame(screen.frame, display: true)
            window.makeKeyAndOrderFront(nil)
            windows.append(window)
        }
        NSApp.activate(ignoringOtherApps: true)
        // Force Quit stays available, so a fault here can never lock you out of your own Mac.
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching]
    }

    private func input(_ event: NSEvent) {
        guard !unlocking, Date() > quietUntil else { return }
        if event.type == .mouseMoved {
            pointerTravel += abs(event.deltaX) + abs(event.deltaY)
            guard pointerTravel > 400 else { return }
        }
        pointerTravel = 0
        // A moment's grace: reaching for "unlock" is not an intruder.
        guard touching == nil else { return }
        touching = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            touching = nil
            touched()
        }
    }

    private func tick() {
        guard watching else { return }
        let power = Self.isOnPower()
        if onPower && !power { touched() }   // also while the password box is open
        onPower = power
        guard !unlocking else { return }
        listen()
        if let camera, camera.hasLooked, !camera.seesFace { wasAway = true }
        // Every second, not only for a "new" visitor: you may sit down as soon as they get up.
        if recognisesOwner { welcomeOwner(); return }
        guard let camera, presence.look(face: camera.seesFace) else { return }
        Task {
            // A moment to be recognised before being treated as a stranger.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard watching, !unlocking else { return }
            if recognisesOwner { welcomeOwner(); return }
            visitors += 1
            AppLog.write("did", "Guard visitor; face score \(camera.lastMatch)")
            if silent {
                report("Someone is at your Mac.")
            } else {
                say(GuardText.greeting(owner: owner))
                listenAfterSpeaking()
            }
        }
    }

    /// You, back after stepping out of view (not still sitting there from the countdown).
    private var recognisesOwner: Bool {
        wasAway && camera?.isOwner == true && Date().timeIntervalSince(lastPrompt) > 60
    }

    private func welcomeOwner() {
        lastPrompt = Date()
        // Alerts stay queued until you actually unlock: recognising a face proves nothing.
        AppLog.write("did", "Guard recognised the owner")
        unlock()
        if !silent { say("Welcome back, \(owner). Touch the sensor to unlock.") }
    }

    private func listen() {
        let voice = VoiceCommandController.shared
        if !voice.handsFree || voice.sleeping { voice.resume() }
    }

    private func touched() {
        guard Date().timeIntervalSince(lastTouch) > 20 else { return }
        if recognisesOwner { welcomeOwner(); return }
        lastTouch = Date()
        touches += 1
        caught = touches
        if !silent { say(GuardText.warning(alerting: alertTo != nil)) }
        report("Someone touched your Mac.")
    }

    /// Takes the photo now; sends it after a moment, so unlocking it yourself sends nothing.
    private func report(_ text: String) {
        let photo = camera?.save(in: Self.folder)
        guard alerting == nil, Date().timeIntervalSince(lastAlert) > 60 else { return }
        alerting = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            lastAlert = Date()
            alerting = nil
            alert(text, photo: photo)
        }
    }

    private func alert(_ text: String, photo: URL?) {
        guard let alertTo else { return }
        Self.send(text, photo: photo, to: alertTo) { [weak self] problem in
            if problem == nil { self?.sent += 1 } else { self?.failed += 1 }
        }
    }

    private func listenAfterSpeaking() {
        Task {
            while Speaker.shared.isSpeaking { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard watching, !silent, !unlocking, !VoiceCommandController.shared.listening else { return }
            VoiceCommandController.shared.tapToTalk()
        }
    }

    /// Everything heard or typed while guarding ends here.
    func heard(_ text: String) {
        AppLog.write("heard", "(guarding) " + text)
        // Your face in view: whatever was heard, it isn't a visitor's message.
        if GuardCommand.isReturn(text) || camera?.isOwner == true { unlock(); return }
        guard watching, !silent, GuardText.isMessage(text) else { return }
        messages.append(text)
        say("Thank you. I'll pass that on.")
        alert("A visitor left a message: \(text)", photo: camera?.save(in: Self.folder))
    }

    /// Touch ID or your Mac password.
    func unlock() {
        guard armed else { return }
        // Still counting down: you're right there.
        if !watching { finish(); say("Okay, not guarding."); return }
        guard !unlocking else { return }
        unlocking = true
        touching?.cancel(); touching = nil
        Speaker.shared.stop()
        let context = LAContext()
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
            // A Mac without a password has nothing to ask for. Anything else is no reason to let someone in.
            if problem?.code == LAError.passcodeNotSet.rawValue { welcome(); return }
            unlocking = false
            say("I can't check that it's you right now. Try again in a moment.")
            return
        }
        windows.forEach { $0.level = .floating }   // the password box must be on top
        // A password box left open must not blind the guard.
        Task { try? await Task.sleep(nanoseconds: 30_000_000_000); context.invalidate() }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "stop guarding your Mac") { [weak self] ok, error in
            let cancelled = [LAError.userCancel, .systemCancel].contains((error as? LAError)?.code)
            Task { @MainActor in
                guard let self else { return }
                self.unlocking = false
                if ok { self.welcome(); return }
                self.windows.forEach { $0.level = .screenSaver; $0.makeKeyAndOrderFront(nil) }
                let since = Date().timeIntervalSince(self.lastCancel)
                if cancelled { self.lastCancel = Date() }
                guard UnlockFailure.isAlarming(cancelled: cancelled, ownerInView: self.camera?.isOwner == true, sinceLastCancel: since) else {
                    // Still guarding. A photo is kept in case it wasn't you, but nothing is said or sent.
                    if self.camera?.isOwner != true { _ = self.camera?.save(in: Self.folder) }
                    self.quietUntil = Date().addingTimeInterval(UnlockFailure.grace)
                    return
                }
                self.lastTouch = .distantPast
                self.touched()
            }
        }
    }

    private func welcome() {
        let summary = GuardText.summary(visitors: visitors, touches: touches, messages: messages.count, sent: sent, failed: failed)
        let detail = messages.map { "“\($0)”" }.joined(separator: "\n")
        finish()
        AgentWindowController.shared.agent.showReply(detail.isEmpty ? summary : summary + "\n" + detail)
        Speaker.shared.say(summary)
    }

    private func finish() {
        watchdog?.terminate(); watchdog = nil
        if let screens { NotificationCenter.default.removeObserver(screens) }
        screens = nil
        starting?.cancel(); alerting?.cancel(); alerting = nil
        touching?.cancel(); touching = nil
        timer?.invalidate(); timer = nil
        badge?.close(); badge = nil
        if let events { NSEvent.removeMonitor(events) }
        events = nil
        camera?.stop(); camera = nil
        if watching && !wasHandsFree { VoiceCommandController.shared.handsFree = false }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        NSApp.presentationOptions = []
        windows.forEach { $0.close() }
        windows = []
        watching = false
        unlocking = false
        armed = false
        // Reminders that came while guarding, however it ended.
        let waiting = held
        held = []
        waiting.forEach { $0() }
    }

    private func say(_ text: String) {
        line = text
        Speaker.shared.say(text, force: !silent, visitors: true)
    }

    private static func isOnPower() -> Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return (IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String) == kIOPSACPowerValue
    }

    /// At launch and every hour, not only when the next guard starts.
    static func keepPhotosTidy() {
        GuardPhotos.clearOld(in: folder)
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in Task { @MainActor in GuardPhotos.clearOld(in: folder) } }
    }

    private static let messageScript = """
    on run argv
        tell application "Messages"
            set theRecipient to participant (item 1 of argv) of (1st account whose service type = iMessage)
            send (item 2 of argv) to theRecipient
            if (count of argv) > 2 then send (POSIX file (item 3 of argv)) to theRecipient
        end tell
    end run
    """

    /// iMessage through the Messages app. The words and address are passed as arguments, never as script.
    static func send(_ text: String, photo: URL?, to address: String, done: (@MainActor @Sendable (String?) -> Void)? = nil) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", messageScript, address, "OpenClick: " + text] + (photo.map { [$0.path] } ?? [])
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { finished in
            let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let problem = finished.terminationStatus == 0 ? nil : GuardText.sendProblem(said)
            Task { @MainActor in done?(problem) }
        }
        do { try process.run() } catch { Task { @MainActor in done?("The message couldn't be started.") } }
    }
}

/// The camera, looked at about once a second for a face. Nothing is recorded.
final class GuardCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "openclick.guard.camera")
    let every: TimeInterval
    private let lock = NSLock()
    private var turn = 0.0
    private var nearest: Float = -1
    private var frame: CVPixelBuffer?
    private var face = false
    private var box = CGRect.zero
    private var matches = 0
    private let known = OwnerFace.load()
    // Capped, and on the strict side: a relative taken for you would get no greeting.
    private lazy var limit = FaceMatch.limit(views: known, perPose: FaceLearner.perStep).map { min($0, FaceMatch.cap(for: known.first)) }
    private var lookedAt = Date.distantPast

    /// Two looks in a row that match your learned face.
    var isOwner: Bool { lock.lock(); defer { lock.unlock() }; return matches >= 2 }

    /// How far the head is turned, and how close the last look was to you.
    var yaw: Double { lock.lock(); defer { lock.unlock() }; return turn }
    var lastMatch: String { lock.lock(); defer { lock.unlock() }; return nearest < 0 ? "not measured" : String(format: "%.2f", nearest) }

    /// The one face in view right now, described.
    func faceNow() -> [Float]? {
        lock.lock(); let (pixels, box) = (face && self.box != .zero ? frame : nil, self.box); lock.unlock()
        return pixels.flatMap { OwnerFace.describe($0, box: box) }
    }

    /// False until the first picture has arrived: "no face yet" doesn't mean you left.
    var hasLooked: Bool { lock.lock(); defer { lock.unlock() }; return frame != nil }
    var seesFace: Bool { lock.lock(); defer { lock.unlock() }; return face }

    init(every: TimeInterval = 0.8) { self.every = every }

    /// False when there is no camera to use.
    func prepare() -> Bool {
        let output = AVCaptureVideoDataOutput()
        session.sessionPreset = .high
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        return true
    }

    func start() { queue.async { self.session.startRunning() } }
    func stop() { queue.async { self.session.stopRunning() } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(lookedAt) > every, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        lookedAt = Date()
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels).perform([request])
        let faces = request.results ?? []
        // Only a face on its own can be you: with company, everyone is a visitor.
        var mine = false
        var score: Float = -1
        if faces.count == 1, let limit, let view = OwnerFace.describe(pixels, box: faces[0].boundingBox) {
            let distances = known.map { FaceMatch.distance(view, $0) }
            mine = FaceMatch.isOwner(distances, limit: limit)
            let close = distances.sorted().prefix(2)
            score = close.reduce(0, +) / Float(close.count) / limit   // 1.00 or less is you
        }
        lock.lock(); defer { lock.unlock() }
        frame = pixels
        face = !faces.isEmpty
        nearest = score
        turn = faces.first?.yaw?.doubleValue ?? 0
        box = faces.count == 1 ? faces[0].boundingBox : .zero
        matches = mine ? matches + 1 : 0
    }

    /// The latest frame as a JPEG only you can read.
    func save(in folder: URL) -> URL? {
        lock.lock(); let pixels = frame; lock.unlock()
        guard let pixels else { return nil }
        let image = CIImage(cvPixelBuffer: pixels)
        guard let jpeg = CIContext().jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB()) else { return nil }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HH.mm.ss"
        let url = folder.appendingPathComponent("guard-\(formatter.string(from: Date())).jpg")
        return files.createFile(atPath: url.path, contents: jpeg, attributes: [.posixPermissions: 0o600]) ? url : nil
    }
}

private final class CoverWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private struct GuardCountdown: View {
    @ObservedObject var control: GuardControl

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.82))
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 10).padding(14)
            Circle().trim(from: 0, to: Double(control.countdown) / 10)
                .stroke(PanelStyle.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(14)
                .animation(.linear(duration: 1), value: control.countdown)
            VStack(spacing: 0) {
                Image(systemName: control.silent ? "eye.slash.fill" : "eye.fill").font(.system(size: 22))
                Text("\(control.countdown)").font(.system(size: 90, weight: .heavy, design: .rounded)).monospacedDigit()
                Text("ARMING").font(.system(size: 12, weight: .bold, design: .rounded)).tracking(4).opacity(0.7)
            }
            .foregroundStyle(.white)
        }
    }
}

struct GuardCover: View {
    @ObservedObject var control: GuardControl
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 24) {
            if !control.silent {
                Label("GUARD MODE", systemImage: "shield.lefthalf.filled")
                    .font(.system(size: 15, weight: .heavy, design: .rounded)).tracking(6)
                    .foregroundStyle(PanelStyle.gradient)
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    Text(time.date, format: .dateTime.hour().minute().second())
                        .font(.system(size: 54, weight: .thin, design: .rounded)).monospacedDigit()
                }
                ZStack {   // radar rings
                    ForEach(0..<3, id: \.self) { ring in
                        Circle().stroke(PanelStyle.gradient, lineWidth: 2)
                            .frame(width: 170, height: 170)
                            .scaleEffect(pulse ? 2 : 1).opacity(pulse ? 0 : 0.8)
                            .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(ring) * 0.8), value: pulse)
                    }
                    MascotView(size: 160, mood: control.caught > 0 ? "sad" : "happy")
                }
                .frame(height: 340)
                Text(control.line)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center).frame(maxWidth: 700)
                HStack(spacing: 8) {
                    Circle().fill(Color.red).frame(width: 9, height: 9).opacity(pulse ? 1 : 0.2)
                        .animation(.easeInOut(duration: 0.8).repeatForever(), value: pulse)
                    Text(control.caught > 0 ? "\(control.caught) caught touching · camera on" : "Camera on. Smile.")
                        .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                }
            }
            Button("Owner: unlock") { control.unlock() }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(control.silent ? 0.25 : 0.6))
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if control.silent { Color.black }
            else { RadialGradient(colors: [Color(red: 0.14, green: 0.07, blue: 0.18), .black], center: .center, startRadius: 50, endRadius: 800) }
        }
        .onAppear { pulse = true }
    }
}
