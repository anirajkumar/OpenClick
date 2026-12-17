import AppKit
import Contacts

/// Messages and WhatsApp without the AI: find the person in Contacts, open a draft, send only when told.
@MainActor
final class MessagesControl {
    static let shared = MessagesControl()
    static let choicesKey = "OpenClickContactChoices"

    private var draft: (bundle: String, app: String, at: Date)?
    private var asking: (message: DirectMessage, people: [ContactChoice], at: Date)?

    var hasDraft: Bool { draft.map { Date().timeIntervalSince($0.at) < 120 } ?? false }
    private static let whatsApp = "net.whatsapp.WhatsApp"
    /// A WhatsApp message waiting for you to say the open chat is the right one.
    private(set) var checking: (message: DirectMessage, at: Date)?
    /// A file to attach instead of words.
    private var file: URL?
    var isChecking: Bool { checking.map { Date().timeIntervalSince($0.at) < 180 } ?? false }

    /// Finds the file, then the chat. Nothing is sent until you say the chat is right.
    func start(_ request: FileSend) async -> Outcome {
        guard let found = await Task.detached(operation: { Self.newest(request) }).value else {
            return .say("I couldn't find that \(request.kind) in your Desktop, Documents, Downloads or Pictures.")
        }
        let message = DirectMessage(to: request.to, words: "", isWhatsApp: true)
        guard case .task = await start(message) else { return .say("I couldn't open WhatsApp.") }
        file = found
        return .task(message.findChatTask(known: remembered[request.to.lowercased()], sending: found.lastPathComponent))
    }

    nonisolated private static func newest(_ request: FileSend) -> URL? {
        let files = FileManager.default
        var best: (url: URL, date: Date)?
        var seen = 0
        for folder in [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .downloadsDirectory, .picturesDirectory] {
            guard let root = files.urls(for: folder, in: .userDomainMask).first,
                  let walk = files.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walk {
                seen += 1
                if seen > 40_000 { break }
                guard request.fits(url.lastPathComponent),
                      let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true, let date = values.contentModificationDate else { continue }
                if best == nil || date > best!.date { best = (url, date) }
            }
        }
        return best?.url
    }

    var isAsking: Bool { asking.map { Date().timeIntervalSince($0.at) < 90 } ?? false }

    enum Outcome {
        case say(String)
        /// Contacts can't settle it: let the agent find the chat in the app itself.
        case task(String)
    }

    func start(_ message: DirectMessage) async -> Outcome {
        file = nil
        // WhatsApp knows who you last spoke to; Contacts doesn't. So look inside WhatsApp.
        if message.isWhatsApp {
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.whatsApp),
                  (try? await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())) != nil
            else { return .say("I couldn't open WhatsApp.") }
            checking = (message, Date())
            return .task(message.findChatTask(known: remembered[message.to.lowercased()]))
        }
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { return .task(message.task) }
        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactNicknameKey as CNKeyDescriptor,
                    CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
        let found = (try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: message.to), keysToFetch: keys)) ?? []
        let people = found.compactMap { contact -> ContactChoice? in
            let mobile = contact.phoneNumbers.first { [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone].contains($0.label ?? "") }
            let number = (mobile ?? contact.phoneNumbers.first)?.value.stringValue
            let email = message.isWhatsApp ? nil : contact.emailAddresses.first.map { $0.value as String }
            guard let address = number ?? email else { return nil }
            return ContactChoice(name: CNContactFormatter.string(from: contact, style: .fullName) ?? message.to,
                                 nickname: contact.nickname, address: address)
        }
        var matches = ContactChoice.matching(message.to, in: people)
        if let chosen = remembered[message.to.lowercased()], let person = matches.first(where: { $0.id == chosen }) {
            matches = [person]
        }
        if matches.count > 1 {
            asking = (message, matches, Date())
            return .say("Which \(message.to): \(ContactChoice.list(matches))?")
        }
        guard let person = matches.first else { return .task(message.task) }
        return await open(message, for: person)
    }

    /// The answer to "Which Murali?".
    func choose(_ answer: String) async -> Outcome {
        guard let (message, people, _) = asking else { return .say("I wasn't asking about anyone.") }
        guard let person = ContactChoice.pick(answer, from: people) else {
            return .say("Say the full name, or first or second: \(ContactChoice.list(people)).")
        }
        asking = nil
        var choices = remembered
        choices[message.to.lowercased()] = person.id
        UserDefaults.standard.set(choices, forKey: Self.choicesKey)
        return await open(message, for: person)
    }

    private var remembered: [String: String] { UserDefaults.standard.dictionary(forKey: Self.choicesKey) as? [String: String] ?? [:] }

    private func open(_ message: DirectMessage, for person: ContactChoice) async -> Outcome {
        let link = message.isWhatsApp ? ContactChoice.whatsAppURL(address: person.address, words: message.words)
            : ContactChoice.draftURL(address: person.address, words: message.words)
        // WhatsApp needs a number with its country code; without one, search inside the app.
        guard let url = link else { return .task(message.task) }
        let app = message.isWhatsApp ? NSWorkspace.shared.urlForApplication(toOpen: url)
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.MobileSMS")
        guard let app, let bundle = Bundle(url: app)?.bundleIdentifier,
              (try? await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())) != nil
        else { return .task(message.task) }
        draft = (bundle, message.isWhatsApp ? "WhatsApp" : "Messages", Date())
        return .say("Your message to \(person.name) is ready. Say “send it”, or “cancel”.")
    }

    /// The user said to send it: press Return, but only if the chat app really is in front.
    func send() async -> String {
        guard let draft else { return "There's nothing waiting to be sent." }
        self.draft = nil
        NSRunningApplication.runningApplications(withBundleIdentifier: draft.bundle).first?.activate()
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == draft.bundle else {
            return "\(draft.app) isn't in front, so I didn't send anything."
        }
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        guard (try? ComputerActionExecutor().perform(.key("Return"), scaling: scaling)) != nil else { return "I couldn't press Return." }
        return "Sent."
    }

    /// "Yes": type the words into the chat that's open, and send them.
    func sendToOpenChat(reply: String) async -> String {
        guard let (message, _) = checking else { return "There's nothing waiting to be sent." }
        guard let name = DirectMessage.openedChat(reply) else { return "I'm not sure which chat is open, so I didn't send anything." }
        checking = nil
        var choices = remembered
        choices[message.to.lowercased()] = name
        UserDefaults.standard.set(choices, forKey: Self.choicesKey)
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.whatsApp).first?.activate()
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.whatsApp else {
            return "WhatsApp isn't in front, so I didn't send anything."
        }
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        if let file {
            self.file = nil
            guard FileManager.default.fileExists(atPath: file.path),
                  (try? ClipboardPaste.with(file: file, paste: {
                      _ = try ComputerActionExecutor().perform(.key("cmd+v"), scaling: scaling)
                  })) != nil else { return "I couldn't attach the file." }
            // WhatsApp shows a preview first.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.whatsApp,
                  (try? ComputerActionExecutor().perform(.key("Return"), scaling: scaling)) != nil else { return "I attached it but didn't send it." }
            return "Sent \(file.lastPathComponent) to \(name)."
        }
        let words = message.words.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        let keys = ComputerActionExecutor()
        guard (try? keys.perform(.type(words), scaling: scaling)) != nil else { return "I couldn't type the message." }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard (try? keys.perform(.key("Return"), scaling: scaling)) != nil else { return "I couldn't press Return." }
        return "Sent to \(name)."
    }

    func forget() {
        checking = nil
        draft = nil
        asking = nil
    }
}
