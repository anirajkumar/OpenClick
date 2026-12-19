import AppKit
import AVFoundation
import CoreImage
import Vision

/// Knows your face well enough to greet you instead of a stranger. It never unlocks anything:
/// Touch ID or your password still does that. Only numbers describing the face are kept, on this Mac.
enum OwnerFace {
    private static var file: URL { Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("face.bin") }

    static var isLearned: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func load() -> [VNFeaturePrintObservation] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? NSKeyedUnarchiver.unarchivedArrayOfObjects(ofClass: VNFeaturePrintObservation.self, from: data)) ?? []
    }

    static func save(_ prints: [VNFeaturePrintObservation]) -> Bool {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: prints, requiringSecureCoding: true) else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
    }

    static func forget() { try? FileManager.default.removeItem(at: file) }

    /// The description of the one face in a picture; nil for none or several.
    static func describe(_ pixels: CVPixelBuffer, box: CGRect) -> VNFeaturePrintObservation? {
        let image = CIImage(cvPixelBuffer: pixels)
        let size = image.extent.size
        let face = CGRect(x: box.minX * size.width, y: box.minY * size.height, width: box.width * size.width, height: box.height * size.height)
            .insetBy(dx: -box.width * size.width * 0.1, dy: -box.height * size.height * 0.1)
            .intersection(image.extent)
        guard let cut = CIContext().createCGImage(image, from: face) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cut).perform([request])
        return request.results?.first as? VNFeaturePrintObservation
    }

    static func distances(_ print: VNFeaturePrintObservation, to others: [VNFeaturePrintObservation]) -> [Float] {
        others.compactMap { other in
            var distance: Float = 0
            return (try? print.computeDistance(&distance, to: other)) == nil ? nil : distance
        }
    }

    /// Looks for up to twenty seconds and keeps ten views of your face.
    @MainActor
    static func learn(progress: @escaping (String) -> Void) async -> String {
        let camera = GuardCamera()
        guard await AVCaptureDevice.requestAccess(for: .video), camera.prepare() else { return "I can't use the camera." }
        camera.start()
        defer { camera.stop() }
        var views: [VNFeaturePrintObservation] = []
        for _ in 0..<20 where views.count < 10 {
            progress("Look at the camera and move your head a little… \(views.count) of 10")
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if let view = camera.faceNow() { views.append(view) }
        }
        guard views.count >= 6, save(views) else { return "I couldn't see one face clearly. Try in better light." }
        return "Got it. I'll know you when you come back."
    }
}
