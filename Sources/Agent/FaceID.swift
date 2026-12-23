import AppKit
import AVFoundation
import CoreImage
import CoreML
import CryptoKit
import Security
import SwiftUI
import Vision

/// Numbers describing you, encrypted in a private file with a key held in your Keychain.
struct SecureNumbers {
    let file: String, service: String, account: String
    var older: [String] = []

    private var folder: URL { Memory.defaultFile.deletingLastPathComponent() }
    private var path: URL { folder.appendingPathComponent(file) }
    private var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    var exists: Bool { FileManager.default.fileExists(atPath: path.path) }

    func load() -> [[Float]] {
        guard let data = try? Data(contentsOf: path), let key = key() else { return [] }
        return FaceVault.open(data, key: key) ?? []
    }

    func save(_ numbers: [[Float]]) -> Bool {
        forget()   // also the files earlier builds wrote, and the old key
        let key = SymmetricKey(size: .bits256)
        guard AppSettingsStorage.save(key.withUnsafeBytes { Data($0) }.base64EncodedString(), account: service),
              let data = FaceVault.seal(numbers, key: key) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Read back: what can't be loaded again is not learned.
        return FileManager.default.createFile(atPath: path.path, contents: data, attributes: [.posixPermissions: 0o600])
            && load() == numbers
    }

    func forget() {
        SecItemDelete(keyQuery as CFDictionary)
        AppSettingsStorage.delete(account: service)
        for name in [file] + older {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// The key lives in the encrypted settings, so macOS has one thing to ask about, not one for each file.
    private func key() -> SymmetricKey? {
        if let saved = AppSettingsStorage.load(account: service) { return Data(base64Encoded: saved).map { SymmetricKey(data: $0) } }
        // Refused just now: asking for another entry would only bring up a second question.
        if AppSettingsStorage.isLocked { return nil }
        // Earlier builds gave each file its own entry. Read it one last time and keep a copy where the others are.
        var query = keyQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        AppSettingsStorage.save(data.base64EncodedString(), account: service)
        return SymmetricKey(data: data)
    }
}

/// Knows your face well enough to greet you instead of a stranger. It never unlocks anything:
/// Touch ID or your password still does that. Only numbers describing the face are kept,
/// encrypted on this Mac with a key held in your Keychain.
enum OwnerFace {
    private static let store = SecureNumbers(file: "face.enc", service: "com.openclick.app.face", account: "face-key",
                                             older: ["face.json", "face.bin"])

    static var isLearned: Bool { store.exists }
    /// Readings made with the other method can't be compared, so they count as not learned.
    static func load() -> [[Float]] { store.load().filter { ($0.count == 512) == (model != nil) } }

    /// A face-recognition model (AuraFace v1, Apache-2.0), used when it is installed. Without it,
    /// faces are compared as pictures, which light and background can fool.
    static var modelFolder: URL { Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("auraface_v1.mlmodelc") }
    private static let model: MLModel? = try? MLModel(contentsOf: modelFolder)
    static var usesModel: Bool { model != nil }

    /// 512 numbers for the one face in `image`, turned upright and scaled by its eyes, nose and mouth.
    private static func identify(_ image: CGImage, near box: CGRect) -> [Float]? {
        guard let model else { return nil }
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let size = CGSize(width: image.width, height: image.height)
        guard let face = request.results?.max(by: { $0.boundingBox.intersection(box).width < $1.boundingBox.intersection(box).width }),
              let marks = face.landmarks, let left = marks.leftEye, let right = marks.rightEye, let nose = marks.nose,
              let lips = marks.outerLips else { return nil }
        func middle(_ region: VNFaceLandmarkRegion2D) -> CGPoint {
            let points = region.pointsInImage(imageSize: size)
            return CGPoint(x: points.reduce(0) { $0 + $1.x } / CGFloat(max(points.count, 1)), y: points.reduce(0) { $0 + $1.y } / CGFloat(max(points.count, 1)))
        }
        let eyes = [middle(left), middle(right)].sorted { $0.x < $1.x }
        let mouth = lips.pointsInImage(imageSize: size)
        guard let mouthLeft = mouth.min(by: { $0.x < $1.x }), let mouthRight = mouth.max(by: { $0.x < $1.x }),
              let turn = FaceMatch.alignment([eyes[0], eyes[1], middle(nose), mouthLeft, mouthRight]) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 112 * 112 * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 112, height: 112, bitsPerComponent: 8, bytesPerRow: 448,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.concatenate(turn)
            context.draw(image, in: CGRect(origin: .zero, size: size))
            return true
        }
        guard drawn, let input = try? MLMultiArray(shape: [1, 3, 112, 112], dataType: .float32) else { return nil }
        let values = input.dataPointer.bindMemory(to: Float.self, capacity: 3 * 112 * 112)
        for index in 0..<(112 * 112) {
            for channel in 0..<3 { values[channel * 112 * 112 + index] = Float(pixels[index * 4 + channel]) / 127.5 - 1 }
        }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["data": input]),
              let found = try? model.prediction(from: provider).featureValue(for: "embedding")?.multiArrayValue, found.count == 512 else { return nil }
        let numbers = (0..<512).map { found[$0].floatValue }
        let length = numbers.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? numbers.map { $0 / length } : nil
    }
    static func save(_ views: [[Float]]) -> Bool { store.save(views) }
    static func forget() { store.forget() }

    /// The numbers describing the face inside `box`.
    static func describe(_ pixels: CVPixelBuffer, box: CGRect) -> [Float]? {
        let image = CIImage(cvPixelBuffer: pixels)
        if usesModel { return CIContext().createCGImage(image, from: image.extent).flatMap { identify($0, near: box) } }
        let size = image.extent.size
        let face = CGRect(x: box.minX * size.width, y: box.minY * size.height, width: box.width * size.width, height: box.height * size.height)
            .insetBy(dx: -box.width * size.width * 0.1, dy: -box.height * size.height * 0.1)
            .intersection(image.extent)
        guard let cut = CIContext().createCGImage(image, from: face) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cut).perform([request])
        guard let found = request.results?.first as? VNFeaturePrintObservation, found.elementType == .float else { return nil }
        return found.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}

/// The guided "show me your face" window: straight, left, right, up, down.
@MainActor
final class FaceLearner: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = FaceLearner()
    static let steps = [("Look straight at the camera", "face.smiling"),
                        ("Turn your head a little to one side", "arrow.left"),
                        ("Now turn to the other side", "arrow.right"),
                        ("Lift your chin a little", "arrow.up"),
                        ("Lower your chin a little", "arrow.down")]
    nonisolated static let perStep = 3

    @Published private(set) var step = 0
    @Published private(set) var taken = 0
    @Published private(set) var message = ""
    @Published private(set) var finished = false
    private(set) var camera: GuardCamera?
    private var window: NSWindow?
    private var work: Task<Void, Never>?
    private var done: ((String) -> Void)?

    func open(done: @escaping (String) -> Void) {
        close()
        self.done = done
        step = 0; taken = 0; finished = false; message = ""
        work = Task {
            let camera = GuardCamera(every: 0.25)
            guard await AVCaptureDevice.requestAccess(for: .video), camera.prepare() else { done("I can't use the camera."); return }
            guard !Task.isCancelled else { return }
            self.camera = camera
            camera.start()
            show()
            await learn(camera)
        }
    }

    private func show() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Learn my face"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(NSWindow.Level.floating.rawValue + 1)   // always above the floating main window
        window.delegate = self
        window.contentView = NSHostingView(rootView: FaceLearnView(learner: self))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    private func learn(_ camera: GuardCamera) async {
        var views: [[Float]] = []
        var firstSide = 0.0
        for index in Self.steps.indices {
            step = index
            try? await Task.sleep(nanoseconds: 1_500_000_000)   // time to move
            var count = 0, waited = 0.0
            while count < Self.perStep {
                if Task.isCancelled { return }
                // Turns are checked; if the camera can't tell after a while, take what it sees.
                let yaw = camera.yaw
                let posed: Bool
                switch index {
                case 0: posed = abs(yaw) < 0.25
                case 1: posed = abs(yaw) > 0.2
                case 2: posed = abs(yaw) > 0.2 && yaw * firstSide <= 0
                default: posed = true
                }
                if posed || waited > 6, let view = camera.faceNow() {
                    if index == 1 { firstSide = yaw }
                    views.append(view)
                    count += 1
                    taken = views.count
                    NSSound(named: "Tink")?.play()
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
                waited += 0.5
                if waited > 20 { finish("I couldn't see one face clearly. Try in better light, on your own."); return }
            }
        }
        finish(OwnerFace.save(views) ? "Got it. I'll know you when you come back." : "I couldn't save your face. Please try again.")
    }

    private func finish(_ text: String) {
        message = text
        finished = true
        camera?.stop()
        done?(text); done = nil
    }

    func close() {
        work?.cancel(); work = nil
        camera?.stop(); camera = nil
        window?.delegate = nil
        window?.close(); window = nil
        done = nil
    }

    func windowWillClose(_ notification: Notification) {
        done?("Stopped. Your face was not changed."); done = nil
        window = nil
        close()
    }
}

struct FaceLearnView: View {
    @ObservedObject var learner: FaceLearner

    var body: some View {
        let step = FaceLearner.steps[learner.step]
        let total = FaceLearner.steps.count * FaceLearner.perStep
        VStack(spacing: 18) {
            ZStack {
                Color.black
                if let session = learner.camera?.session, !learner.finished { CameraPreview(session: session) }
                if learner.finished { Image(systemName: "checkmark.circle.fill").font(.system(size: 80)).foregroundStyle(PanelStyle.gradient) }
            }
            .frame(width: 320, height: 320)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 8))
            .overlay(Circle().trim(from: 0, to: Double(learner.taken) / Double(total))
                .stroke(PanelStyle.gradient, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: learner.taken))
            Label(learner.finished ? learner.message : step.0, systemImage: learner.finished ? "lock.fill" : step.1)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
            Text("Only you in the picture. Numbers describing your face stay on this Mac; no photos are kept.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(learner.finished ? "Done" : "Cancel") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut(learner.finished ? .defaultAction : .cancelAction)
        }
        .padding(28)
        .frame(width: 520, height: 560)
        .environment(\.colorScheme, .dark)
        .background(Color(red: 0.09, green: 0.07, blue: 0.12))
    }
}

/// The live picture, mirrored like a mirror.
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.connection?.automaticallyAdjustsVideoMirroring = false
        layer.connection?.isVideoMirrored = true
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
