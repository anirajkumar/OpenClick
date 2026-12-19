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

    /// Whether to act on what was just said. `samples` at 16 kHz.
    static func check(_ samples: [Float]) -> VoiceMatch.Verdict {
        guard enabled, isLearned else { return .you }
        let speech = VoiceMatch.utterance(samples)
        guard speech.count > VoiceMatch.rate * 3 / 10 else { return .you }   // too little to judge
        if cached == nil { cached = store.load() }
        guard let prints = cached, !prints.isEmpty, let heard = voiceprint(of: speech) else { return .you }
        let score = prints.map { VoiceMatch.similarity($0, heard) }.max() ?? 0
        let verdict = VoiceMatch.verdict(score: score, speechCount: speech.count)
        AppLog.write("did", "Voice check: \(verdict), score \(String(format: "%.2f", score))")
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
    static let seconds = 7.0

    @Published private(set) var step = 0
    @Published private(set) var progress = 0.0
    @Published private(set) var message = ""
    @Published private(set) var finished = false
    private var window: NSWindow?
    private var work: Task<Void, Never>?
    private var done: ((String) -> Void)?
    private let engine = AVAudioEngine()
    private let ring = AudioRing()

    func open(done: @escaping (String) -> Void) {
        close()
        self.done = done
        step = 0; progress = 0; finished = false; message = ""
        VoiceCommandController.shared.setLearning(true)
        show()
        work = Task { await learn() }
    }

    private func learn() async {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return end("I can't use the microphone.") }
        let input = engine.inputNode
        let ring = self.ring
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in ring.append(buffer) }
        do { try engine.start() } catch { return end("I can't use the microphone.") }
        var prints: [[Float]] = []
        while prints.count < Self.sentences.count {
            step = prints.count; progress = 0
            ring.clear()
            for tick in 1...Int(Self.seconds * 10) {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled { return }
                progress = Double(tick) / (Self.seconds * 10)
            }
            let speech = VoiceMatch.utterance(ring.recent())
            guard speech.count > VoiceMatch.rate * 3 / 2 else { message = "I didn't hear enough. Read it again, a little louder."; continue }
            guard let print = VoiceID.voiceprint(of: speech) else { return end("The voice model couldn't run.") }
            message = ""
            prints.append(print)
        }
        end(VoiceID.save(prints) ? "Got it. I'll answer only to your voice." : "I couldn't save your voice.")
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 280),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Learn my voice"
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
        VStack(spacing: 16) {
            if learner.finished {
                Text(learner.message).font(.system(size: 16, weight: .bold, design: .rounded))
                Button("Close") { learner.close() }.keyboardShortcut(.defaultAction)
            } else {
                Text("Read aloud (\(learner.step + 1) of \(VoiceLearner.sentences.count))").font(.system(size: 12)).foregroundStyle(.secondary)
                Text("“\(VoiceLearner.sentences[learner.step])”")
                    .font(.system(size: 18, weight: .semibold, design: .rounded)).fixedSize(horizontal: false, vertical: true)
                ProgressView(value: learner.progress)
                Text(learner.message.isEmpty ? "Speak as you normally would, in a quiet room." : learner.message)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 440, height: 280)
    }
}
