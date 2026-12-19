import Foundation

/// Is that the owner talking? Sound and numbers only; the model lives in VoiceID. Pure.
enum VoiceMatch {
    static let rate = 16_000

    /// The last thing said in `samples`: from the end, skipping silence, back to a pause over 1.2 s.
    static func utterance(_ samples: [Float]) -> [Float] {
        let size = rate * 3 / 100   // 30 ms
        let frames = stride(from: 0, to: samples.count, by: size).map { samples[$0..<min($0 + size, samples.count)] }
        let levels = frames.map { frame in (frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count)).squareRoot() }
        let floor = max(0.006, (levels.max() ?? 0) * 0.12)
        var kept: [Int] = [], quiet = 0
        for index in frames.indices.reversed() {
            if levels[index] >= floor { kept.append(index); quiet = 0 } else if !kept.isEmpty { quiet += 1 }
            if quiet > 40 || kept.count >= 10 * rate / size { break }
        }
        return kept.reversed().flatMap { frames[$0] }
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

    /// How alike counts as you. A short "Hey Click" says less about a voice, so it gets more room.
    static func limit(speechCount: Int) -> Float { speechCount >= rate * 2 ? 0.45 : 0.35 }

    enum Verdict: Equatable { case you, unsure, someoneElse }

    /// Just under the line is more likely you through noise than a stranger: ask, don't guess.
    static func verdict(score: Float, speechCount: Int) -> Verdict {
        let limit = limit(speechCount: speechCount)
        return score >= limit ? .you : score >= limit - 0.1 ? .unsure : .someoneElse
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, aa: Float = 0, bb: Float = 0
        for i in a.indices { dot += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i] }
        let length = (aa * bb).squareRoot()
        return length > 0 ? dot / length : 0
    }
}
