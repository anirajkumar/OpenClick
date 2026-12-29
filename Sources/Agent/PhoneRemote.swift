import AppKit
import CoreImage.CIFilterBuiltins
import Network
import Security
import Speech

/// Lets your iPhone send commands to this Mac over your own Wi-Fi. Off unless you switch it on.
/// Every command needs the secret token in the link; only local-network addresses are accepted.
@MainActor
final class PhoneRemote: ObservableObject {
    static let shared = PhoneRemote()
    static let enabledKey = "OpenClickPhoneRemote"
    static let secureKey = "OpenClickPhoneRemoteHTTPS"
    static let screenKey = "OpenClickPhoneRemoteScreen"
    static let nameKey = "OpenClickPhoneRemoteName"
    private static let tokenAccount = "phone_remote_token"
    private var name: LocalName?
    private var host = ""
    private var address: String?
    private var secure = false
    static var certificateFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenClick/remote-tls", isDirectory: true)
    }
    /// Tried in order: another program may already hold the first.
    private static let ports: [UInt16] = [8766, 8767, 47615, 47616]
    private var port: UInt16 = 8766

    @Published private(set) var link: String?
    @Published private(set) var problem: String?
    private var listener: NWListener?
    private var door = RemoteDoor()
    private let mouse = ComputerActionExecutor()
    private var recognition: SFSpeechRecognitionTask?

    /// Set by the window controller.
    var onCommand: ((String) -> Void)?
    var onStop: () -> String = { "" }
    var onStart: () -> String = { "" }
    var status: () -> String = { "" }

    private var token: String {
        if let saved = AppSettingsStorage.load(account: Self.tokenAccount), !saved.isEmpty { return saved }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return "" }
        let new = bytes.map { String(format: "%02x", $0) }.joined()
        AppSettingsStorage.save(new, account: Self.tokenAccount)
        return new
    }

    func startIfEnabled() { setEnabled(UserDefaults.standard.bool(forKey: Self.enabledKey)) }

    /// A new secret: any phone with the old link is shut out.
    func resetLink() {
        AppSettingsStorage.delete(account: Self.tokenAccount)
        if listener != nil { publishLink() }
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        listener?.cancel()
        listener = nil
        link = nil
        problem = nil
        name = nil
        guard on else { return }
        guard let address = Self.localAddress() else {
            problem = "Connect this Mac to Wi-Fi first."
            return
        }
        self.address = address
        host = RemoteName.host(UserDefaults.standard.string(forKey: Self.nameKey) ?? "")
        name = LocalName(host, address: address)
        // On unless you turned it off: over plain HTTP the secret in the link can be read off the Wi-Fi.
        secure = UserDefaults.standard.object(forKey: Self.secureKey) as? Bool ?? true
        listen(portIndex: 0)
    }

    /// Another Wi-Fi, or back after none: the name must lead to this Mac's new address. The listener takes
    /// connections on every address, so it keeps running, with the same port and link.
    func networkChanged() {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey), let new = Self.localAddress() else { return }
        guard listener != nil else { startIfEnabled(); return }
        guard new != address else { return }
        address = new
        name = nil   // the old record goes first
        name = LocalName(host, address: new)
        problem = nil
        if link != nil { publishLink() }
    }

    /// Apply a changed name or HTTPS switch.
    func restart() { startIfEnabled() }

    /// Offers the certificate to your iPhone over AirDrop.
    func sendCertificate() {
        let file = RemoteCertificate.publicCertificate(in: Self.certificateFolder)
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: [file])
    }

    private func parameters() -> NWParameters? {
        guard secure else { return .tcp }
        guard let identity = RemoteCertificate.identity(for: host, in: Self.certificateFolder) else { return nil }
        return RemoteCertificate.parameters(identity)
    }

    private func listen(portIndex: Int) {
        guard portIndex < Self.ports.count else {
            listener = nil
            problem = "Couldn't start the remote: no free port."
            return
        }
        let candidate = Self.ports[portIndex]
        guard let parameters = parameters() else {
            problem = "Couldn't create the HTTPS certificate."
            return
        }
        guard let new = try? NWListener(using: parameters, on: NWEndpoint.Port(rawValue: candidate)!) else {
            listen(portIndex: portIndex + 1)
            return
        }
        new.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        new.stateUpdateHandler = { [weak self, weak new] state in
            Task { @MainActor in
                guard let self, let new, self.listener === new else { return }
                switch state {
                case .ready:
                    self.port = candidate
                    self.publishLink()
                case .waiting where self.link != nil: break   // it was working: the network is only away
                case .failed, .waiting:   // the port is taken, or it broke after working
                    new.cancel()
                    let worked = self.link != nil
                    self.link = nil
                    self.listen(portIndex: worked ? portIndex : portIndex + 1)
                default:
                    break
                }
            }
        }
        listener = new
        new.start(queue: .main)
    }

    private func publishLink() {
        // The token sits after "#", which browsers never send in the request line.
        let address = name != nil ? host : Self.localAddress() ?? host
        link = "\(secure ? "https" : "http")://\(address):\(port)/#\(token)"
    }

    private func accept(_ connection: NWConnection) {
        guard case .hostPort(let host, _) = connection.endpoint, RemoteRequest.isLocalAddress("\(host)") else {
            connection.cancel()
            return
        }
        let device = "\(host)"
        guard door.enter(device) else { connection.cancel(); return }
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            switch state {
            case .failed: connection?.cancel()
            case .cancelled:
                connection?.stateUpdateHandler = nil
                Task { @MainActor in self?.door.leave(device) }
            default: break
            }
        }
        connection.start(queue: .main)
        read(connection, Data(), from: device)
        // Don't let a silent connection linger.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { connection.cancel() }
    }

    private func read(_ connection: NWConnection, _ buffer: Data, from device: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: RemoteRequest.maxBytes) { [weak self] data, _, done, error in
            Task { @MainActor in
                let all = buffer + (data ?? Data())
                switch RemoteRequest.parse(all) {
                case .ready(let request): self?.answer(connection, request, from: device)
                case .incomplete where !done && error == nil: self?.read(connection, all, from: device)
                default: connection.cancel()
                }
            }
        }
    }

    private func answer(_ connection: NWConnection, _ request: RemoteRequest, from device: String) {
        if request.method == "GET" && request.path == "/" {
            send(connection, "200 OK", "text/html", RemotePage.html)
            return
        }
        if request.method == "GET" && request.path == "/nono.wav" {
            let sound = Speaker.noNoClip().flatMap { try? Data(contentsOf: $0) }
            send(connection, sound == nil ? "404 Not Found" : "200 OK", "audio/wav", sound ?? Data())
            return
        }
        if request.method == "GET" && request.path.hasPrefix("/apple-touch-icon") || request.path == "/icon.png" {
            let icon = RemotePage.icon()
            send(connection, icon == nil ? "404 Not Found" : "200 OK", "image/png", icon ?? Data())
            return
        }
        guard !door.isLocked(device), RemoteRequest.matches(request.token, token) else {
            if !door.isLocked(device) { door.refused(device) }
            send(connection, "403 Forbidden", "text/plain", "Wrong or old link.")
            return
        }
        door.welcomed(device)
        switch (request.method, request.path) {
        case ("GET", "/status"):
            send(connection, "200 OK", "text/plain", status())
        case ("GET", "/screen"):
            sendScreen(connection)
        case ("POST", "/command"):
            let text = request.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { onCommand?(String(text.prefix(1000))) }
            send(connection, "200 OK", "text/plain", "Sent.")
        case ("POST", "/voice"):
            transcribe(request.audio, for: connection)
        case ("POST", "/mouse"):
            if let command = PointerCommand.parse(request.body) { point(command) }
            send(connection, "200 OK", "text/plain", "")
        case ("POST", "/stop"):
            send(connection, "200 OK", "text/plain", onStop())
        case ("POST", "/start"):
            send(connection, "200 OK", "text/plain", onStart())
        default:
            send(connection, "404 Not Found", "text/plain", "")
        }
    }

    /// A picture of the main display for the phone. Nothing is saved; see `RemoteScreen` for when it is refused.
    private func sendScreen(_ connection: NWConnection) {
        if let refusal = RemoteScreen.refusal(enabled: UserDefaults.standard.bool(forKey: Self.screenKey), secure: secure) {
            return send(connection, "503 Service Unavailable", "text/plain", refusal)
        }
        guard CGPreflightScreenCaptureAccess(), let image = OwnWindows.picture(of: CGMainDisplayID()),
              let windows = PrivateApps.windows(), let jpeg = Self.jpeg(image, maxWidth: 1600, hiding: windows) else {
            return send(connection, "503 Service Unavailable", "text/plain", "Allow Screen Recording for OpenClick on the Mac first.")
        }
        send(connection, "200 OK", "image/jpeg", jpeg)
    }

    private static func jpeg(_ image: CGImage, maxWidth: CGFloat, hiding windows: [PrivacyRules.Window]) -> Data? {
        let scale = min(1, maxWidth / CGFloat(image.width))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        PrivacyRules.mask(windows, in: context, scaling: ScreenScaling(pointSize: ComputerActionExecutor.mainDisplayPointSize(), imageSize: size))
        guard let scaled = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.5])
    }

    /// Speech recorded on the phone, turned into text by this Mac without leaving it. The clip is deleted at once.
    private func transcribe(_ audio: Data, for connection: NWConnection) {
        func reply(_ status: String, _ text: String) { send(connection, status, "text/plain", text) }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            return reply("503 Service Unavailable", "Allow speech recognition for OpenClick on the Mac first.")
        }
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.supportsOnDeviceRecognition else {
            return reply("503 Service Unavailable", "This Mac can't recognise speech on-device.")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        guard FileManager.default.createFile(atPath: file.path, contents: audio, attributes: [.posixPermissions: 0o600]) else {
            return reply("500 Internal Server Error", "Couldn't read the recording.")
        }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        var answered = false
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard error != nil || result?.isFinal == true else { return }
            let text = result?.bestTranscription.formattedString ?? ""
            Task { @MainActor in
                guard !answered else { return }
                answered = true
                try? FileManager.default.removeItem(at: file)
                if !text.isEmpty { self?.onCommand?(String(text.prefix(1000))) }
                reply("200 OK", text.isEmpty ? "I didn't catch that." : "Heard: \(text)")
            }
        }
    }

    /// The phone as a trackpad. Moving the pointer this way also pauses a running task, like the real mouse.
    private func point(_ command: PointerCommand) {
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: size)
        mouse.resetCursorTracking()   // click where the pointer is now
        let action: ComputerAction
        switch command {
        case .move(let dx, let dy):
            let now = ComputerActionExecutor.currentCursorLocation()
            let target = CGPoint(x: min(max(0, now.x + CGFloat(dx)), size.width - 1),
                                 y: min(max(0, now.y + CGFloat(dy)), size.height - 1))
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: target,
                    mouseButton: .left)?.post(tap: .cghidEventTap)
            return
        case .scroll(let lines): action = .scroll(at: nil, direction: lines < 0 ? .up : .down, amount: abs(lines))
        case .click: action = .leftClick(nil)
        case .doubleClick: action = .doubleClick(nil)
        case .rightClick: action = .rightClick(nil)
        }
        _ = try? mouse.perform(action, scaling: scaling)
    }

    private func send(_ connection: NWConnection, _ status: String, _ type: String, _ body: String) {
        send(connection, status, type + "; charset=utf-8", Data(body.utf8))
    }

    private func send(_ connection: NWConnection, _ status: String, _ type: String, _ data: Data) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(data.count)\r\n"
            + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// This Mac's Wi-Fi / Ethernet address.
    private static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var pointer = list
        while let item = pointer {
            defer { pointer = item.pointee.ifa_next }
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.pointee.ifa_name).hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let text = String(cString: host)
                if RemoteRequest.isLocalAddress(text) { return text }
            }
        }
        return nil
    }

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
