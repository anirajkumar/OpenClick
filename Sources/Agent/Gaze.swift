import CoreGraphics
import Foundation

/// "Open this" while looking at it. Numbers only; the camera lives in GazeTracker. Pure.
enum GazeCommand: Equatable {
    case open, click

    /// Only the bare phrase: "open this in Chrome" or "open this file and print it" is a task for the AI.
    static func parse(_ raw: String) -> GazeCommand? {
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let pattern = #"^(?:please )?(open|click|press|tap|select)(?: on)? (?:this|that)(?: one| app| file| folder| link| button| tab)?(?: please)?$"#
        guard text.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return text.contains("open") ? .open : .click
    }
}

/// Where on the screen you look, worked out from numbers describing your eyes and head.
/// Fitted to one person at one desk by looking at a few dots.
struct GazeModel: Codable, Equatable {
    typealias Sample = (features: [Double], point: CGPoint)

    let mean: [Double], spread: [Double], x: [Double], y: [Double]
    let middle: CGPoint
    /// How far off it was, in points, on dots it had not been fitted to.
    var error: Double = 0

    func point(_ features: [Double]) -> CGPoint? {
        guard features.count == mean.count else { return nil }
        let z = features.indices.map { (features[$0] - mean[$0]) / spread[$0] }
        return CGPoint(x: middle.x + zip(z, x).reduce(0) { $0 + $1.0 * $1.1 }, y: middle.y + zip(z, y).reduce(0) { $0 + $1.0 * $1.1 })
    }

    static func learn(_ samples: [Sample]) -> GazeModel? {
        let dots = Set(samples.map { [$0.point.x, $0.point.y] })
        guard dots.count >= 5, var model = fit(samples) else { return nil }
        // Leave each dot out in turn, and see how far off the rest would have put it.
        let misses: [Double] = dots.compactMap { dot in
            let held = samples.filter { [$0.point.x, $0.point.y] == dot }
            guard let other = fit(samples.filter { [$0.point.x, $0.point.y] != dot }),
                  let guess = median(held.compactMap { other.point($0.features) }) else { return nil }
            return hypot(guess.x - dot[0], guess.y - dot[1])
        }
        guard !misses.isEmpty else { return nil }
        model.error = misses.reduce(0, +) / Double(misses.count)
        return model
    }

    /// Ridge regression: with few dots, plain least squares would chase the noise.
    private static func fit(_ samples: [Sample], ridge: Double = 0.02) -> GazeModel? {
        guard let width = samples.first?.features.count, width > 0, samples.allSatisfy({ $0.features.count == width }) else { return nil }
        let n = Double(samples.count)
        let mean = (0..<width).map { i in samples.reduce(0) { $0 + $1.features[i] } / n }
        let spread = (0..<width).map { i in max((samples.reduce(0) { $0 + pow($1.features[i] - mean[i], 2) } / n).squareRoot(), 1e-6) }
        let middle = CGPoint(x: samples.reduce(0) { $0 + $1.point.x } / n, y: samples.reduce(0) { $0 + $1.point.y } / n)
        var a = [[Double]](repeating: [Double](repeating: 0, count: width + 2), count: width)
        for sample in samples {
            let z = (0..<width).map { (sample.features[$0] - mean[$0]) / spread[$0] }
            for i in 0..<width {
                for j in 0..<width { a[i][j] += z[i] * z[j] }
                a[i][width] += z[i] * (sample.point.x - middle.x)
                a[i][width + 1] += z[i] * (sample.point.y - middle.y)
            }
        }
        for i in 0..<width { a[i][i] += ridge * n }
        // Gauss-Jordan; the ridge keeps every pivot above zero.
        for i in 0..<width {
            let pivot = a[i][i]
            guard abs(pivot) > 1e-12 else { return nil }
            for k in i..<(width + 2) { a[i][k] /= pivot }
            for j in 0..<width where j != i {
                let factor = a[j][i]
                for k in i..<(width + 2) { a[j][k] -= factor * a[i][k] }
            }
        }
        return GazeModel(mean: mean, spread: spread, x: a.map { $0[width] }, y: a.map { $0[width + 1] }, middle: middle)
    }

    /// One blink or glance must not move it, so the middle value rather than the average.
    static func median(_ points: [CGPoint]) -> CGPoint? {
        guard !points.isEmpty else { return nil }
        return CGPoint(x: points.map(\.x).sorted()[points.count / 2], y: points.map(\.y).sorted()[points.count / 2])
    }

    /// How far from the spot to look for something to click: as far as it is usually off, within reason.
    var reach: CGFloat { min(max(CGFloat(error) * 1.3, 60), 220) }

    /// The thing nearest to where you look; of two equally near, the smaller. Nil when nothing is within reach.
    static func pick(_ point: CGPoint, from frames: [CGRect], reach: CGFloat) -> Int? {
        func far(_ r: CGRect) -> CGFloat { hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY)) }
        return frames.indices.filter { far(frames[$0]) <= reach }
            .min { (far(frames[$0]), frames[$0].width * frames[$0].height) < (far(frames[$1]), frames[$1].width * frames[$1].height) }
    }
}
