import AVFoundation
import CoreML
import SwiftUI

/// Answers "Hey Click" only when it's your voice. The model runs on this Mac; only numbers describing
/// your voice are kept, encrypted. A convenience in a noisy room, not a lock: a recording would pass.
enum VoiceID {
    static let enabledKey = "OpenClickOnlyMyVoice"
    private static let store = SecureNumbers(file: "voice.enc", service: "com.openclick.app.voice", account: "voice-key")
    private static var cached: [[Float]]?

    static var isLearned: Bool { store.exists }
    /// Learned, but it can't be read, or the readings didn't agree with each other.
    static var isBroken: Bool {
        guard isLearned else { return false }
        if cached == nil { cached = store.load() }
        guard let prints = cached, !prints.isEmpty else { return true }
        return prints.count > 1 && VoiceMatch.consistency(VoiceMatch.Profile(prints).sentences) < VoiceMatch.usable
    }

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    static func save(_ prints: [[Float]]) -> Bool { cached = nil; return store.save(prints) }
    static func forget() { cached = nil; store.forget() }

    private static let model: MLModel? = Bundle.main.url(forResource: "wespeaker_v2", withExtension: "mlmodelc")
        .flatMap { try? MLModel(contentsOf: $0) }

    /// 256 numbers for a stretch of speech at 16 kHz. The model takes ten seconds, so shorter speech repeats.
    static func voiceprint(of speech: [Float]) -> [Float]? {
        guard let model, !speech.isEmpty,
              let wave = try? MLMultiArray(shape: [3, 160_000], dataType: .float32),
              let mask = try? MLMultiArray(shape: [3, 589], dataType: .float32) else { return nil }
        let w = wave.dataPointer.bindMemory(to: Float.self, capacity: wave.count)
        for i in 0..<wave.count { w[i] = i < 160_000 ? speech[i % speech.count] : 0 }
        let m = mask.dataPointer.bindMemory(to: Float.self, capacity: mask.count)
        for i in 0..<mask.count { m[i] = i < 589 ? 1 : 0 }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["waveform": wave, "mask": mask]),
              let found = try? model.prediction(from: input).featureValue(for: "embedding")?.multiArrayValue else { return nil }
        return (0..<256).map { found[[0, NSNumber(value: $0)]].floatValue }
    }

    /// Whether to act on what was just said. `samples` at 16 kHz. When it can't check, it says so
    /// rather than letting everyone in.
    static func check(_ samples: [Float], waking: Bool = false, following: Bool = false) -> VoiceMatch.Verdict {
        guard enabled, isLearned else { return .you }
        guard !isBroken else { AppLog.write("did", "Voice check: the saved voice can't be used"); return .cantCheck }
        let speech = VoiceMatch.utterance(samples, pause: waking ? 1.2 : 4)
        guard speech.count > VoiceMatch.rate / 5 else {   // too little to judge
            AppLog.write("did", "Voice check: too little speech")
            return waking ? .you : .unsure
        }
        guard let prints = cached, let heard = voiceprint(of: speech) else {
            AppLog.write("did", "Voice check: the voice model didn't run")
            return .cantCheck
        }
        let (score, limit) = VoiceMatch.Profile(prints).judge(heard, speechCount: speech.count)
        let lenient = waking || (following && speech.count < VoiceMatch.brief)
        let verdict = waking ? VoiceMatch.wakeVerdict(score: score, limit: limit, speechCount: speech.count)
            : lenient ? (VoiceMatch.wakes(score: score, limit: limit) ? .you : .someoneElse) : VoiceMatch.verdict(score: score, limit: limit)
        AppLog.write("did", String(format: "Voice check\(waking ? " (wake)" : lenient ? " (follow-up)" : ""): \(verdict), score %.2f, needed %.2f, %.1f s", score, limit,
                                   Double(speech.count) / Double(VoiceMatch.rate)))
        return verdict
    }
}

/// The last few seconds from the microphone, held in memory only.
final class AudioRing: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var rate = 48_000

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData?[0] else { return }
        lock.lock(); defer { lock.unlock() }
        rate = Int(buffer.format.sampleRate)
        samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        if samples.count > rate * 14 { samples.removeFirst(samples.count - rate * 12) }
    }

    func clear() { lock.lock(); defer { lock.unlock() }; samples = [] }

    /// How loud the last tenth of a second was, 0...1.
    func level() -> Float {
        lock.lock(); defer { lock.unlock() }
        let tail = samples.suffix(rate / 10)
        guard !tail.isEmpty else { return 0 }
        return min(1, (tail.reduce(0) { $0 + $1 * $1 } / Float(tail.count)).squareRoot() * 9)
    }

    /// At 16 kHz.
    func recent() -> [Float] {
        lock.lock(); let (copy, from) = (samples, rate); lock.unlock()
        return VoiceMatch.resample(copy, from: from)
    }
}

/// The "read me three sentences" window.
@MainActor
final class VoiceLearner: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = VoiceLearner()
    static let sentences = ["Hey Click, open my email and read me the newest message.",
                            "Hey Click, what is on my calendar this afternoon, and who am I meeting?",
                            "Hey Click, minimize yourself, then remind me to call home at six."]
    static let wakeReadings = 3
    static let steps = sentences.count + wakeReadings
    static func words(_ step: Int) -> String { step < sentences.count ? sentences[step] : "Hey Click" }
    /// All readings are in; now it checks that it knows you.
    @Published private(set) var trying = false

    @Published private(set) var step = 0
    @Published private(set) var progress = 0.0
    /// Recent loudness, oldest first, for the moving bars.
    @Published private(set) var levels = [Float](repeating: 0, count: barCount)
    static let barCount = 36
    @Published private(set) var message = ""
    @Published private(set) var finished = false
    private var window: NSWindow?
    private var work: Task<Void, Never>?
    private var done: ((String) -> Void)?
    private var engine = AVAudioEngine()
    private let ring = AudioRing()

    func open(done: @escaping (String) -> Void) {
        close()
        self.done = done
        step = 0; progress = 0; finished = false; message = ""; trying = false
        levels = [Float](repeating: 0, count: Self.barCount)
        VoiceCommandController.shared.setLearning(true)
        show()
        work = Task { await learn() }
    }

    private func learn() async {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return end("I can't use the microphone.") }
        engine = AVAudioEngine()   // the microphone may have changed since last time
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return end("I can't find a microphone.") }
        let ring = self.ring
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in ring.append(buffer) }
        do { try engine.start() } catch { return end("I can't use the microphone.") }
        var prints: [[Float]] = []
        var mismatches = 0
        while prints.count < Self.steps {
            step = prints.count; progress = 0
            let short = prints.count >= Self.sentences.count
            // A call's voice would end up in your voiceprint.
            while MicUse.otherAppListening() {
                message = "Another app is using the microphone. End your call to continue."
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
            }
            if message.hasPrefix("Another app") { message = "" }
            guard let samples = await hear(short: short) else {
                if Task.isCancelled { return }
                message = short ? "I didn't catch that. Say “Hey Click” again." : "I didn't hear enough. Read it again, a little louder."
                continue
            }
            let speech = VoiceMatch.utterance(samples)
            guard let print = VoiceID.voiceprint(of: speech) else { return end("The voice model couldn't run.") }
            // A short phrase is only like other short ones, and less alike even then.
            let alike = short ? prints.dropFirst(Self.sentences.count) : prints.prefix(Self.sentences.count)
            if alike.contains(where: { VoiceMatch.similarity($0, print) < (short ? 0.3 : VoiceMatch.usable) }) {
                mismatches += 1
                message = "That didn't sound like the same voice. Read it again, somewhere quieter."
                if mismatches == 2 {   // the odd one out may be an earlier reading
                    prints = short ? Array(prints.prefix(Self.sentences.count)) : []
                    mismatches = 0
                    message = short ? "Let's do the three “Hey Click”s again, with no one else talking."
                        : "Let's start over, somewhere quieter, with no one else talking."
                }
                continue
            }
            mismatches = 0
            message = ""
            prints.append(print)
            step = prints.count; progress = 1
            NSSound(named: "Pop")?.play()
        }
        guard VoiceID.save(prints) else { return end("I couldn't save your voice.") }
        // Proof that it works, the same way it will be checked from now on.
        trying = true
        message = ""
        for attempt in 1...3 {
            progress = 0
            guard let samples = await hear(short: true) else {
                if Task.isCancelled { return }
                message = "I didn't catch that. Say “Hey Click”."
                continue
            }
            if VoiceID.check(samples) == .you { return end("Got it. I recognised you.") }
            message = attempt < 3 ? "I didn't recognise that. Say “Hey Click” once more." : ""
        }
        end("Saved, but I didn't recognise you just now. Try “Learn my voice again” somewhere quieter.")
    }

    /// Records one reading: starts when you do and ends when you pause. Nil when nothing usable was said.
    private func hear(short: Bool) async -> [Float]? {
        ring.clear()
        var listen = VoiceMatch.Listen(least: short ? 0.1 : 2, pause: short ? 0.8 : 1.1)   // "Hey Click" can be two tenths of a second loud
        while true {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Task.isCancelled { return nil }
            let level = ring.level()
            levels = levels.dropFirst() + [level]
            progress = min(1, progress + 0.005)
            switch listen.tick(loud: level > 0.05) {
            case .going: continue
            case .nothing: return nil
            case .done:
                let samples = ring.recent()
                return VoiceMatch.utterance(samples).count > VoiceMatch.rate / 5 ? samples : nil
            }
        }
    }

    private func end(_ result: String) {
        stopAudio()
        message = result
        finished = true
        done?(result)
    }

    private func stopAudio() {
        if engine.isRunning { engine.inputNode.removeTap(onBus: 0); engine.stop() }
        ring.clear()
        VoiceCommandController.shared.setLearning(false)
    }

    private func show() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 390),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Learn my voice"
        window.level = NSWindow.Level(NSWindow.Level.floating.rawValue + 1)   // always above the floating main window
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: VoiceLearnView(learner: self))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        work?.cancel(); work = nil
        stopAudio()
        window = nil
    }
}

private struct VoiceLearnView: View {
    @ObservedObject var learner: VoiceLearner

    var body: some View {
        VoiceLearnContent(step: learner.step, trying: learner.trying, progress: learner.progress, levels: learner.levels,
                          message: learner.message, finished: learner.finished, close: learner.close)
    }
}

/// What the window shows: which sentence, the sound arriving, the time left and what is done.
struct VoiceLearnContent: View {
    let step: Int
    var trying = false
    let progress: Double
    let levels: [Float]
    let message: String
    let finished: Bool
    let close: () -> Void

    private var hearing: Bool { (levels.suffix(5).max() ?? 0) > 0.05 }
    private var total: Int { VoiceLearner.steps }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(0..<total, id: \.self) { index in
                    Image(systemName: index < step ? "checkmark.circle.fill" : "\(index + 1).circle\(index == step && !finished ? ".fill" : "")")
                        .font(.system(size: 22))
                        .foregroundStyle(index < step ? Color.green : index == step && !finished ? PanelStyle.orange : Color.secondary)
                }
            }
            if finished {
                Spacer()
                Image(systemName: step >= total ? "person.wave.2.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 44)).foregroundStyle(step >= total ? Color.green : PanelStyle.orange)
                Text(message).font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button("Close", action: close).keyboardShortcut(.defaultAction)
            } else {
                Text(trying ? "Now try it. Say" : step < VoiceLearner.sentences.count ? "Read this aloud" : "Now just say")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Text("“\(VoiceLearner.words(min(step, total - 1)))”")
                    .font(.system(size: 18, weight: .semibold, design: .rounded)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 3) {
                    ForEach(levels.indices, id: \.self) { index in
                        Capsule().fill(levels[index] > 0.05 ? PanelStyle.orange : Color.secondary.opacity(0.35))
                            .frame(width: 6, height: 6 + CGFloat(levels[index]) * 64)
                    }
                }
                .frame(height: 72)
                .animation(.easeOut(duration: 0.1), value: levels)
                Label(hearing ? "I can hear you" : "Waiting for your voice…", systemImage: hearing ? "waveform" : "mic")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(hearing ? Color.green : Color.secondary)
                ProgressView(value: progress).tint(PanelStyle.orange)
                Text(message.isEmpty ? "Take your time. I move on when you stop speaking." : message)
                    .font(.system(size: 11)).foregroundStyle(message.isEmpty ? Color.secondary : Color.red)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 440, height: 390)
    }
}
