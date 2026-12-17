import Foundation

/// Which email you use, and your accounts by nickname. The first account is the default. Pure.
struct EmailSettings: Equatable {
    enum Provider: String, CaseIterable { case mail, gmail, outlook }
    struct Account: Equatable { var name, address: String }

    var provider: Provider
    var accounts: [Account]

    static let providerKey = "OpenClickEmailApp", accountsKey = "OpenClickEmailAccounts"

    static func current(_ defaults: UserDefaults = .standard) -> EmailSettings {
        EmailSettings(provider: Provider(rawValue: defaults.string(forKey: providerKey) ?? "") ?? .mail,
                      accounts: accounts(from: defaults.string(forKey: accountsKey) ?? ""))
    }

    /// One per line: "work = me@company.com", or just the address.
    static func accounts(from text: String) -> [Account] {
        text.split(whereSeparator: { $0.isNewline }).compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let address = parts.last, address.contains("@"), !address.contains(" ") else { return nil }
            return Account(name: parts.count == 2 ? parts[0].lowercased() : "", address: address)
        }
    }

    private static func words(_ raw: String) -> String {
        raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"^(hey click[, ]+)?(please |can you |could you )?"#, with: "", options: .regularExpression)
    }

    /// "Use Gmail for my email".
    static func providerChange(_ raw: String) -> Provider? {
        let t = words(raw)
        return Provider.allCases.first { provider in
            let name = provider == .mail ? "(apple |the )?mail( app)?" : provider.rawValue
            return t.range(of: "^(use|switch to|set) \(name) (for|as) (my )?(default )?e-?mail( provider| app)?$",
                           options: .regularExpression) != nil
        }
    }

    /// "Open my email", "open my work email": the account to show, if that's all that was asked.
    func openRequest(_ raw: String) -> (provider: Provider, account: Account?)? {
        let t = Self.words(raw)
        guard let regex = try? NSRegularExpression(pattern: #"^(?:open|show|go to|check) (?:my |the )?(?:(\w+) )?(e-?mail|inbox|gmail)(?: account| inbox)?$"#),
              let match = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        let said = Range(match.range(at: 1), in: t).map { String(t[$0]) }
        let wanted = t.contains("gmail") ? Provider.gmail : provider
        guard let said else { return (wanted, accounts.first) }
        guard let account = accounts.first(where: { $0.name == said }) else { return nil }
        return (wanted, account)
    }

    /// The web page for an account; nil for the Mail app.
    static func inbox(_ provider: Provider, account: Account?) -> URL? {
        switch provider {
        case .mail: return nil
        case .outlook: return URL(string: "https://outlook.live.com/mail/")
        case .gmail:
            var parts = URLComponents(string: "https://mail.google.com/mail/")!
            if let account { parts.queryItems = [URLQueryItem(name: "authuser", value: account.address)] }
            return parts.url
        }
    }

    /// The part of the agent's instructions about email.
    var prompt: String {
        let listed = accounts.map { $0.name.isEmpty ? $0.address : "\($0.name): \($0.address)" }.joined(separator: ", ")
        let mine = accounts.isEmpty ? "" : "The user's accounts are \(listed). Use the first unless they name another; "
            + "in Gmail put authuser=that address before the # in the URL, elsewhere choose it in From or the account list. "
        let chosen = provider == .mail ? "the built-in Mail app" : provider == .gmail ? "Gmail in the browser" : "Outlook"
        return "Email means \(chosen) unless the user names another. " + mine + """
        To write in Mail, open_url "mailto:address?subject=...&body=..." (percent-encoded); if you only have a name, leave \
        the address out, then type the name in the To field and pick the suggestion. To search Mail, press alt+cmd+f. \
        Gmail: https://mail.google.com/mail/?view=cm&fs=1&to=...&su=...&body=... to write, \
        https://mail.google.com/mail/#search/words to search. Google Drive: https://drive.google.com/drive/search?q=words . \
        Writing an email is never permission to send it: leave the draft open and tell the user to say "send it". Only \
        then send (cmd+shift+d in Mail, cmd+return in Gmail); the app shows its own approval card, so do not ask again.
        """
    }
}
