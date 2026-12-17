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
        let line = Data("\(Date().ISO8601Format()) \(kind): \(clean(text))\n".utf8)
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
