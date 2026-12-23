import AppKit

/// Runs the direct tools (open/quit apps, open URLs). Uses NSWorkspace only, so no
/// AppleScript/Automation permission prompts.
@MainActor
enum SystemActionExecutor {
    static func perform(_ action: SystemAction) async throws -> String {
        switch action {
        case .openApp(let name):
            guard let url = appURL(named: name) else { return "No app named \"\(name)\" was found." }
            try await open(appAt: url)
            return "Opened \(url.deletingPathExtension().lastPathComponent)."
        case .quitApp(let name):
            return await quit(named: name)
        case .openURL(let url, let app):
            if let app = app {
                guard let appURL = appURL(named: app) else { return "No app named \"\(app)\" was found." }
                try await open(url: url, with: appURL)
                return "Opened \(url.absoluteString) in \(appURL.deletingPathExtension().lastPathComponent)."
            }
            NSWorkspace.shared.open(url)
            return "Opened \(url.absoluteString) in the default browser."
        case .listApps:
            let names = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .compactMap(\.localizedName)
                .filter { !PrivateApps.isPrivate(app: $0) }
            return "Running apps: " + names.sorted().joined(separator: ", ")
        }
    }

    // MARK: - Helpers

    private static func open(appAt url: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let wasRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        // Until it is in front: at once for one already running, so switching apps costs no fixed wait.
        for _ in 0..<50 where !app.isActive { try? await Task.sleep(nanoseconds: 20_000_000) }
        if !wasRunning { try? await Task.sleep(nanoseconds: 300_000_000) }   // a new app is still drawing its window
    }

    private static func open(url: URL, with app: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
    }

    private static func quit(named name: String) async -> String {
        if SelfName.matches(name) {
            // Long enough to say goodbye first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { NSApp.terminate(nil) }
            return "Goodbye, boss!"
        }
        let own = Bundle.main.bundleIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != own
                && $0.bundleIdentifier != "com.apple.finder"
        }
        guard let index = EarlyStart.pickToQuit(name, from: apps.map { $0.localizedName ?? "" }) else {
            // "Close the popup" names no app at all; the caller lets the model look.
            let known = EarlyStart.pickToQuit(name, from: installed().map { $0.deletingPathExtension().lastPathComponent }) != nil
            return known ? "\"\(name)\" is not running." : "No app named \"\(name)\" is running."
        }
        let app = apps[index]
        let label = app.localizedName ?? name
        app.terminate()
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if app.isTerminated { return "Quit \(label)." }
        }
        return "Asked \(label) to quit, but it is still open (it may be waiting on a save prompt)."
    }

    /// Exact (case-insensitive) match first, then "contains".
    private static func bestMatch<T>(_ query: String, in items: [T], key: (T) -> String) -> T? {
        let q = normalize(query)
        return items.first { normalize(key($0)) == q } ?? items.first { normalize(key($0)).contains(q) }
    }

    private static func normalize(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
    }

    private static func appURL(named name: String) -> URL? {
        bestMatch(name, in: installed(), key: { $0.deletingPathExtension().lastPathComponent })
    }

    /// Opens an app you named while you are still talking. Only when there is no doubt which one.
    static func openEarly(_ name: String) {
        let apps = installed()
        guard let index = EarlyStart.pick(name, from: apps.map { $0.deletingPathExtension().lastPathComponent }) else { return }
        Task { try? await open(appAt: apps[index]) }
    }

    private static func installed() -> [URL] {
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications",
                    "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var apps: [URL] = []
        for dir in dirs {
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)) ?? []
            apps += contents.filter { $0.pathExtension == "app" }
        }
        return apps
    }
}

/// What's in front right now, appended to tool results so the model knows which app it is driving.
enum FrontmostContext {
    static func summary() -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "" }
        if PrivateApps.isInFront { return "Frontmost app: one the user keeps private" }
        var line = "Frontmost app: \(app.localizedName ?? "unknown")"
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        let title = windows.first {
            ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier
                && ($0[kCGWindowLayer as String] as? Int) == 0
                && !(($0[kCGWindowName as String] as? String) ?? "").isEmpty
        }?[kCGWindowName as String] as? String
        if let title = title { line += " — window \"\(title.prefix(80))\"" }
        return line
    }
}
