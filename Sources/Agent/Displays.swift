import AppKit
import CoreGraphics

/// The connected screens, main one first, and the windows on them.
enum Displays {
    static func all() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success, count > 0 else { return [CGMainDisplayID()] }
        let main = CGMainDisplayID()
        return ids.prefix(Int(count)).filter { $0 == main || CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }
            .sorted { $0 == main || ($1 != main && CGDisplayBounds($0).minX < CGDisplayBounds($1).minX) }
    }

    static func holding(_ point: CGPoint) -> CGDirectDisplayID? { all().first { CGDisplayBounds($0).contains(point) } }

    /// Where the app you are using has its window; else where the pointer is.
    static func inUse() -> CGDirectDisplayID {
        let all = all()
        guard all.count > 1 else { return all[0] }
        if let app = NSWorkspace.shared.frontmostApplication, let box = windows().first(where: { $0.pid == app.processIdentifier && $0.layer == 0 })?.rect,
           let id = holding(CGPoint(x: box.midX, y: box.midY)) { return id }
        return holding(ComputerActionExecutor.currentCursorLocation()) ?? all[0]
    }

    static func screen(_ id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
    }

    struct Found { let pid: Int32, app, title: String, rect: CGRect, layer: Int, alpha: Double }

    /// Front to back.
    static func windows() -> [Found] { read() ?? [] }

    fileprivate static func read() -> [Found]? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return list.compactMap { window in
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Found(pid: window[kCGWindowOwnerPID as String] as? Int32 ?? 0, app: window[kCGWindowOwnerName as String] as? String ?? "",
                         title: window[kCGWindowName as String] as? String ?? "", rect: rect,
                         layer: window[kCGWindowLayer as String] as? Int ?? 0, alpha: window[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }
}

/// OpenClick's own windows: left out of the pictures sent to the AI and the phone, but not out of your own screenshots.
enum OwnWindows {
    @MainActor static let hidden = NSHashTable<NSWindow>.weakObjects()

    /// Call before the window is first shown.
    @MainActor static func hideFromAI(_ window: NSWindow) {
        hidden.add(window)
        window.sharingType = sharing
    }

    @MainActor static func settingChanged() { for window in hidden.allObjects { window.sharingType = sharing } }

    /// Read-only means anyone may capture it; none hides it from screenshots, recordings and calls alike.
    private static var sharing: NSWindow.SharingType { UserDefaults.standard.bool(forKey: PrivacyRules.unsharedKey) ? .none : .readOnly }

    /// The only way to take a picture of a screen. Nil when the list of windows can't be read.
    static func picture(of display: CGDirectDisplayID) -> CGImage? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        // Read after the list, so a window opened in between is either not listed or known to be hidden.
        let own = ComputerActionExecutor.onMain { Set(hidden.allObjects.map(\.windowNumber)) }
        var ids = PrivacyRules.pictured(list.compactMap { $0[kCGWindowNumber as String] as? Int }, without: own).map { UnsafeRawPointer(bitPattern: $0) }
        guard !ids.isEmpty, let windows = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
        return CGImage(windowListFromArrayScreenBounds: CGDisplayBounds(display), windowArray: windows, imageOption: .bestResolution)
    }
}

/// Keeps the apps you chose out of screenshots, and the AI out of those apps.
enum PrivateApps {
    static var apps: [String] { PrivacyRules.list(UserDefaults.standard.string(forKey: PrivacyRules.appsKey) ?? PrivacyRules.usual) }
    static var titles: [String] { PrivacyRules.list(UserDefaults.standard.string(forKey: PrivacyRules.titlesKey) ?? "") }

    static func isPrivate(app: String, title: String = "") -> Bool { PrivacyRules.isPrivate(app: app, title: title, apps: apps, titles: titles) }

    /// Nil when the list of windows can't be read: then nothing may be captured.
    static func windows() -> [PrivacyRules.Window]? {
        let apps = apps, titles = titles
        guard !apps.isEmpty || !titles.isEmpty else { return [] }
        let own = getpid()
        return Displays.read()?.filter { $0.pid != own && $0.alpha > 0 }.map {
            PrivacyRules.Window(rect: $0.rect, isPrivate: PrivacyRules.isPrivate(app: $0.app, title: $0.title, apps: apps, titles: titles),
                                isSolid: $0.layer == 0 && $0.alpha >= 1)
        }
    }

    static var isInFront: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        let title = Displays.windows().first { $0.pid == app.processIdentifier && $0.layer == 0 }?.title ?? ""
        return isPrivate(app: app.localizedName ?? "", title: title)
    }

    static let refusal = "The user keeps this app or window private, so it is blacked out and you may not use it. Don't try another way: tell the user."

    static func refuses(_ action: ComputerAction, scaling: ScreenScaling) -> Bool {
        func covered(_ point: CGPoint) -> Bool { PrivacyRules.covers(scaling.screenPoint(fromImage: point), windows() ?? []) }
        switch action {
        case .screenshot, .wait, .cursorPosition: return false
        case .mouseMove(let point): return covered(point)
        case .leftClick(let point), .rightClick(let point), .middleClick(let point), .doubleClick(let point), .tripleClick(let point):
            return point.map(covered) ?? isInFront
        case .drag(let from, let to): return covered(from) || covered(to)
        case .scroll(let point, _, _): return point.map(covered) ?? isInFront
        case .key, .type: return isInFront
        }
    }
}
