import AppKit
import AVFoundation
import Speech

/// Two ways to talk to the agent, both using Apple's speech recognition:
///  - push-to-talk: hold Right Option, release to send.
///  - hands-free (opt-in): say "Hey Click, <task>". Hands-free recognition is
///    forced on-device, so nothing you say is sent anywhere until a task starts.
@MainActor
final class VoiceCommandController: ObservableObject {
    static let shared = VoiceCommandController()
    static let handsFreeKey = "OpenClickHandsFree"

    @Published private(set) var listening = false      // push-to-talk mic open
    @Published private(set) var awake = false {
        didSet { if awake { hushed = false } }
    }
    /// After "stop listening": the mic still waits for "Hey Click", but the bar stays out of sight.
    @Published private(set) var hushed = false
    private(set) var hushedAt = Date.distantPast
    func hush() {
        hushedAt = Date()
        hushed = true
        if handsFreeActive { resetCommand(); beginTask() }
    }
    @Published private(set) var heard = ""
    @Published private(set) var problem: String?
    @Published var handsFree: Bool = UserDefaults.standard.bool(forKey: VoiceCommandController.handsFreeKey) {
        didSet {
            UserDefaults.standard.set(handsFree, forKey: Self.handsFreeKey)
            if handsFree { sleeping = false }
            if handsFree { startListeningWithTone() } else { stopListeningWithTone() }
        }
    }

    /// Hands-free switched itself off after a quiet minute (tap the top bar to resume).
    @Published private(set) var sleeping = false
    private(set) var sleptAt = Date.distantPast

    /// Stepped aside because another app is using the microphone, such as during a call.
    @Published private(set) var onCall = false
    private var callWatch: Timer?
    private var freeChecks = 0

    private func watchForCalls() {
        callWatch?.invalidate()
        callWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkCall(); self?.checkMicrophone() }
        }
        // After sleep the microphone can look open and hear nothing.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if self?.handsFreeActive == true { self?.reopenMicrophone() }
            }
        }
    }

    private var deadChecks = 0

    /// Hands-free is on but the microphone isn't running: AirPods came or went, one was plugged in,
    /// or permission was only just given. Seen twice in a row, because push-to-talk leaves a short gap.
    private func checkMicrophone() {
        let dead = handsFree && !sleeping && !listening && !onCall && !learning && !(handsFreeActive && engine.isRunning)
        deadChecks = dead ? deadChecks + 1 : 0
        guard deadChecks >= 2, Self.isPermitted else { return }
        deadChecks = 0
        reopenMicrophone()
    }

    /// A new engine, because the old one keeps the old microphone's format.
    private func reopenMicrophone() {
        stopSession()
        engine = AVAudioEngine()
        startContinuous()
    }

    private static var isPermitted: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Asks macOS if it was never asked: an app that hasn't isn't listed in System Settings.
    private func permitted() -> Bool {
        if Self.isPermitted { return true }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined || AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            problem = "Allow the microphone and speech recognition, then try again."
            SFSpeechRecognizer.requestAuthorization { @Sendable _ in AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in } }
        } else {
            problem = "Allow Speech Recognition and Microphone for OpenClick in System Settings."
        }
        return false
    }

    /// Nil on a Mac with no microphone. Listening with its empty format would crash.
    private func microphoneFormat() -> AVAudioFormat? {
        let format = engine.inputNode.outputFormat(forBus: 0)
        if format.sampleRate > 0 && format.channelCount > 0 { return format }
        problem = "I can't find a microphone. Connect one and I'll start listening."
        return nil
    }

    private func checkCall() {
        let wanted = UserDefaults.standard.object(forKey: MicUse.pauseKey) as? Bool ?? true
        let busy = wanted && handsFree && !listening && MicUse.otherAppListening()
        freeChecks = busy ? 0 : freeChecks + 1
        if busy && !onCall && handsFreeActive {
            onCall = true
            AppLog.write("did", "Paused: another app is using the microphone")
            stopListeningWithTone()
        } else if onCall && freeChecks >= 2 {   // a moment's gap isn't the end of a call
            onCall = false
            AppLog.write("did", "Microphone is free again")
            if handsFree && !sleeping { startListeningWithTone() }
        }
    }
    /// Phrases the recognizer should expect, so "guard" isn't written down as "got".
    nonisolated private static let hints = ["Hey Click", "guard my laptop", "watch my laptop", "guard mode", "silent guard", "I'm back"]
    /// The names of your own apps too, read when the microphone opens.
    private var expected = VoiceCommandController.hints

    private var lastActivity = Date()
    private var idleTimer: Timer?
    /// A conversation ends after this long with no command or task.
    static let idleLimit: TimeInterval = 60

    /// Mic off, but the hands-free preference stays on so the switch doesn't flip.
    func pause() {
        stopListeningWithTone()
        sleeping = true
        sleptAt = Date()
    }

    /// Drop the current conversation but keep the mic on, waiting for "Hey Click".
    func endConversation() {
        guard handsFreeActive, awake else { return }
        resetCommand()
        beginTask()
    }

    /// Back from `pause()`: open the mic again.
    func resume() {
        sleeping = false
        if handsFree { startListeningWithTone() } else { handsFree = true }
    }

    /// Silent mode plays nothing.
    private static func chime(_ name: String) { if TalkMode.current() != .silent { NSSound(named: name)?.play() } }

    // About a second each; rising for on, low for off. Only for hands-free on/off, not push-to-talk.
    private func startListeningWithTone() {
        let was = handsFreeActive
        startContinuous()
        if !was && handsFreeActive { Self.chime("Hero") }
    }

    private func stopListeningWithTone() {
        if handsFreeActive { Self.chime("Submarine") }
        stopSession()
    }

    private func noteActivity() { lastActivity = Date() }

    private func startIdleWatch() {
        noteActivity()
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.handsFreeActive else { return }
                if self.isBusy() { self.noteActivity(); return }
                // A quiet minute ends the conversation; the mic stays on for the next "Hey Click".
                if self.awake && Date().timeIntervalSince(self.lastActivity) > Self.idleLimit {
                    self.noteActivity()
                    self.resetCommand()
                    self.beginTask()
                }
            }
        }
    }

    var onCommand: ((String) -> Void)?
    /// Hold Right Command: the words go straight into the focused text field.
    var onDictation: ((String) -> Void)?
    private var dictating = false
    private var holdStart: DispatchWorkItem?
    /// The key being held to talk; nil when tapped or hands-free.
    private var heldKey: UInt16?

    /// True whenever the microphone is open, for any reason.
    var micOpen: Bool { listening || handsFreeActive }
    /// Live microphone level, 0...1 (drives the waveform and mascot so they react to your voice).
    @Published private(set) var level: Double = 0
    /// What hands-free last heard while waiting for the wake phrase (shown so you can see it works).
    @Published private(set) var ambient = ""
    var speaking: Bool { level > 0.12 }

    /// Keeps the raw audio of one utterance, only while `start()`ed.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        private var rate = 48000
        private var on = false

        var isOn: Bool { lock.lock(); defer { lock.unlock() }; return on }
        func start() { lock.lock(); defer { lock.unlock() }; samples = []; on = true }

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            guard on, let data = buffer.floatChannelData?[0], samples.count < rate * 75 else { return }
            rate = Int(buffer.format.sampleRate)
            samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        }

        /// Stops and returns the audio as WAV, or nil if there is less than 0.3 s.
        @discardableResult func stop() -> Data? {
            lock.lock(); defer { lock.unlock() }
            defer { samples = []; on = false }
            guard on, samples.count > rate * 3 / 10 else { return nil }
            return CloudSpeech.wav(samples, sampleRate: rate)
        }
    }
    private let recorder = Recorder()
    private var captureTimer: Timer?
    private var captureStarted = Date()
    private var lastVoice: Date?

    private var spokenLanguages: [String] {
        CloudSpeech.selected(UserDefaults.standard.string(forKey: CloudSpeech.languageKey) ?? "")
    }

    private func activate(_ code: String) {
        let stored = UserDefaults.standard.string(forKey: CloudSpeech.languageKey) ?? ""
        UserDefaults.standard.set(CloudSpeech.activating(code, in: stored), forKey: CloudSpeech.languageKey)
        resetCommand()
        awake = true
        ignoreUntil = Date().addingTimeInterval(1.5)
        if cloudSpeech != nil { startCapturing() }
        Speaker.shared.say("Okay, \(CloudSpeech.name(code)).")
        beginTask()
    }

    /// The cloud recogniser and its key, or nil to use on-device English.
    private var cloudSpeech: (engine: CloudSpeech.Engine, key: String)? {
        let eleven = AppSettingsStorage.load(account: TTSProvider.elevenlabs.keyAccount) ?? ""
        let cartesia = AppSettingsStorage.load(account: TTSProvider.cartesia.keyAccount) ?? ""
        switch CloudSpeech.engine(for: spokenLanguages, hasElevenLabs: !eleven.isEmpty, hasCartesia: !cartesia.isEmpty) {
        case .elevenLabs(let language): return (.elevenLabs(language), eleven)
        case .cartesia(let language): return (.cartesia(language), cartesia)
        default: return nil
        }
    }

    /// Cloud-language hands-free: once awake, record each thing you say and send it when you pause.
    private func startCapturing() {
        captureTimer?.invalidate()
        captureTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.captureTick() }
        }
    }

    private func stopCapturing() {
        captureTimer?.invalidate(); captureTimer = nil
        recorder.stop()
        lastVoice = nil
    }

    private func captureTick() {
        guard handsFreeActive, awake, let cloud = cloudSpeech else { stopCapturing(); return }
        if ignoring || Date() < ignoreUntil { recorder.stop(); lastVoice = nil; return }
        let now = Date()
        // Nothing said for a while: drop the silence instead of ever uploading it.
        if !recorder.isOn || (lastVoice == nil && now.timeIntervalSince(captureStarted) > 8) {
            recorder.start(); captureStarted = now; return
        }
        if speaking { lastVoice = now; noteActivity() }
        guard let last = lastVoice,
              now.timeIntervalSince(last) > SpeechPause.cloud || now.timeIntervalSince(captureStarted) > 60 else { return }
        lastVoice = nil
        guard let wav = recorder.stop() else { return }
        guard ownerSpoke() else { return }   // someone else's words are never uploaded
        ignoreUntil = now.addingTimeInterval(1.5)
        transcribe(wav, cloud)
    }

    private func transcribe(_ wav: Data, _ cloud: (engine: CloudSpeech.Engine, key: String), dictation: Bool = false) {
        guard let request = CloudSpeech.request(wav: wav, engine: cloud.engine, apiKey: cloud.key) else { return }
        let languages = spokenLanguages
        heard = "…"
        Task {
            do {
                var (data, response) = try await URLSession.shared.data(for: request)
                // Detection picked a language you didn't choose (e.g. Urdu for Hindi): ask again for yours.
                if case .elevenLabs(nil) = cloud.engine, (response as? HTTPURLResponse)?.statusCode == 200,
                   let found = CloudSpeech.detectedLanguage(from: data), !languages.contains(found),
                   let preferred = languages.first(where: { $0 != "en" }),
                   let retry = CloudSpeech.request(wav: wav, engine: .elevenLabs(preferred), apiKey: cloud.key) {
                    (data, response) = try await URLSession.shared.data(for: retry)
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                heard = ""
                guard code == 200 else { problem = "Transcription failed (HTTP \(code))."; return }
                problem = nil
                let text = CloudSpeech.transcript(from: data)
                if !text.isEmpty { deliver(text, dictation: dictation) }
            } catch {
                heard = ""
                problem = "Transcription failed. Check your connection."
            }
        }
    }

    /// While closed, no microphone audio reaches the recogniser: otherwise it hears our own replies.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var closed = false
        var isClosed: Bool {
            get { lock.lock(); defer { lock.unlock() }; return closed }
            set { lock.lock(); defer { lock.unlock() }; closed = newValue }
        }
    }
    private let gate = Gate()
    private var muteTimer: Timer?
    private var quietSince = Date.distantPast
    /// True while a reply is being spoken and the mic is ignored.
    @Published private(set) var muted = false

    private func watchSpeech() {
        muteTimer?.invalidate()
        muteTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.speechTick() }
        }
    }

    private func speechTick() {
        guard handsFreeActive else { return }
        if Speaker.shared.isSpeaking {
            // You cut in and are still talking: whatever it wanted to say next can wait.
            if over != nil, !command.isEmpty || Date().timeIntervalSince(cutAt) < 0.6 { Speaker.shared.stop(); return }
            quietSince = Date()
            if muted { noteReply(); return }
            muted = true
            reply = []; replyComparable = true
            noteReply()
            overlap.clear()
            gate.isClosed = true
            level = 0
            resetCommand(keepAwake: awake)
            recorder.stop()
            beginTask()   // so what we hear now is only what is said over the reply
        } else if muted && Date().timeIntervalSince(quietSince) > 0.5 {   // let the room echo die
            muted = false
            beginTask()   // a fresh transcript with none of our own words in it
            gate.isClosed = false
        }
    }

    // MARK: - Talking over a reply

    /// What it was saying when you cut in; nil otherwise. Until recognition starts afresh, its words are in the transcript with yours.
    private var over: String?
    private var cutAt = Date.distantPast
    private var cutTimer: Timer?
    private var heardOver = ""
    /// Everything said since the microphone was muted: a new sentence can start before the last one's echo is written down.
    private var reply: [String] = []
    private var replyComparable = false
    private let overlap = AudioRing()   // you and the reply together, for the voice check only

    private func noteReply() {
        guard Speaker.shared.isSpeaking else { return }
        if reply.last != Speaker.shared.lastSpoken { reply.append(Speaker.shared.lastSpoken) }
        replyComparable = replyComparable && Speaker.shared.comparable
    }

    /// Heard while it speaks: its own voice from the speakers, or you?
    private func heardOverReply(_ text: String) {
        noteReply()
        heardOver = text
        let said = reply.joined(separator: " "), talking = awake && replyComparable && !SystemControl.isWaiting   // a yes is never guessed
        switch BargeIn.cut(heard: text, over: said, talking: talking) {
        case nil: cutTimer?.invalidate(); cutTimer = nil
        case .stop: cutTimer?.invalidate(); cutTimer = nil; Speaker.shared.stop()
        case .listen:
            // The newest words are often rewritten a moment later, so they have to last.
            guard cutTimer == nil else { return }
            cutTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.cutIn() }
            }
        }
    }

    /// Stops talking and carries on listening in the same transcript, so the words that interrupted are the request.
    private func cutIn() {
        guard cutTimer != nil else { return }
        cutTimer?.invalidate(); cutTimer = nil
        guard handsFreeActive, muted || Speaker.shared.isSpeaking else { return }
        AppLog.write("did", "Stopped talking: you cut in")
        over = reply.joined(separator: " ")
        cutAt = Date()
        Speaker.shared.stop()
        ring.clear()   // what you said before the reply doesn't vouch for whoever is talking now
        muted = false
        gate.isClosed = false
        ignoreUntil = .distantPast
        noteActivity()
        if !awake {
            awake = true
            Self.chime("Pop")
            if cloudSpeech != nil { startCapturing() }
        }
        handleContinuous(heardOver, final: false)
    }

    private final class LevelMeter: @unchecked Sendable {
        var onLevel: (@Sendable (Double) -> Void)?
        private var smoothed: Float = 0
        private var lastPublish = Date.distantPast
        func process(_ buffer: AVAudioPCMBuffer) {
            guard let data = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n { sum += data[i] * data[i] }
            let rms = (sum / Float(n)).squareRoot()
            smoothed = max(min(rms * 9, 1), smoothed * 0.85)   // fast attack, slow decay
            let now = Date()
            if now.timeIntervalSince(lastPublish) >= 0.06 {
                lastPublish = now
                onLevel?(Double(smoothed))
            }
        }
    }
    private lazy var meter: LevelMeter = {
        let m = LevelMeter()
        // Only for waves someone can see: every change redraws the window and the HUD.
        m.onLevel = { [weak self] l in
            Task { @MainActor in
                guard let self else { return }
                let shown = self.awake || self.listening || AgentWindowController.shared.windowVisible ? l : 0
                if self.level != shown { self.level = shown }
            }
        }
        return m
    }()
    @Published private(set) var handsFreeActive = false

    private static let sessionLength: TimeInterval = 50   // recognizer caps near a minute

    private var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var monitors: [Any] = []
    private var delivered = false
    private var silenceTimer: Timer?
    private var sessionTimer: Timer?
    private var command = ""

    func start() {
        guard monitors.isEmpty else { return }
        watchForCalls()
        // On first run the setup guide asks, after saying why.
        if UserDefaults.standard.bool(forKey: SetupView.doneKey) {
            SFSpeechRecognizer.requestAuthorization { [weak self] _ in
                Task { @MainActor in if self?.handsFree == true { self?.startListeningWithTone() } }
            }
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let down = HoldKey.isDown(key: event.keyCode, flags: event.modifierFlags.rawValue) else { return }
            let key = event.keyCode
            Task { @MainActor in self?.holdKey(key, down: down) }
        }
        // Used for a shortcut or a special character (another key pressed), it is not for talking.
        let typed: (NSEvent) -> Void = { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }   // not its own typing
            Task { @MainActor in
                self?.holdStart?.cancel()
                if self?.heldKey != nil { self?.dropTalk() }
            }
        }
        monitors += [NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: typed),
                     NSEvent.addLocalMonitorForEvents(matching: .keyDown) { typed($0); return $0 }].compactMap { $0 }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { event in
            handler(event)
            return event
        }) {
            monitors.append(local)
        }
    }

    // MARK: - Push to talk

    /// Listens only once the key has been held a moment, so ordinary shortcuts don't open the mic.
    private func holdKey(_ key: UInt16, down: Bool) {
        holdStart?.cancel(); holdStart = nil
        guard down else {
            if heldKey == key { end() }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.listening else { return }
                self.dictating = key == HoldKey.command
                self.begin()
                if self.listening { self.heldKey = key; self.watchHeldKey(key) }
            }
        }
        holdStart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Should its release go unheard, the microphone must not stay open.
    private func watchHeldKey(_ key: UInt16) {
        var misses = 0   // three looks in a row, so a key OpenClick presses itself can't cut you off
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self, self.heldKey == key else { timer.invalidate(); return }
                let flags = UInt(CGEventSource.flagsState(.hidSystemState).rawValue)
                misses = HoldKey.isDown(key: key, flags: flags) == true ? 0 : misses + 1
                if misses >= 3 { timer.invalidate(); self.end() }
            }
        }
    }

    private func deliver(_ text: String, dictation: Bool) {
        if dictation { onDictation?(text) } else { onCommand?(text) }
    }

    private var tapWatch: Timer?

    /// Push-to-talk by tapping: tap to start; it sends after a pause, or when tapped again.
    func tapToTalk() {
        tapWatch?.invalidate()
        if listening { end(); return }
        dictating = false   // a command, not dictation
        begin()
        guard listening else { return }
        var words = "", quietSince = Date(), spoke = false
        tapWatch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self, self.listening else { timer.invalidate(); return }
                if self.speaking || self.heard != words { words = self.heard; quietSince = Date(); spoke = true }
                if Date().timeIntervalSince(quietSince) > (spoke ? 1.6 : 6) { timer.invalidate(); self.end() }
            }
        }
    }

    private func begin() {
        guard !listening else { return }
        Speaker.shared.stop()   // or its own voice ends up in what you say
        stopSession()   // hands-free yields the mic
        guard openSession(onDevice: false, partial: { [weak self] text, final in
            self?.heard = text
            if self?.dictating == false { self?.startEarly(text) { true } }   // you hold the key
            if final { self?.deliverPTT() }
        }) else { return }
        if cloudSpeech != nil { recorder.start() }
        ComputerUseAgent.warmUp()   // connect while you are still talking
        startedEarly = false
        listening = true
        Self.chime("Pop")
    }

    private func end() {
        heldKey = nil
        guard listening else { return }
        listening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        if let cloud = cloudSpeech {
            let wav = recorder.stop()
            delivered = true   // the local English transcript is not used
            stopSession()
            if let wav { transcribe(wav, cloud, dictation: dictating) }
            if handsFree { startContinuous() }
            return
        }
        request?.endAudio()
        // ponytail: fall back to the last partial result if no final one arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.deliverPTT() }
    }

    /// Push-to-talk given up: nothing said is sent.
    func dropTalk() {
        heldKey = nil
        guard listening else { return }
        tapWatch?.invalidate()
        listening = false
        delivered = true
        _ = recorder.stop()
        stopSession()
        heard = ""
        if handsFree { startContinuous() }
    }

    private func deliverPTT() {
        guard !delivered, !listening, cloudSpeech == nil else { return }
        delivered = true
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        stopSession()
        if !text.isEmpty { deliver(text, dictation: dictating) }
        if handsFree { startContinuous() }
    }

    // MARK: - Hands-free

    /// The microphone stays open the whole time hands-free is on; only the recognition task is
    /// swapped when it ends. (Tearing the mic down on every restart made the system mic indicator
    /// and the status panel flicker.)
    private final class RequestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?

        func set(_ new: SFSpeechAudioBufferRecognitionRequest?) {
            lock.lock(); defer { lock.unlock() }
            request?.endAudio()
            request = new
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            request?.append(buffer)
        }
    }

    private let box = RequestBox()
    private let ring = AudioRing()   // the last few seconds, to check whose voice it was
    private var learning = false

    /// The voice window needs the microphone to itself.
    func setLearning(_ on: Bool) {
        guard learning != on else { return }
        learning = on
        if on { stopSession() } else if handsFree && !sleeping { startContinuous() }
    }

    /// Guard mode takes messages from visitors, so anyone may talk then.
    private func voice(waking: Bool = false) -> VoiceMatch.Verdict {
        GuardControl.shared.armed ? .you : VoiceID.check(ring.recent(), waking: waking, following: recognised)
    }

    /// You were recognised since the last "Hey Click".
    private var recognised = false
    /// Why the last thing said was not done. Shown, because in Silent mode nothing is spoken.
    @Published private(set) var notice = ""

    /// Acts only on your voice; when it can't tell, asks instead of guessing.
    private func ownerSpoke() -> Bool {
        var who = voice()
        // You cut in: some of your words are only on tape together with the reply. That may show it was you,
        // but not that it wasn't, so then it asks.
        if over != nil, who == .unsure || who == .someoneElse, VoiceMatch.utterance(ring.recent(), pause: 4).count < VoiceMatch.brief {
            who = VoiceID.check(overlap.recent().suffix(VoiceMatch.rate * 3) + ring.recent(), following: recognised) == .you ? .you : .unsure
        }
        switch who {
        case .you: recognised = true; return true
        case .unsure: notice = "I wasn't sure that was you. Say it again."; Speaker.shared.say("Sorry, say that again?")
        case .someoneElse: ambient = "Not your voice"; notice = "That didn't sound like you, so I left it."
        case .cantCheck: explainCantCheck(); notice = ambient
        }
        return false
    }

    /// Anyone but a clearly different voice may stop or pause a running task.
    private func mayHalt(_ text: String) -> Bool {
        guard canSteer(), let order = TaskControl.parse(text), order != .resume else { return false }
        return voice() != .someoneElse
    }

    private var explainedAt = Date.distantPast

    /// Said now and then, not at every word in the room.
    private func explainCantCheck() {
        ambient = "Can't check your voice. Learn it again in Settings."
        guard Date().timeIntervalSince(explainedAt) > 600 else { return }
        explainedAt = Date()
        Speaker.shared.say("I can't check whose voice that is, so I'm not listening to anyone. Learn your voice again in Settings, or turn off Answer only to my voice.")
    }

    private var orderTimer: Timer?

    /// "Stop listening" or "mic off". Anyone but a clearly different voice may make it listen less.
    private func obey(_ order: ListenOrder) {
        orderTimer = nil
        guard handsFreeActive, voice() != .someoneElse else { return }
        switch order {
        case .micOff: pause(); Speaker.shared.say("Okay, microphone off.")
        case .quiet: hush(); Speaker.shared.say(HUDContent.goodbye)
        }
    }
    private var continuousRecognizer: SFSpeechRecognizer?
    private var taskStarted = Date()
    private var taskGeneration = 0

    private func startContinuous() {
        guard handsFree, !listening, !handsFreeActive, !onCall, !learning else { return }
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.isAvailable else {
            problem = "Speech recognition is unavailable."
            return
        }
        guard permitted() else { return }
        guard recognizer.supportsOnDeviceRecognition else {
            problem = "Hands-free needs on-device speech recognition, which isn't available for this language."
            return
        }
        guard let format = microphoneFormat() else { return }
        problem = nil
        expected = Self.hints + SystemActionExecutor.spokenNames()
        continuousRecognizer = recognizer

        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let box = self.box
        let meter = self.meter
        let recorder = self.recorder
        let gate = self.gate
        let ring = self.ring
        let overlap = self.overlap
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            box.append(buffer)
            if gate.isClosed { overlap.append(buffer); return }
            ring.append(buffer)
            recorder.append(buffer)
            meter.process(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            problem = "Could not start the microphone."
            input.removeTap(onBus: 0)
            return
        }
        handsFreeActive = true
        startIdleWatch()
        watchSpeech()
        resetCommand()
        beginTask()
    }

    /// Set by the window controller: true while the agent is working or speaking, so we don't
    /// treat its own voice (or chatter during a task) as a new command.
    var isBusy: () -> Bool = { false }
    /// True while a task is running that you can still change by talking to it.
    var canSteer: () -> Bool = { false }
    private var ignoring: Bool { isBusy() && !canSteer() }
    private var startedEarly = false

    /// Opens the app you named first while you are still talking. Nothing else is ever done early.
    private func startEarly(_ soFar: String, mine: () -> Bool) {
        guard !startedEarly, cloudSpeech == nil, !isBusy(), !GuardControl.shared.armed, !SystemControl.isWaiting,
              let app = EarlyStart.app(in: WakeWord.strip(soFar)) else { return }
        startedEarly = true
        if mine() { SystemActionExecutor.openEarly(app) }
    }
    private var ignoreUntil = Date.distantPast
    private var lastFlush = Date.distantPast

    /// `awake` = conversation mode: after "Hey Click" we keep taking commands, one after another,
    /// until you say "stop listening".
    private func resetCommand(keepAwake: Bool = false) {
        silenceTimer?.invalidate(); silenceTimer = nil
        if !keepAwake { awake = false; recognised = false; stopCapturing() }
        notice = ""
        command = ""
        kept = ""; piece = ""
        heard = ""
        ambient = ""
        startedEarly = false
    }

    private func beginTask() {
        guard handsFreeActive, let recognizer = continuousRecognizer else { return }
        taskGeneration += 1
        let generation = taskGeneration
        over = nil
        cutTimer?.invalidate(); cutTimer = nil
        if awake { kept = Transcript.joined(kept, piece) }
        piece = ""

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        req.contextualStrings = expected
        box.set(req)
        task?.cancel()
        taskStarted = Date()
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.handsFreeActive, generation == self.taskGeneration else { return }
                if let result {
                    self.handleContinuous(result.bestTranscription.formattedString, final: result.isFinal)
                } else if error != nil {
                    self.taskEnded()
                }
            }
        }

        sessionTimer?.invalidate()
        sessionTimer = Timer.scheduledTimer(withTimeInterval: Self.sessionLength, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.awake else { return }
                self.beginTask()
            }
        }
    }

    /// The recognizer stopped by itself (silence, or its time limit). Keep the mic open and start
    /// a fresh task, backing off if it keeps ending immediately.
    private func taskEnded() {
        if cutTimer != nil { cutIn() }   // no more words are coming to wait for
        // A message being dictated only had a breath in it: the pause decides when it is over.
        let typing = awake && DictationCommand.begins(command)
        if awake, !typing, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sendHandsFree()
            return
        }
        if !awake { resetCommand() }
        let delay: TimeInterval = Date().timeIntervalSince(taskStarted) < 1.5 ? (typing ? 0.5 : 2.0) : (typing ? 0 : 0.2)
        let generation = taskGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, generation == self.taskGeneration else { return }
            self.beginTask()
        }
    }

    /// Where the last "Hey Click" is.
    private func wake(in flat: String) -> Range<String.Index>? {
        var best = WakeWord.last(in: flat)
        // The recognizer often drops "Hey": accept an utterance that starts with "click" as the wake word.
        if best == nil, !awake, flat.hasPrefix("click"),
           flat.count == 5 || flat.dropFirst(5).first == " " {
            best = flat.startIndex..<flat.index(flat.startIndex, offsetBy: 5)
        }
        return best
    }

    private func handleContinuous(_ text: String, final: Bool) {
        if over == nil, muted || Speaker.shared.isSpeaking {
            heardOverReply(text)
            if final { taskEnded() }
            return
        }
        var text = text
        if let over {
            guard let yours = BargeIn.yours(text, over: over) else { if final { taskEnded() }; return }
            text = yours
        }
        // Compare without punctuation, so "Hey, Click." still matches. Same length as `text`.
        let flat = String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " })
        let best = wake(in: flat)
        // Works during a task too, but only said to it: after "Hey Click", or while it is listening to you.
        let typing = best == nil && awake && DictationCommand.begins(Transcript.joined(kept, piece))   // your message, not orders
        if !typing, best != nil || awake, let order = ListenOrder.parse(best.map { String(flat[$0.upperBound...]) } ?? flat) {
            silenceTimer?.invalidate(); silenceTimer = nil
            command = ""
            // A moment, in case it goes on: "turn off the mic … in Zoom".
            if orderTimer == nil {
                orderTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
                    Task { @MainActor in self?.obey(order) }
                }
            }
            return
        }
        orderTimer?.invalidate(); orderTimer = nil
        // Busy with something you can't change, or speaking (plus a short tail for recognition lag):
        // ignore, and keep restarting recognition so its own voice never piles up in the transcript.
        if ignoring { ignoreUntil = Date().addingTimeInterval(1.5); noteActivity() }
        if Date() < ignoreUntil {
            silenceTimer?.invalidate(); silenceTimer = nil
            command = ""; heard = ""; ambient = ""
            if Date().timeIntervalSince(lastFlush) > 0.6 { lastFlush = Date(); beginTask() }
            return
        }
        // Said in English and heard on the Mac, whatever the active language is.
        if !typing, awake || flat.contains("click"),
           let code = CloudSpeech.switchRequest(in: flat, among: spokenLanguages), code != spokenLanguages.first,
           awake || voice() == .you {
            activate(code)
            return
        }
        // A clearly different voice doesn't wake it; whether it acts is decided on the whole command.
        if best != nil && !awake, case let who = voice(waking: true), who != .you {
            if who == .cantCheck { explainCantCheck() } else { ambient = "Not your voice" }
            ring.clear()
            beginTask()
            return
        }
        if best != nil || awake { noteActivity() }
        if cloudSpeech != nil {
            // The on-device recogniser only listens for the wake phrase; the words after it are recorded.
            if best != nil && !awake {
                awake = true
                Self.chime("Pop")
                ignoreUntil = Date().addingTimeInterval(0.3)
                startCapturing()
            } else if !awake {
                ambient = String(text.suffix(40))
            }
            if final { taskEnded() }
            return
        }
        if let r = best {
            let wasAwake = awake
            awake = true
            let offset = flat.distance(from: flat.startIndex, to: r.upperBound)
            let tail = String(text.dropFirst(offset)).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            // A new "Hey Click" starts again; the same one seen again after a breath doesn't.
            kept = ""
            piece = tail
            command = tail
            heard = tail
            notice = ""
            silenceTimer?.invalidate()
            armSilenceTimer(tail.isEmpty)
            startEarly(tail) { self.voice() == .you }
            if !wasAwake { Self.chime("Pop") }
            if final { taskEnded() }
        } else if awake {
            // Already woken (possibly in an earlier recognition task): everything now is the command.
            let now = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            if Transcript.startedOver(now, after: piece, typing: typing) { kept = Transcript.joined(kept, piece) }
            piece = now
            let t = Transcript.joined(kept, now)
            command = t
            heard = t
            if !t.isEmpty { notice = "" }
            armSilenceTimer(t.isEmpty || now.isEmpty && DictationCommand.isBare(t))
            startEarly(t) { self.voice() == .you }
            if final { taskEnded() }
        } else {
            ambient = String(text.suffix(40))
            if final { taskEnded() }
        }
    }

    /// The request so far: what the recogniser has let go of, and what it has now.
    private var kept = "", piece = ""

    private var armedCommand = ""
    private var armedAt = Date()

    /// Once you've started talking, send after a pause. Never waits forever: the pause restarts only
    /// when the words change, and room noise can stretch it by a few seconds at most.
    private func armSilenceTimer(_ waitingForCommand: Bool) {
        if waitingForCommand {   // stay awake until you speak or say "stop listening"
            silenceTimer?.invalidate(); silenceTimer = nil; armedCommand = ""
            return
        }
        // The recogniser can repeat the same text; that must not restart the pause.
        if command == armedCommand && silenceTimer?.isValid == true { return }
        if armedCommand.isEmpty { ComputerUseAgent.warmUp() }
        armedCommand = command
        armedAt = Date()
        schedule(after: SpeechPause.beforeSending(command))
    }

    private func schedule(after pause: TimeInterval) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: pause, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.speaking && Date().timeIntervalSince(self.armedAt) < SpeechPause.beforeSending(self.command) + 3 {
                    self.schedule(after: 0.5)
                } else {
                    self.sendHandsFree()
                }
            }
        }
    }

    private func sendHandsFree() {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        resetCommand(keepAwake: awake)
        // "OK type" and a pause for thought: the words come next, so wait for them instead of asking the AI what it means.
        if awake, DictationCommand.isBare(text) {
            if handsFreeActive { beginTask() }
            kept = "type"
            notice = "Go ahead, I'll type it."
            return
        }
        if !text.isEmpty && (mayHalt(text) || ownerSpoke()) {
            ignoreUntil = Date().addingTimeInterval(0.3)
            onCommand?(text)
        }
        if handsFreeActive { beginTask() }   // fresh task; the mic stays open
    }

    // MARK: - Shared audio session

    private func openSession(onDevice: Bool, partial: @escaping (String, Bool) -> Void) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.isAvailable else {
            problem = "Speech recognition is unavailable."
            return false
        }
        guard permitted() else { return false }
        if onDevice && !recognizer.supportsOnDeviceRecognition {
            problem = "Hands-free needs on-device speech recognition, which isn't available for this language."
            return false
        }
        guard let format = microphoneFormat() else { return false }
        problem = nil
        expected = Self.hints + SystemActionExecutor.spokenNames()
        heard = ""
        delivered = false

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.contextualStrings = expected
        if #available(macOS 13.0, *) { req.addsPunctuation = dictating }
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req

        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let meter = self.meter
        let recorder = self.recorder
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
            recorder.append(buffer)
            meter.process(buffer)
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            problem = "Could not start the microphone."
            stopSession()
            return false
        }
        task = recognizer.recognitionTask(with: req) { result, error in
            Task { @MainActor in
                if let result { partial(result.bestTranscription.formattedString, result.isFinal) }
                else if error != nil { partial("", true) }
            }
        }
        return true
    }

    private func stopSession() {
        muteTimer?.invalidate(); muteTimer = nil
        muted = false
        gate.isClosed = false
        stopCapturing()
        idleTimer?.invalidate(); idleTimer = nil
        silenceTimer?.invalidate(); silenceTimer = nil
        sessionTimer?.invalidate(); sessionTimer = nil
        taskGeneration += 1
        level = 0
        over = nil
        cutTimer?.invalidate(); cutTimer = nil
        task?.cancel(); task = nil
        box.set(nil)
        request?.endAudio(); request = nil
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        listening = false
        handsFreeActive = false
        awake = false
    }
}
