import AppKit
import AVFoundation

/// A live preview that stays open until you close it. A picture is taken only when you ask
/// something; nothing is sent otherwise, and nothing is saved to disk.
@MainActor
final class CameraShot: NSObject, AVCapturePhotoCaptureDelegate {
    static let shared = CameraShot()

    enum Problem: LocalizedError {
        case denied, unavailable

        var errorDescription: String? {
            self == .denied ? "Allow OpenClick to use the camera in Privacy & Security, then ask again."
                : "I couldn't use the camera."
        }
    }

    private var continuation: CheckedContinuation<Data, Error>?
    private var session: AVCaptureSession?
    private var output = AVCapturePhotoOutput()
    private var panel: NSPanel?
    private let label = NSTextField(labelWithString: "")
    private static let hint = "Ask me anything · say “close the camera”"

    var isOpen: Bool { panel != nil }

    func open() async throws {
        guard !isOpen else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw Problem.denied }
        let session = AVCaptureSession()
        output = AVCapturePhotoOutput()
        session.sessionPreset = .photo
        guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input), session.canAddOutput(output) else { throw Problem.unavailable }
        session.addInput(input)
        session.addOutput(output)

        let size = NSSize(width: 400, height: 300)
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let panel = NSPanel(contentRect: NSRect(x: visible.maxX - size.width - 20, y: visible.minY + 20, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.cornerRadius = 20
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        view.layer?.addSublayer(preview)
        // Show the scene the right way round (writing reads correctly), in the preview and the photo.
        for connection in [preview.connection, output.connection(with: .video)].compactMap({ $0 }) where connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        label.font = .systemFont(ofSize: 14, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 0, y: 10, width: size.width, height: 22)
        label.stringValue = Self.hint
        view.addSubview(label)
        let button = NSButton(title: "✕", target: self, action: #selector(close))
        button.frame = NSRect(x: size.width - 40, y: size.height - 36, width: 30, height: 26)
        view.addSubview(button)
        panel.contentView = view
        panel.orderFrontRegardless()
        self.panel = panel
        self.session = session
        // Starting the camera blocks for a moment, so it happens off the main thread.
        await Task.detached { session.startRunning() }.value
    }

    @objc func close() {
        panel?.close()
        panel = nil
        if let session { Task.detached { session.stopRunning() } }
        session = nil
    }

    /// Photos as base64 JPEGs: one, or a few a second apart to follow movement.
    func take(count: Int = 1, countdown: Int = 0) async throws -> [String] {
        try await open()
        defer { label.stringValue = Self.hint }
        for seconds in stride(from: countdown, to: 0, by: -1) {
            label.stringValue = "Photo in \(seconds)"
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        var frames: [String] = []
        for index in 0..<count {
            if count > 1 { label.stringValue = "Watching \(index + 1) of \(count)" }
            if index > 0 { try await Task.sleep(nanoseconds: 1_000_000_000) }
            guard isOpen else { throw CancellationError() }
            let photo: Data = try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            }
            try Task.checkCancellation()
            frames.append(try Self.shrink(photo))
        }
        NSSound(named: "Pop")?.play()
        return frames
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
