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
    var isAsking: Bool { asking.map { Date().timeIntervalSince($0.at) < 90 } ?? false }

    enum Outcome {
        case say(String)
        /// Contacts can't settle it: let the agent find the chat in the app itself.
        case task(String)
    }

    func start(_ message: DirectMessage) async -> Outcome {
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

    func forget() {
        draft = nil
        asking = nil
    }
}
