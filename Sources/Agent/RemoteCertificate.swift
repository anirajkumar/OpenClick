import Foundation
import Network
import Security
import dnssd

/// HTTPS for the phone remote with a certificate made on this Mac. The signing key is deleted as soon
/// as the one server certificate is signed, so trusting it on the phone can't vouch for anything else.
enum RemoteCertificate {
    /// Only the format needs a password; the file itself is private to you (0600 in a 0700 folder).
    private static let passphrase = "openclick"
    private static let maxAge: TimeInterval = 800 * 24 * 3600   // issued for 820 days

    /// The certificate to install on the iPhone.
    static func publicCertificate(in folder: URL) -> URL { folder.appendingPathComponent("OpenClick-Remote.crt") }

    /// The server identity for `host`, made on first use and again if the name changes or it nears expiry.
    static func identity(for host: String, in folder: URL) -> SecIdentity? {
        let p12 = folder.appendingPathComponent("server.p12")
        let note = folder.appendingPathComponent("host.txt")
        let age = (try? p12.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { -$0.timeIntervalSinceNow }
        if (try? String(contentsOf: note, encoding: .utf8)) != host || (age ?? .infinity) > maxAge {
            guard make(host: host, in: folder) else { return nil }
        }
        guard let data = try? Data(contentsOf: p12) else { return nil }
        var options: [String: Any] = [kSecImportExportPassphrase as String: passphrase]
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        var items: CFArray?
        guard SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let identity = first[kSecImportItemIdentity as String] else { return nil }
        return (identity as! SecIdentity)
    }

    static func parameters(_ identity: SecIdentity) -> NWParameters? {
        let tls = NWProtocolTLS.Options()
        guard let local = sec_identity_create(identity) else { return nil }
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        return NWParameters(tls: tls)
    }

    private static func make(host: String, in folder: URL) -> Bool {
        let files = FileManager.default
        let work = folder.appendingPathComponent("new", isDirectory: true)
        defer { try? files.removeItem(at: work) }   // takes the signing key with it
        do {
            try? files.removeItem(at: work)
            try files.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try """
            [req]
            distinguished_name=dn
            prompt=no
            [dn]
            CN=OpenClick Remote (\(host.prefix(40)))
            [ca]
            basicConstraints=critical,CA:TRUE,pathlen:0
            keyUsage=critical,keyCertSign
            nameConstraints=critical,permitted;DNS:\(host)
            subjectKeyIdentifier=hash
            [server]
            basicConstraints=critical,CA:FALSE
            keyUsage=critical,digitalSignature,keyEncipherment
            extendedKeyUsage=serverAuth
            subjectAltName=DNS:\(host)
            """.write(to: work.appendingPathComponent("c.cnf"), atomically: true, encoding: .utf8)
        } catch { return false }

        func openssl(_ arguments: [String]) -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.arguments = arguments
            process.currentDirectoryURL = work
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }
        guard openssl(["req", "-x509", "-new", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "820",
                       "-config", "c.cnf", "-extensions", "ca", "-keyout", "ca.key", "-out", "ca.crt"]),
              openssl(["req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=\(host.prefix(64))",
                       "-keyout", "server.key", "-out", "server.csr"]),
              openssl(["x509", "-req", "-sha256", "-days", "820", "-in", "server.csr", "-CA", "ca.crt",
                       "-CAkey", "ca.key", "-CAcreateserial", "-extfile", "c.cnf", "-extensions", "server",
                       "-out", "server.crt"]),
              openssl(["pkcs12", "-export", "-inkey", "server.key", "-in", "server.crt",
                       "-passout", "pass:\(passphrase)", "-out", "server.p12"]),
              let certificate = try? Data(contentsOf: work.appendingPathComponent("ca.crt")),
              let p12 = try? Data(contentsOf: work.appendingPathComponent("server.p12")) else { return false }
        let server = folder.appendingPathComponent("server.p12")
        guard files.createFile(atPath: server.path, contents: p12, attributes: [.posixPermissions: 0o600]),
              (try? certificate.write(to: publicCertificate(in: folder))) != nil,
              (try? host.write(to: folder.appendingPathComponent("host.txt"), atomically: true, encoding: .utf8)) != nil
        else { return false }
        return true
    }
}

/// Publishes "<name>.local" on your own network, pointing at this Mac. Gone when released or on quit.
final class LocalName {
    private var service: DNSServiceRef?

    init?(_ host: String, address: String) {
        var ip = in_addr()
        guard inet_pton(AF_INET, address, &ip) == 1, DNSServiceCreateConnection(&service) == kDNSServiceErr_NoError else { return nil }
        var record: DNSRecordRef?
        let error = DNSServiceRegisterRecord(service, &record, DNSServiceFlags(kDNSServiceFlagsUnique), 0, host + ".",
                                             UInt16(kDNSServiceType_A), UInt16(kDNSServiceClass_IN),
                                             UInt16(MemoryLayout<in_addr>.size), &ip, 120,
                                             { _, _, _, _, _ in }, nil)
        guard error == kDNSServiceErr_NoError, DNSServiceSetDispatchQueue(service, .main) == kDNSServiceErr_NoError else { return nil }
    }

    deinit { if let service { DNSServiceRefDeallocate(service) } }
}
