import CryptoKit
import Foundation
import SwiftUI

/// Talks to the voice helper inside the app. It starts with the first sentence, loads the model once,
/// and quits by itself after five idle minutes, which gives all its memory back.
final class LocalVoiceEngine: @unchecked Sendable {   // everything below is touched only on `queue`
    static let shared = LocalVoiceEngine()

    struct Failed: Error {}

    private let queue = DispatchQueue(label: "OpenClick.offline-voice", qos: .userInitiated)
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?

    /// Inside the app, on Apple chips only.
    static let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/openclick-voice")
    static var supported: Bool {
        #if arch(arm64)
        return FileManager.default.isExecutableFile(atPath: helper.path)
        #else
        return false
        #endif
    }

    /// One sentence as a WAV file.
    func sound(_ text: String, language: String, voice: LocalVoice, helper: URL = helper, model: URL = LocalVoiceModel.folder) async throws -> Data {
        let line = try JSONSerialization.data(withJSONObject: ["text": text, "language": language, "voice": voice.number]) + Data([10])
        let stopped = Flag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
                queue.async {
                    guard !stopped.isSet else { return done.resume(throwing: CancellationError()) }
                    // It may have just gone idle: once more, with a new helper.
                    let sound = self.ask(line, helper, model) ?? (stopped.isSet ? nil : self.ask(line, helper, model))
                    if let sound, !sound.isEmpty { done.resume(returning: sound) } else { done.resume(throwing: Failed()) }
                }
            }
        } onCancel: { stopped.set() }
    }

    /// Before the voices are deleted.
    func quit() { queue.async { self.end() } }

    private func end() {
        if let process, process.isRunning { process.terminate() }
        process = nil; input = nil; output = nil
    }

    /// nil when the helper is gone; empty when it could not say this.
    private func ask(_ line: Data, _ helper: URL, _ model: URL) -> Data? {
        if process?.isRunning != true {
            end()
            let new = Process(), toHelper = Pipe(), fromHelper = Pipe()
            new.executableURL = helper
            new.arguments = [model.path]
            new.environment = [:]
            new.qualityOfService = .userInitiated   // someone is waiting to hear it
            new.standardInput = toHelper
            new.standardOutput = fromHelper
            new.standardError = FileHandle.nullDevice
            // Writing to a helper that has quit must fail, not end OpenClick.
            _ = fcntl(toHelper.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            guard (try? new.run()) != nil else { return nil }
            process = new
            input = toHelper.fileHandleForWriting
            output = fromHelper.fileHandleForReading
        }
        guard let input, let output, let running = process else { return nil }
        // On a very busy Mac the system voice takes over rather than leave a long silence. Ending the
        // helper ends the read below.
        let late = Flag()
        let tooLong = DispatchWorkItem { late.set(); running.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: tooLong)
        defer { tooLong.cancel() }
        guard (try? input.write(contentsOf: line)) != nil, let head = read(4, from: output) else { end(); return late.isSet ? Data() : nil }
        let length = head.reversed().reduce(0) { $0 << 8 | Int($1) }
        guard length < 50_000_000, let sound = read(length, from: output) else { end(); return late.isSet ? Data() : nil }
        return sound
    }

    private func read(_ count: Int, from file: FileHandle) -> Data? {
        var data = Data()
        while data.count < count {
            guard let more = try? file.read(upToCount: count - data.count), !more.isEmpty else { return nil }
            data.append(more)
        }
        return data
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }
}

/// The voice files: downloaded once, when you ask for them in Settings, and checked before use.
@MainActor
final class LocalVoiceModel: NSObject, ObservableObject {
    static let shared = LocalVoiceModel()

    enum State: Equatable { case none, downloading(Double), checking, ready, failed(String) }
    @Published private(set) var state: State

    nonisolated static let source = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2")!
    nonisolated static let fingerprint = "82fa96f91c4ef8abaae3a14a3f4153facf88bed821d1f7331cec2700f432c427"
    nonisolated static let folder = Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("supertonic-3", isDirectory: true)
    nonisolated static let files = ["duration_predictor.int8.onnx", "text_encoder.int8.onnx", "vector_estimator.int8.onnx",
                                    "vocoder.int8.onnx", "tts.json", "unicode_indexer.bin", "voice.bin"]

    nonisolated static func complete(_ folder: URL) -> Bool {
        files.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    private var download: URLSessionDownloadTask?
    private var watch: NSKeyValueObservation?

    override private init() {
        state = Self.complete(Self.folder) ? .ready : .none
        super.init()
    }

    func start() {
        switch state { case .none, .failed: break; default: return }
        let home = Self.folder.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // The archive and the unpacked files are both there for a moment.
        let free = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard free > 500_000_000 else { state = .failed("Not enough space: the voices need about 500 MB free while they install."); return }
        state = .downloading(0)
        let task = URLSession.shared.downloadTask(with: Self.source) { file, response, _ in
            // The file is gone when this returns, so it is checked and unpacked right here.
            guard let file, (response as? HTTPURLResponse)?.statusCode == 200 else {
                Task { @MainActor in self.finish("Couldn't download the voices. Check your connection and try again.") }
                return
            }
            Task { @MainActor in if self.download != nil { self.state = .checking } }
            let problem = Self.install(file, fingerprint: Self.fingerprint, into: Self.folder)
            Task { @MainActor in self.finish(problem) }
        }
        watch = task.progress.observe(\.fractionCompleted) { progress, _ in
            let done = progress.fractionCompleted
            Task { @MainActor in if case .downloading = self.state { self.state = .downloading(done) } }
        }
        download = task
        task.resume()
    }

    func cancel() {
        guard case .downloading = state else { return }
        let task = download
        download = nil; watch = nil
        state = .none
        task?.cancel()
    }

    func remove() {
        guard state == .ready else { return }
        LocalVoiceEngine.shared.quit()
        try? FileManager.default.removeItem(at: Self.folder)
        state = Self.complete(Self.folder) ? .ready : .none
    }

    private func finish(_ problem: String?) {
        guard download != nil else { return }   // cancelled
        download = nil; watch = nil
        state = problem.map(State.failed) ?? .ready
    }

    /// Checks the archive against its known fingerprint, then unpacks it. Returns what went wrong.
    nonisolated static func install(_ archive: URL, fingerprint: String, into folder: URL) -> String? {
        let files = FileManager.default
        guard let input = try? FileHandle(forReadingFrom: archive) else { return "Couldn't read the download." }
        var hash = SHA256()
        while let part = autoreleasepool(invoking: { try? input.read(upToCount: 1_048_576) }), !part.isEmpty { hash.update(data: part) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == fingerprint else {
            return "The download wasn't the file OpenClick expects, so it was thrown away. Try again."
        }
        let fresh = folder.deletingLastPathComponent().appendingPathComponent("supertonic-3-new", isDirectory: true)
        try? files.removeItem(at: fresh)
        defer { try? files.removeItem(at: fresh) }
        do {
            try files.createDirectory(at: fresh, withIntermediateDirectories: true)
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xjf", archive.path, "-C", fresh.path, "--strip-components", "1"]
            tar.standardError = FileHandle.nullDevice
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0, complete(fresh) else { return "Couldn't unpack the voices. Is the disk full?" }
            try? files.removeItem(at: folder)
            try files.moveItem(at: fresh, to: folder)
            return nil
        } catch {
            return "Couldn't save the voices. Is the disk full?"
        }
    }
}

/// Settings: agree to the licence, download, then choose Female or Male.
struct LocalVoiceSettings: View {
    @ObservedObject private var model = LocalVoiceModel.shared
    @AppStorage(LocalVoice.key) private var voice = LocalVoice.female.rawValue
    @State private var agreed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.state {
            case .ready:
                Picker("Voice", selection: $voice) {
                    ForEach(LocalVoice.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                small("This voice is made by a computer (Supertonic 3), on this Mac: replies aren't sent anywhere. The system voice still reads Telugu and other languages it doesn't have, replies that look medical, and anything said to visitors in Guard mode.")
                HStack {
                    Button("Read the licence") { openLicence() }
                    Button("Delete the voices (145 MB)") { model.remove() }
                }
            case .downloading(let done):
                ProgressView(value: done) { Text("Downloading the voices: \(Int(done * 100))%").font(.system(size: 11)) }
                Button("Cancel") { model.cancel() }
            case .checking:
                ProgressView().controlSize(.small)
                small("Checking and unpacking…")
            case .none, .failed:
                small("Two computer-made voices that work without internet: a 129 MB download from GitHub, once. Until then the system voice speaks. They use up to about 410 MB of memory while speaking.")
                small("Their licence (OpenRAIL-M) has limits. Among others: nothing unlawful, no harming or harassing people, no imitating a real person without consent, no passing the voice off as a human, and no medical advice.")
                Button("Read the full licence") { openLicence() }
                Toggle("I agree to follow the licence, including its Attachment A", isOn: $agreed).font(.system(size: 11))
                Button("Download the voices") { model.start() }.disabled(!agreed)
                if case .failed(let why) = model.state { Text(why).font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func openLicence() {
        if let file = Bundle.main.url(forResource: "Supertonic-LICENSE", withExtension: "txt") { NSWorkspace.shared.open(file) }
    }
}
