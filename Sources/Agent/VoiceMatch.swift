import Foundation

/// Is that the owner talking? Sound and numbers only; the model lives in VoiceID. Pure.
enum VoiceMatch {
    static let rate = 16_000

    /// The last thing said in `samples`: from the end, skipping silence, back to a pause over `pause` seconds.
    /// A longer pause takes in the "Hey Click" before a command: more voice to judge by.
    static func utterance(_ samples: [Float], pause: Double = 1.2) -> [Float] {
        let size = rate * 3 / 100   // 30 ms
        let frames = stride(from: 0, to: samples.count, by: size).map { samples[$0..<min($0 + size, samples.count)] }
        let levels = frames.map { frame in (frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count)).squareRoot() }
        // Loudness is judged against the last few seconds only, as it is when learning: a cough ten
        // seconds ago must not make your words count as silence.
        let floor = max(0.006, (levels.suffix(133).max() ?? 0) * 0.12)
        var kept: [Int] = [], quiet = 0
        for index in frames.indices.reversed() {
            if levels[index] >= floor { kept.append(index); quiet = 0 } else if !kept.isEmpty { quiet += 1 }
            if quiet > Int(pause / 0.03) || kept.count >= 10 * rate / size { break }
        }
        // The soft sounds inside a word or between two words belong to it: "Hey Click" is two short
        // bursts, and without what lies between them there is too little to tell a voice by.
        var span: [Int] = []
        for index in kept.reversed() {
            if let last = span.last, index - last <= 10 { span += (last + 1)..<index }
            span.append(index)
        }
        return span.flatMap { frames[$0] }
    }

    /// Down to 16 kHz by averaging; good enough to tell voices apart.
    static func resample(_ samples: [Float], from source: Int) -> [Float] {
        guard source != rate, source > 0, !samples.isEmpty else { return samples }
        let step = Double(source) / Double(rate)
        return (0..<Int(Double(samples.count) / step)).map { index in
            let start = Int(Double(index) * step)
            let end = min(samples.count, max(start + 1, Int(Double(index + 1) * step)))
            return samples[start..<end].reduce(0, +) / Float(end - start)
        }
    }

    /// How alike your own three readings were: the measure of what "you" sounds like on this Mac.
    static func consistency(_ prints: [[Float]]) -> Float {
        let pairs = prints.indices.flatMap { i in prints.indices.dropFirst(i + 1).map { similarity(prints[i], prints[$0]) } }
        return pairs.min() ?? 0.67
    }

    /// Readings of one person in one room agree far better than this. Below it, something else
    /// got into the recording (a call, a TV, another person) and it can't be used.
    static let usable: Float = 0.45

    /// Your readings: three sentences, then three short "Hey Click"s (recordings made before that have none).
    /// How alike counts as you is measured from them: a bit under what your own readings score against
    /// each other, within bounds, so it fits your voice, microphone and room.
    struct Profile {
        /// The most ever asked of you. Your own commands score 0.46 to 0.75 depending on the day, the room and
        /// how far away you sit; other voices mostly stay under 0.42. Asking more locks you out of your own Mac.
        static let most: Float = 0.42

        let sentences: [[Float]], wake: [[Float]]

        init(_ prints: [[Float]]) {
            sentences = Array(prints.prefix(3))
            wake = Array(prints.dropFirst(3))
        }

        private static func mean(_ heard: [Float], _ prints: [[Float]]) -> Float {
            prints.isEmpty ? 0 : prints.map { similarity($0, heard) }.reduce(0, +) / Float(prints.count)
        }
        private static func best(_ heard: [Float], _ prints: [[Float]]) -> Float { prints.map { similarity($0, heard) }.max() ?? 0 }
        private static func without<T>(_ index: Int, _ list: [T]) -> [T] { list.enumerated().filter { $0.offset != index }.map(\.element) }

        /// A second of speech says little about a voice, and the model scores it quite unlike a sentence.
        /// So a short phrase is held against your short readings and gets its own line.
        func judge(_ heard: [Float], speechCount: Int) -> (score: Float, limit: Float) {
            if speechCount < VoiceMatch.brief, wake.count > 1 {
                let all = sentences + wake
                let own = wake.indices.map { Self.best(wake[$0], Self.without(sentences.count + $0, all)) }.min() ?? 0
                return (Self.best(heard, all), min(Self.most, max(0.30, own - 0.2)))
            }
            let own = sentences.count > 1 ? sentences.indices.map { Self.mean(sentences[$0], Self.without($0, sentences)) }.min() ?? 0 : 0.67
            return (Self.mean(heard, sentences), min(Self.most, max(0.35, own - 0.2)))
        }
    }

    /// `cantCheck`: your voice was learned, but there is nothing usable to compare with right now.
    enum Verdict: Equatable { case you, unsure, someoneElse, cantCheck }

    /// "Hey Click" alone is a fraction of a second, too little to tell two people apart. So it only has to
    /// be not clearly someone else to wake; the command that follows is what must be your voice.
    /// The same goes for a word or two said right after a command that was yours.
    static func wakes(score: Float, limit: Float) -> Bool { score >= limit - 0.12 }

    /// Under this much speech the score says little: the owner's own "Hey Click" (0.4 s) has scored 0.21.
    static let brief = rate * 3 / 2

    /// Whether "Hey Click" wakes it. A brief one always does, whoever says it: turning it away on half a second
    /// of voice locked the owner out. Nothing is done until the command after it is checked as yours.
    /// Only "Hey Click" inside longer speech (a conversation, a film) has enough voice to be refused.
    static func wakeVerdict(score: Float, limit: Float, speechCount: Int) -> Verdict {
        speechCount < brief || wakes(score: score, limit: limit) ? .you : .someoneElse
    }

    /// Just under the line may be you through noise: ask, don't guess.
    static func verdict(score: Float, limit: Float) -> Verdict {
        score >= limit ? .you : score >= limit - 0.07 ? .unsure : .someoneElse
    }

    /// Reading aloud: has it been said? Once you have spoken, a pause ends it; nobody is cut off mid-sentence.
    struct Listen {
        let least: Double, pause: Double
        private var spoken = 0.0, quiet = 0.0, waited = 0.0

        init(least: Double, pause: Double) { self.least = least; self.pause = pause }

        enum State { case going, done, nothing }

        /// Call every `step` seconds with whether a voice is heard now.
        mutating func tick(loud: Bool, step: Double = 0.1) -> State {
            waited += step
            if loud { spoken += step; quiet = 0 } else if spoken > 0 { quiet += step }
            if spoken >= least, quiet >= pause { return .done }
            if spoken == 0, waited >= 10 { return .nothing }
            if quiet >= 4 { return .nothing }           // a cough, then silence
            return waited >= 20 ? (spoken >= least ? .done : .nothing) : .going
        }
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, aa: Float = 0, bb: Float = 0
        for i in a.indices { dot += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i] }
        let length = (aa * bb).squareRoot()
        return length > 0 ? dot / length : 0
    }
}
