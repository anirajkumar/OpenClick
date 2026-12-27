import AppKit
import AVFoundation
import Combine
import SwiftUI
import Vision

/// Watches your eyes while OpenClick is awake, so "open this" knows what "this" is.
/// Pictures are turned into a dozen numbers and dropped at once: nothing is saved or sent.
@MainActor
final class GazeTracker {
    static let shared = GazeTracker()
    static let key = "OpenClickEyeTracking", modelKey = "OpenClickGazeModel"

    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
    static var model: GazeModel? {
        UserDefaults.standard.data(forKey: modelKey).flatMap { try? JSONDecoder().decode(GazeModel.self, from: $0) }
    }
    static var isReady: Bool { enabled && model != nil }

    private let camera = EyeCamera()
    private var watching: AnyCancellable?

    /// The camera is on only between "Hey Click" and going back to sleep.
    func follow(_ awake: Published<Bool>.Publisher) {
        watching = awake.removeDuplicates().sink { [weak self] on in
            guard let self else { return }
            if on && Self.isReady && AVCaptureDevice.authorizationStatus(for: .video) == .authorized { self.camera.start() } else { self.camera.stop() }
        }
    }

    func off() { camera.stop() }

    /// Clicks or opens what you are looking at. Returns what to say, or nil when it simply worked.
    func act(_ command: GazeCommand) async -> String? {
        guard let model = Self.model else { return "Calibrate eye tracking in Settings first." }
        guard AXIsProcessTrusted(), Safety.controlAllowed else { return "I'm not allowed to control the mouse and keyboard." }
        if PrivateApps.isInFront { return "That app is private, so I left it alone." }
        let ownCamera = !camera.isOn   // held key or typed: the camera wasn't on yet
        if ownCamera {
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return "I can't use the camera." }
            camera.start()
        }
        defer { if ownCamera { camera.stop() } }
        var seen: [[Double]] = []
        for _ in 0..<30 {
            seen = camera.recent(1.5)
            if seen.count >= 6 { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard seen.count >= 3, let spot = GazeModel.median(seen.compactMap { model.point($0) }) else { return "I can't see your eyes." }
        let things = Self.things(around: spot, reach: model.reach)
        guard let index = GazeModel.pick(spot, from: things.map(\.frame), reach: model.reach) else {
            GazeMark.flash(CGRect(x: spot.x - 30, y: spot.y - 30, width: 60, height: 60))
            return "I couldn't tell what you're looking at."
        }
        let thing = things[index]
        GazeMark.flash(thing.frame)
        // The same rules as a click by the AI: private apps are off limits, and Send, Delete or Pay ask first.
        let screen = CGDisplayBounds(CGMainDisplayID()).size   // the one it was calibrated on
        let scaling = ScreenScaling(pointSize: screen, imageSize: ScreenScaling.imageSize(for: screen))
        let centre = scaling.imagePoint(fromScreen: CGPoint(x: thing.frame.midX, y: thing.frame.midY))
        let click: ComputerAction = command == .open && thing.inFinder ? .doubleClick(centre) : .leftClick(centre)
        if PrivateApps.refuses(click, scaling: scaling) { return "That app is private, so I left it alone." }
        if let question = Safety.question(for: click, scaling: scaling, task: "") {
            guard await Safety.approve(question) else { return "Okay, I left it." }
        } else {
            try? await Task.sleep(nanoseconds: 350_000_000)   // long enough to see what was picked
        }
        if thing.canPress, !thing.inFinder, AXUIElementPerformAction(thing.element, kAXPressAction as CFString) == .success { return nil }
        do { _ = try ComputerActionExecutor().perform(click, scaling: scaling); return nil } catch { return error.localizedDescription }
    }

    private struct Thing { let element: AXUIElement, frame: CGRect, canPress: Bool, inFinder: Bool }

    /// Everything clickable near a spot: ask what is under it and under rings of points around it.
    private static func things(around spot: CGPoint, reach: CGFloat) -> [Thing] {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var points = [spot]
        for ring in 1...3 {
            for turn in 0..<8 {
                let angle = Double(turn) * .pi / 4, away = Double(reach) * Double(ring) / 3
                points.append(CGPoint(x: spot.x + cos(angle) * away, y: spot.y + sin(angle) * away))
            }
        }
        let deadline = Date().addingTimeInterval(0.6)
        var found: [Thing] = []
        for point in points where Date() < deadline {
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, var element = hit else { continue }
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            if pid == ProcessInfo.processInfo.processIdentifier { continue }
            let finder = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder"
            // The text or picture is usually inside the thing you can press.
            for _ in 0..<4 {
                var names: CFArray?
                AXUIElementCopyActionNames(element, &names)
                let actions = names as? [String] ?? []
                let role: String = value(element, kAXRoleAttribute) ?? ""
                let press = actions.contains(kAXPressAction)
                if press || actions.contains("AXOpen") || (finder && ["AXImage", "AXRow", "AXCell", "AXTextField"].contains(role)),
                   let frame = frame(of: element), frame.width < 900, frame.height < 500 {
                    if !found.contains(where: { $0.frame == frame }) { found.append(Thing(element: element, frame: frame, canPress: press, inFinder: finder && !press)) }
                    break
                }
                guard let parent: AXUIElement = value(element, kAXParentAttribute) else { break }
                element = parent
            }
        }
        return found
    }

    private static func value<T>(_ element: AXUIElement, _ name: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result as? T
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let p: AXValue = value(element, kAXPositionAttribute), let s: AXValue = value(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &origin), AXValueGetValue(s, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

/// The camera at about twelve looks a second, reduced to numbers about the eyes and head.
final class EyeCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "openclick.gaze.camera")
    private let lock = NSLock()
    private var readings: [(at: Date, features: [Double])] = []
    private var on = false, prepared = false
    private var lookedAt = Date.distantPast

    var isOn: Bool { lock.lock(); defer { lock.unlock() }; return on }

    func recent(_ seconds: TimeInterval) -> [[Double]] {
        lock.lock(); defer { lock.unlock() }
        return readings.filter { Date().timeIntervalSince($0.at) < seconds }.map(\.features)
    }

    func start() {
        lock.lock(); let was = on; on = true; readings = []; lock.unlock()
        guard !was else { return }
        queue.async { if self.prepare() { self.session.startRunning() } }
    }

    func stop() {
        lock.lock(); let was = on; on = false; readings = []; lock.unlock()
        if was { queue.async { self.session.stopRunning() } }
    }

    private func prepare() -> Bool {
        if prepared { return true }
        let output = AVCaptureVideoDataOutput()
        session.sessionPreset = .high
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        prepared = true
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(lookedAt) > 0.08, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        lookedAt = Date()
        guard let features = Self.features(pixels) else { return }
        lock.lock(); defer { lock.unlock() }
        guard on else { return }
        readings = readings.suffix(40) + [(Date(), features)]
    }

    /// Where each pupil sits in its eye, how open the eye is, and where and how the head is turned.
    private static func features(_ pixels: CVPixelBuffer) -> [Double]? {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels).perform([request])
        // With company, the nearest face is the one at the desk.
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let marks = face.landmarks else { return nil }
        let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        func eye(_ outline: VNFaceLandmarkRegion2D?, _ pupil: VNFaceLandmarkRegion2D?) -> [Double]? {
            guard let edge = outline?.pointsInImage(imageSize: size), let dot = pupil?.pointsInImage(imageSize: size).first,
                  let left = edge.map(\.x).min(), let right = edge.map(\.x).max(), let low = edge.map(\.y).min(), let high = edge.map(\.y).max(),
                  right > left, (high - low) / (right - left) > 0.12 else { return nil }   // a blink
            let width = right - left
            return [Double((dot.x - (left + right) / 2) / width), Double((dot.y - (low + high) / 2) / width), Double((high - low) / width)]
        }
        guard let left = eye(marks.leftEye, marks.leftPupil), let right = eye(marks.rightEye, marks.rightPupil) else { return nil }
        let box = face.boundingBox
        return left + right + [face.yaw?.doubleValue ?? 0, face.pitch?.doubleValue ?? 0, face.roll?.doubleValue ?? 0,
                               Double(box.midX), Double(box.midY), Double(box.width)]
    }
}

/// A ring around what was picked, so a wrong guess is seen and not just felt.
@MainActor
enum GazeMark {
    nonisolated static let orange = Color(red: 1.0, green: 0.55, blue: 0.2)
    private static var panel: NSPanel?

    static func flash(_ frame: CGRect) {
        panel?.close()
        let around = frame.insetBy(dx: -8, dy: -8), top = NSScreen.screens.first?.frame.maxY ?? 0
        let ring = NSPanel(contentRect: CGRect(x: around.minX, y: top - around.maxY, width: around.width, height: around.height),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ring.isReleasedWhenClosed = false
        ring.isOpaque = false
        ring.backgroundColor = .clear
        ring.level = .screenSaver
        ring.ignoresMouseEvents = true
        OwnWindows.hideFromAI(ring)
        ring.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        ring.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 10).strokeBorder(GazeMark.orange, lineWidth: 4))
        ring.orderFrontRegardless()
        panel = ring
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if panel === ring { ring.close(); panel = nil } }
    }
}

/// Nine dots, looked at one after the other.
@MainActor
final class GazeCalibration: ObservableObject {
    static let shared = GazeCalibration()
    static let spots: [CGPoint] = [0.5, 0.08, 0.92].flatMap { y in [0.5, 0.06, 0.94].map { CGPoint(x: $0, y: y) } }

    @Published fileprivate var index = -1
    @Published fileprivate var reading = false
    private var window: NSWindow?
    private var work: Task<Void, Never>?

    private final class Screen: NSWindow {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { GazeCalibration.shared.finish() }
    }

    func open(_ done: @escaping (String) -> Void) {
        guard window == nil else { return }
        work = Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { done("I can't use the camera. Allow it in System Settings, Privacy & Security, Camera."); return }
            guard let screen = NSScreen.screens.first else { return }
            let window = Screen(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.contentView = NSHostingView(rootView: GazeCalibrationView(calibration: self))
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            self.window = window
            let camera = EyeCamera()
            camera.start()
            defer { camera.stop(); finish() }
            index = -1
            var samples: [GazeModel.Sample] = []
            do {
                try await Task.sleep(nanoseconds: 3_500_000_000)   // time to read, and for the camera to start
                for (at, spot) in Self.spots.enumerated() {
                    index = at
                    let point = CGPoint(x: spot.x * screen.frame.width, y: spot.y * screen.frame.height)
                    try await Task.sleep(nanoseconds: 900_000_000)   // your eyes are still travelling
                    reading = true
                    try await Task.sleep(nanoseconds: 1_300_000_000)
                    reading = false
                    samples += camera.recent(1.2).map { ($0, point) }
                }
            } catch { done("Calibration cancelled."); return }
            guard let model = GazeModel.learn(samples), let data = try? JSONEncoder().encode(model) else {
                done("I couldn't see your eyes well enough. Sit facing the camera with light on your face, and try again.")
                return
            }
            guard model.error < 260 else {
                done("That wasn't accurate enough to use. Keep your head fairly still, with light on your face, and try again.")
                return
            }
            UserDefaults.standard.set(data, forKey: GazeTracker.modelKey)
            done("Ready. It is usually within about \(Int((model.error / 10).rounded()) * 10) points of where you look, so it works best on larger things.")
        }
    }

    fileprivate func finish() {
        work?.cancel()
        reading = false
        window?.close()
        window = nil
    }
}

private struct GazeCalibrationView: View {
    @ObservedObject var calibration: GazeCalibration

    var body: some View {
        GeometryReader { area in
            ZStack {
                Color.black.opacity(0.94)
                if calibration.index < 0 {
                    VStack(spacing: 10) {
                        Text("Look at each dot until it moves").font(.system(size: 30, weight: .bold))
                        Text("Sit as you normally do and keep your head fairly still. It takes about 20 seconds. Esc cancels.").font(.system(size: 16)).opacity(0.7)
                    }
                    .foregroundStyle(.white)
                } else {
                    let spot = GazeCalibration.spots[calibration.index]
                    Circle().fill(GazeMark.orange)
                        .frame(width: calibration.reading ? 16 : 34, height: calibration.reading ? 16 : 34)
                        .overlay(Circle().fill(.white).frame(width: 5, height: 5))
                        .position(x: spot.x * area.size.width, y: spot.y * area.size.height)
                        .animation(.easeInOut(duration: 0.5), value: calibration.index)
                        .animation(.easeInOut(duration: 0.3), value: calibration.reading)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Settings: eye tracking.
struct GazeFields: View {
    @AppStorage(GazeTracker.key) private var on = false
    @State private var ready = GazeTracker.model != nil
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Eye tracking", isOn: $on)
                .onChange(of: on) { now in
                    if !now { GazeTracker.shared.off() } else if !ready { calibrate() }
                }
            Text("Say “open this” or “click this” and look at it. The camera is on from “Hey Click” until it goes back to sleep. Pictures stay in memory for an instant and are never saved or sent. Works on your main screen.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if on {
                HStack {
                    Button(ready ? "Calibrate again" : "Calibrate") { calibrate() }
                    if ready { Button("Forget") { UserDefaults.standard.removeObject(forKey: GazeTracker.modelKey); GazeTracker.shared.off(); ready = false; status = "Forgotten." } }
                }
                if !ready { Text("Calibrate before you use it.").font(.system(size: 11)).foregroundStyle(.orange) }
            }
            if !status.isEmpty { Text(status).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func calibrate() {
        status = ""
        GazeCalibration.shared.open { status = $0; ready = GazeTracker.model != nil }
    }
}
