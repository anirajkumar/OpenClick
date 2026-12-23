import CryptoKit
import Foundation
import Security

/// API keys, the phone remote's secret and the keys to your voice and face files, encrypted on disk with one key held in your Keychain:
/// one item, so macOS has at most one thing to ask about.
enum AppSettingsStorage {
    private static let lock = NSLock()
    private static var file = SettingsFile(
        folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppName.displayName, isDirectory: true),
        key: keychainKey)

    static func load(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return file.values()[account]
    }

    /// macOS refused the key this time: the saved values are still there, just not readable.
    static var isLocked: Bool { lock.lock(); defer { lock.unlock() }; return file.isLocked }

    /// False when it could not be written: it then lasts only until you quit.
    @discardableResult
    static func save(_ value: String, account: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return file.set(value, for: account)
    }

    static func delete(account: String) {
        lock.lock(); defer { lock.unlock() }
        file.set(nil, for: account)
    }

    private static func keychainKey(create: Bool) -> SettingsFile.Key {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: "com.openclick.app.settings", kSecAttrAccount as String: "settings-key"]
        var query = item, found: CFTypeRef?
        query[kSecReturnData as String] = true
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { return .found(SymmetricKey(data: data)) }
        guard status == errSecItemNotFound else { return .refused }
        guard create else { return .missing }
        let key = SymmetricKey(size: .bits256)
        var new = item
        new[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess ? .found(key) : .refused
    }
}

/// The encrypted file itself. It is never overwritten when it can't be read, and a damaged one is
/// kept aside, so a bad moment can't wipe your keys.
struct SettingsFile {
    enum Key { case found(SymmetricKey), missing, refused }

    let folder: URL
    let key: (_ create: Bool) -> Key
    private(set) var isLocked = false
    private var cached: [String: String]?

    init(folder: URL, key: @escaping (_ create: Bool) -> Key) {
        self.folder = folder
        self.key = key
    }

    private var sealed: URL { folder.appendingPathComponent(".settings.enc") }
    /// Where earlier versions kept the same values unencrypted.
    private var plain: URL { folder.appendingPathComponent(".settings") }

    mutating func values() -> [String: String] {
        if let cached { return cached }
        let files = FileManager.default
        var read: [String: String] = [:]
        if files.fileExists(atPath: sealed.path) {
            switch key(false) {
            case .refused: isLocked = true
            case .missing: setAside(sealed)
            case .found(let key):
                if let data = try? Data(contentsOf: sealed), let dict = Self.open(data, key: key) { read = dict } else { setAside(sealed) }
            }
        } else if let data = try? Data(contentsOf: plain) {
            if let dict = try? JSONDecoder().decode([String: String].self, from: data) {
                read = dict
                // Only once the encrypted copy has been read back does the old file go.
                if write(dict) { try? files.removeItem(at: plain) }
            } else {
                setAside(plain)
            }
        }
        cached = read
        return read
    }

    @discardableResult
    mutating func set(_ value: String?, for account: String) -> Bool {
        var dict = values()
        guard dict[account] != value else { return !isLocked }
        dict[account] = value
        cached = dict   // works until you quit, even if it can't be saved
        return !isLocked && write(dict)
    }

    private mutating func write(_ dict: [String: String]) -> Bool {
        guard case .found(let key) = key(true), let data = Self.seal(dict, key: key) else { isLocked = true; return false }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appendingPathComponent(".settings.new")
        try? files.removeItem(at: new)
        guard files.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: 0o600]),
              let back = try? Data(contentsOf: new), Self.open(back, key: key) == dict else { return false }
        return rename(new.path, sealed.path) == 0   // all or nothing
    }

    private func setAside(_ url: URL) {
        let damaged = folder.appendingPathComponent(".settings.damaged")
        try? FileManager.default.removeItem(at: damaged)
        try? FileManager.default.moveItem(at: url, to: damaged)
    }

    static func seal(_ dict: [String: String], key: SymmetricKey) -> Data? {
        (try? JSONEncoder().encode(dict)).flatMap { try? AES.GCM.seal($0, using: key).combined }
    }

    static func open(_ data: Data, key: SymmetricKey) -> [String: String]? {
        (try? AES.GCM.SealedBox(combined: data)).flatMap { try? AES.GCM.open($0, using: key) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }
}
