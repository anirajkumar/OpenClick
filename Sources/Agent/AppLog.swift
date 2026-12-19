import Foundation

/// A troubleshooting log kept only on this Mac, and only if you switch it on: what was heard,
/// what OpenClick did and what it said. Never keys or screenshots. Two files of 1 MB at most.
enum AppLog {
    static let key = "OpenClickKeepLog"
    static let limit = 1_000_000

    static var file: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/OpenClick/openclick.log")
    }

    static func clean(_ text: String) -> String {
        if text.range(of: #"(?i)\b(pass ?word|passcode|otp|cvv|pin)\b"#, options: .regularExpression) != nil {
            return "[mentions a password or code, not kept]"
        }
        if text.range(of: #"^\s*((please|now|and)\s+)?(?i)type\b"#, options: .regularExpression) != nil { return "type [dictated words, not kept]" }
        // The agent's own steps: "Step 3: type …" holds the words it typed.
        if let step = text.range(of: #"^Step \d+: type\b"#, options: .regularExpression) {
            return text[step] + " [typed words, not kept]"
        }
        // Draft and search links carry the words after "?".
        return text.replacingOccurrences(of: #"(?i)\b((?:mailto|sms|whatsapp|https?):[^\s?#&]*)[?#&]\S+"#, with: "$1?…", options: .regularExpression)
            .replacingOccurrences(of: #"\b(sk|key|AIza)[-_A-Za-z0-9]{12,}"#, with: "[key]", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ")
    }

    static func write(_ kind: String, _ text: String, to file: URL = file, enabled: Bool = UserDefaults.standard.bool(forKey: key)) {
        guard enabled else { return }
        // What you dictate isn't kept, wherever "type" sits in the sentence.
        let kept = kind == "heard" && DictationCommand.text(from: text) != nil ? "type [dictated words, not kept]" : clean(text)
        let line = Data("\(Date().ISO8601Format()) \(kind): \(kept)\n".utf8)
        let files = FileManager.default
        try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? files.attributesOfItem(atPath: file.path))?[.size] as? Int, size > limit {
            let old = file.appendingPathExtension("old")
            try? files.removeItem(at: old)
            try? files.moveItem(at: file, to: old)
        }
        if !files.fileExists(atPath: file.path) {
            files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    static func delete() {
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: file.appendingPathExtension("old"))
    }
}

/// Past conversations, read back from the log so you can look at them and delete them.
enum History {
    struct Talk: Identifiable, Equatable {
        let id: Int
        let date: Date
        /// What you asked, or nil for something OpenClick said on its own.
        var ask: String?
        var replies: [String]
        var lines: [String]
    }

    private static func files(_ file: URL) -> [URL] { [file.appendingPathExtension("old"), file] }

    /// Oldest first. A talk starts with something heard, or after two quiet minutes.
    static func talks(from file: URL = AppLog.file) -> [Talk] {
        var talks: [Talk] = []
        var last = Date.distantPast
        let stamp = ISO8601DateFormatter()
        for url in files(file) {
            for line in ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) {
                let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count == 3, let date = stamp.date(from: parts[0]), parts[1].hasSuffix(":") else { continue }
                let kind = parts[1].dropLast(), text = parts[2]
                if kind == "heard" || talks.isEmpty || date.timeIntervalSince(last) > 120 {
                    talks.append(Talk(id: talks.count, date: date, ask: kind == "heard" ? text : nil, replies: [], lines: []))
                }
                // What it said is what you read back; its steps are only kept for deleting.
                if kind == "said" { talks[talks.count - 1].replies.append(text) }
                talks[talks.count - 1].lines.append(line)
                last = date
            }
        }
        return talks
    }

    /// Removes these talks from the log files themselves.
    static func delete(_ talks: [Talk], from file: URL = AppLog.file) {
        let gone = Set(talks.flatMap(\.lines))
        for url in files(file) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let kept = text.split(separator: "\n").filter { !gone.contains(String($0)) }.map { $0 + "\n" }.joined()
            try? Data(kept.utf8).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
