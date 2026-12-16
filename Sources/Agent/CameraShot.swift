import AppKit
import AVFoundation

/// One photo, on request: a preview with a short countdown, then the camera is switched off.
/// Nothing is saved to disk.
@MainActor
final class CameraShot: NSObject, AVCapturePhotoCaptureDelegate {
    enum Problem: LocalizedError {
        case denied, unavailable

        var errorDescription: String? {
            self == .denied ? "Allow OpenClick to use the camera in Privacy & Security, then ask again."
                : "I couldn't use the camera."
        }
    }

    private var continuation: CheckedContinuation<Data, Error>?

    /// Returns a JPEG as base64. Cancelling the task (Esc) closes the camera without taking it.
    static func take() async throws -> String {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw Problem.denied }
        return try await CameraShot().run()
    }

    private func run() async throws -> String {
        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()
        session.sessionPreset = .photo
        guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input), session.canAddOutput(output) else { throw Problem.unavailable }
        session.addInput(input)
        session.addOutput(output)

        let size = NSSize(width: 480, height: 360)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.cornerRadius = 20
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        view.layer?.addSublayer(preview)
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 22, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 0, y: 14, width: size.width, height: 30)
        view.addSubview(label)
        panel.contentView = view
        panel.center()
        panel.orderFrontRegardless()

        // Starting the camera blocks for a moment, so it happens off the main thread.
        await Task.detached { session.startRunning() }.value
        defer {
            panel.close()
            Task.detached { session.stopRunning() }
        }
        for seconds in [3, 2, 1] {
            label.stringValue = "Photo in \(seconds) · Esc to cancel"
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let photo: Data = try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
        try Task.checkCancellation()
        NSSound(named: "Pop")?.play()
        return try Self.shrink(photo)
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor in
            if let data, error == nil { self.continuation?.resume(returning: data) }
            else { self.continuation?.resume(throwing: Problem.unavailable) }
            self.continuation = nil
        }
    }

    /// No bigger than 1280 on the long side: enough to read a label, cheap to send.
    private static func shrink(_ data: Data) throws -> String {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1280]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
        else { throw Problem.unavailable }
        return jpeg.base64EncodedString()
    }
}
