import AVFoundation

/// Speaks short replies aloud so you don't have to watch the screen.
@MainActor
final class Speaker {
    static let shared = Speaker()
    static let enabledKey = "OpenClickSpeakReplies"
    static let voiceKey = "OpenClickVoiceID"

    static let providerKey = "OpenClickTTSProvider"   // "" = system voice
    static func voiceIDKey(_ p: TTSProvider) -> String { "OpenClickVoiceID_\(p.rawValue)" }

    private let synth = AVSpeechSynthesizer()
    private let words = SpokenWords()
    private var player: AVAudioPlayer?
    private var fetchTask: Task<Void, Never>?
    /// Last cloud-voice failure, shown in Settings (never contains the key or the text).
    private(set) var lastCloudError: String?

    private var cloud: (TTSProvider, String, String)? {
        guard let raw = UserDefaults.standard.string(forKey: Self.providerKey), let p = TTSProvider(rawValue: raw),
              let key = AppSettingsStorage.load(account: p.keyAccount), !key.isEmpty else { return nil }
        let voice = UserDefaults.standard.string(forKey: Self.voiceIDKey(p)) ?? p.defaultVoiceID
        return (p, voice, key)
    }

    var enabled: Bool { TalkMode.current() != .silent }

    /// `visitors`: heard by people who never saw that the offline voice is made by a computer, so it isn't used.
    func say(_ text: String, force: Bool = false, visitors: Bool = false) {
        guard enabled || force else { return }
        let chatty = TalkMode.current() == .talkative
        let line = SpokenText.shorten(text, limit: chatty ? 900 : 280, sentences: chatty ? 8 : 2)
        guard !line.isEmpty else { return }
        lastSpoken = line
        AppLog.write("said", line)
        stop()
        comparable = language(of: line) == nil && Locale.current.language.languageCode?.identifier == "en"
        if !visitors, let (voice, language) = offline(for: line) {
            speakOffline(line, voice, language)
            return
        }
        // Other languages go to the Mac's own voices; the cloud voices used here aren't set up for them.
        if language(of: line) == nil, let (provider, voice, _) = cloud, let clip = Self.clip(provider, voice, line),
           let saved = try? AVAudioPlayer(contentsOf: clip) {
            player = saved
            saved.play()
            return
        }
        if language(of: line) == nil, let (provider, voice, key) = cloud, let req = provider.request(text: line, voiceID: voice, apiKey: key) {
            fetching = true
            fetchTask = Task { [weak self] in
                defer { self?.fetching = false }
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                        throw NSError(domain: "tts", code: (resp as? HTTPURLResponse)?.statusCode ?? 0,
                                      userInfo: [NSLocalizedDescriptionKey: Self.reason(data)])
                    }
                    try Task.checkCancellation()
                    let p = try AVAudioPlayer(data: data)
                    self?.lastCloudError = nil
                    self?.player = p
                    p.play()
                } catch {
                    // Replaced by a newer line: URLSession reports that as its own error.
                    if Task.isCancelled { return }
                    // Fall back to the system voice so a reply is never silent.
                    self?.lastCloudError = "\(provider.title) failed (\((error as NSError).code)); used the system voice. \(error.localizedDescription)"
                    self?.speakSystem(line)
                }
            }
            return
        }
        speakSystem(line)
    }

    /// The offline voice, if it is chosen, downloaded and may read this line.
    private func offline(for line: String) -> (LocalVoice, String)? {
        guard UserDefaults.standard.string(forKey: Self.providerKey) == LocalVoice.engine, LocalVoiceEngine.supported,
              LocalVoiceModel.shared.state == .ready, !LocalVoice.looksMedical(line),
              let language = LocalVoice.language(for: line, chosen: language(of: line)) else { return nil }
        return (LocalVoice(rawValue: UserDefaults.standard.string(forKey: LocalVoice.key) ?? "") ?? .female, language)
    }

    /// Sentence by sentence: each is made while the one before it plays.
    private func speakOffline(_ line: String, _ voice: LocalVoice, _ language: String) {
        let parts = LocalVoice.pieces(line)
        guard !parts.isEmpty else { return }
        let total = Double(parts.reduce(0) { $0 + $1.count })
        reading = (0, 0)
        fetchTask = Task { [weak self] in
            var said = 0
            var next = Self.make(parts[0], voice, language)
            for (index, part) in parts.enumerated() {
                let sound = await withTaskCancellationHandler { try? await next.value } onCancel: { [next] in next.cancel() }
                guard let self, !Task.isCancelled else { return }
                guard let sound, let p = try? AVAudioPlayer(data: sound), p.play() else {
                    self.reading = nil
                    self.speakSystem(parts[index...].joined(separator: " "))   // the rest, so nothing goes unsaid
                    return
                }
                self.player = p
                self.reading = (Double(said) / total, Double(part.count) / total)
                said += part.count
                if index + 1 < parts.count { next = Self.make(parts[index + 1], voice, language) }
                while p.isPlaying {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    if Task.isCancelled { next.cancel(); return }
                }
                self.reading = (Double(said) / total, 0)   // a finished player starts again from 0
            }
            self?.reading = nil
        }
    }

    private static func make(_ text: String, _ voice: LocalVoice, _ language: String) -> Task<Data, Error> {
        Task.detached { try await LocalVoiceEngine.shared.sound(text, language: language, voice: voice) }
    }

    private static func clip(_ provider: TTSProvider, _ voice: String, _ line: String) -> URL? {
        OfflineVoice.fileName(provider: provider.rawValue, voice: voice, line: line).map {
            Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("voice", isDirectory: true).appendingPathComponent($0)
        }
    }

    /// Fetches any missing offline phrase in the chosen cloud voice. Only the fixed phrases are sent.
    func saveOfflineClips() {
        guard let (provider, voice, key) = cloud else { return }
        Task {
            for line in OfflineVoice.lines {
                guard let file = Self.clip(provider, voice, line), !FileManager.default.fileExists(atPath: file.path),
                      let request = provider.request(text: line, voiceID: voice, apiKey: key) else { continue }
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200, (try? AVAudioPlayer(data: data)) != nil else { return }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        }
    }

    /// Plays a short sample in a voice from Settings. Returns a message if it could not.
    func preview(_ provider: TTSProvider, voice: CloudVoice, apiKey: String) async -> String? {
        stop()
        let samples = ["hi": "नमस्ते, मैं ओपनक्लिक हूँ।", "es": "Hola, soy OpenClick.", "fr": "Bonjour, je suis OpenClick.",
                       "de": "Hallo, ich bin OpenClick.", "te": "నమస్తే, నేను ఓపెన్‌క్లిక్."]
        let text = voice.language.flatMap { samples[$0] } ?? "Hi, I'm OpenClick. How does this sound?"
        guard let request = provider.request(text: text, voiceID: voice.id, apiKey: apiKey, language: voice.language) else {
            return "Add the \(provider.title) API key first."
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { return "Couldn't play that voice (HTTP \(code)). " + Self.reason(data) }
            stop()
            player = try AVAudioPlayer(data: data)
            player?.play()
            return nil
        } catch {
            return "Couldn't play that voice. Check your connection."
        }
    }

    /// The provider's own explanation of an error, trimmed for display. Shown, never logged.
    private static func reason(_ data: Data) -> String {
        String(String(decoding: data, as: UTF8.self).prefix(160))
    }

    private func language(of line: String) -> String? {
        CloudSpeech.voiceLanguage(for: line, selected: CloudSpeech.selected(UserDefaults.standard.string(forKey: CloudSpeech.languageKey) ?? ""))
    }

    /// How far through the last line the voice is, 0 to 1.
    var progress: Double {
        if fetching { return 0 }
        if let reading {
            let part = player.map { $0.duration > 0 ? $0.currentTime / $0.duration : 0 } ?? 0
            return reading.done + reading.share * part
        }
        if let player, player.isPlaying, player.duration > 0 { return player.currentTime / player.duration }
        return synth.isSpeaking ? words.progress : 1
    }

    private func speakSystem(_ line: String) {
        words.progress = 0
        synth.delegate = words
        let utterance = AVSpeechUtterance(string: line)
        utterance.voice = language(of: line).flatMap { code in
            AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(code + "-") }
                .max { $0.quality.rawValue < $1.quality.rawValue }
        } ?? Self.bestVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        cut = false
        synth.speak(utterance)
    }

    /// "No no!" in the Mac's own voice: made once, then replayed. No network, even with a cloud voice chosen.
    func sayNoNo() {
        stop()
        guard enabled else { return }
        guard let clip = Self.noNoClip(), let p = try? AVAudioPlayer(contentsOf: clip) else { return }
        player = p
        p.play()
    }

    /// The saved sound, also sent to the phone remote. Remade only if you pick another system voice.
    static func noNoClip() -> URL? {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenClick", isDirectory: true)
        let voice = bestVoice()
        let clip = folder.appendingPathComponent("nono-\(voice?.identifier ?? "default").wav")
        if FileManager.default.fileExists(atPath: clip.path) { return clip }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for arguments in [voice.map { ["-v", $0.name] } ?? [], []] {   // without -v if `say` doesn't know the name
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            process.arguments = arguments + ["--data-format=LEI16@22050", "-o", clip.path, "No no!"]
            guard (try? process.run()) != nil else { return nil }
            process.waitUntilExit()
            if process.terminationStatus == 0 { return clip }
        }
        return nil
    }

    /// True while speaking, or while a cloud voice is still being fetched (so the mic ignores the gap).
    var isSpeaking: Bool { (synth.isSpeaking && !cut) || (player?.isPlaying ?? false) || fetching || reading != nil }
    /// While the offline voice reads: the share of the line already said, and that of the sentence playing.
    private var reading: (done: Double, share: Double)?
    private var fetching = false
    /// Told to stop; the system voice may report itself as speaking a moment longer.
    private var cut = false
    /// `lastSpoken` is what is being said, in the language the microphone is listened to in, so an echo can be told from you.
    private(set) var comparable = false
    /// The last thing said, for "repeat that". Kept in memory only.
    private(set) var lastSpoken = ""

    /// Goes up whenever speech is cut off, so a longer reading knows to end.
    private(set) var stops = 0

    func stop() {
        stops += 1
        cut = true
        comparable = false
        fetchTask?.cancel(); fetchTask = nil; fetching = false; reading = nil
        player?.stop(); player = nil
        synth.stopSpeaking(at: .immediate)
    }

    /// Prefers the highest-quality installed voice for the system language (Premium > Enhanced >
    /// default), skipping novelty voices. Download better ones in System Settings > Accessibility >
    /// Spoken Content > System Voice > Manage Voices.
    private static func bestVoice() -> AVSpeechSynthesisVoice? {
        if let id = UserDefaults.standard.string(forKey: voiceKey), !id.isEmpty,
           let chosen = AVSpeechSynthesisVoice(identifier: id) { return chosen }
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let prefix = String(language.prefix(2))
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix(prefix) && !$0.identifier.contains("speech.synthesis.voice")
        }
        let best = candidates.max { a, b in
            if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue < b.quality.rawValue }
            // Same quality: prefer an exact regional match (e.g. en-IN over en-US).
            return (a.language == language ? 1 : 0) < (b.language == language ? 1 : 0)
        }
        return best ?? AVSpeechSynthesisVoice(language: language)
    }

    /// Installed voices for the system language (novelty voices skipped), best quality first.
    static func availableVoices() -> [AVSpeechSynthesisVoice] {
        let prefix = String(AVSpeechSynthesisVoice.currentLanguageCode().prefix(2))
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) && !$0.identifier.contains("speech.synthesis.voice") }
            .sorted { a, b in
                a.quality.rawValue != b.quality.rawValue ? a.quality.rawValue > b.quality.rawValue : a.name < b.name
            }
    }

    static func label(for voice: AVSpeechSynthesisVoice) -> String {
        let tier = voice.quality == .premium ? " (Premium)" : voice.quality == .enhanced ? " (Enhanced)" : ""
        return "\(voice.name) · \(voice.language)\(tier)"
    }
}

/// Where the Mac's own voice has got to.
private final class SpokenWords: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    var progress = 0.0

    func speechSynthesizer(_ synth: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        progress = Double(range.location + range.length) / Double(max((utterance.speechString as NSString).length, 1))
    }
}
