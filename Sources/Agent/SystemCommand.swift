import Foundation

/// Mac system controls, matched only on exact phrases and run without any AI, so they work offline.
/// Nothing from a model or from the screen can reach these. Pure, so it is unit-tested.
enum SystemCommand: Equatable {
    enum Power: String {
        case shutDown = "shut down", restart = "restart", logOut = "log out", sleep = "sleep"

        /// Sleeping loses nothing; the others close your apps, so they wait for "confirm".
        var needsConfirmation: Bool { self != .sleep }
    }

    case power(Power)
    case wifi(Bool)
    case airDrop, bluetooth
    case confirm

    /// How long "confirm" counts after being asked.
    static let confirmWindow: TimeInterval = 30

    /// Answers to "Should I shut down?". They only count while that question is waiting.
    /// True to go ahead, false to stop, nil if it is something else.
    static func answer(_ raw: String) -> Bool? {
        var t = raw.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ")
        if t.hasPrefix("hey click ") { t = String(t.dropFirst(10)) }
        func matches(_ pattern: String) -> Bool { t.range(of: "^(?:" + pattern + ")$", options: .regularExpression) != nil }
        let action = "(shut ?down|restart|log ?out)"
        if matches("(no|nope|cancel|stop|don t|do not|never ?mind|wait|not now)( .*)?|.* (cancel|don t|do not)( .*)?") { return false }
        let yes = "(yes|yeah|yep|yup|sure|ok|okay|confirm|confirmed|i confirm|go ahead|go on|do it|proceed|please|absolutely|of course)"
        return matches("\(yes)( (\(yes)|it|that|now|\(action)))*") ? true : nil
    }

    /// `text` is already lower case with punctuation and politeness removed.
    static func parse(_ text: String) -> SystemCommand? {
        func matches(_ pattern: String) -> Bool { text.range(of: "^(?:" + pattern + ")$", options: .regularExpression) != nil }
        let mac = "( (the |my |this )?(mac|computer|laptop|system))?"
        if matches("(shut ?down|power off|turn off (the |my |this )?(mac|computer|laptop))" + mac) { return .power(.shutDown) }
        if matches("(restart|reboot)" + mac) { return .power(.restart) }
        if matches("(log|sign) ?(out|off)( of (the |my |this )?(mac|computer|account))?") { return .power(.logOut) }
        if matches("sleep (the |my |this )?(mac|computer|laptop)|put (the |my |this )?(mac|computer|laptop) to sleep") { return .power(.sleep) }
        let wifi = "(the )?wi ?fi"
        if matches("(turn|switch) off \(wifi)|(turn|switch) \(wifi) off|(disable|disconnect) \(wifi)|\(wifi) off") { return .wifi(false) }
        if matches("(turn|switch) on \(wifi)|(turn|switch) \(wifi) on|enable \(wifi)|\(wifi) on") { return .wifi(true) }
        if matches("((open|enable|turn on|switch on|start) )?air ?drop( on)?") { return .airDrop }
        if matches("((open|turn on|turn off|enable|disable|switch on|switch off) )?bluetooth( settings)?( on| off)?") { return .bluetooth }
        // People answer in their own words: "yes confirm", "confirm it", "yes, shut down".
        let yes = "(yes|yeah|yep|sure|ok|okay)", action = "(shut ?down|restart|log ?out)"
        if matches("(\(yes) )*(please )?(i )?confirm(ed)?( it| that| now| please| \(action))*|(\(yes) )+(please )?(do it|\(action))( now)?") {
            return .confirm
        }
        return nil
    }
}

/// Words about a dialog on screen: asking what it says, and naming one of its buttons. Pure.
enum DialogChoice {
    private static func plain(_ text: String) -> String {
        var t = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .map { $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : " " }.joined()
            .split(separator: " ").joined(separator: " ")
        for filler in ["hey click ", "please ", "click on ", "click ", "press ", "choose ", "select ", "tap "] where t.hasPrefix(filler) {
            t = String(t.dropFirst(filler.count))
        }
        return t
    }

    static func isAsking(_ said: String) -> Bool {
        plain(said).range(of: "^(what('s| is| does)? (this|that|the) (dialog|popup|pop up|alert|message|box)( say| saying)?|read (me )?(this|that|the) (dialog|popup|pop up|alert|message|box))$",
                          options: .regularExpression) != nil
    }

    /// The one button meant, by its whole name or its first words. Nil when unsure: nothing is pressed.
    static func pick(_ said: String, from buttons: [String]) -> Int? {
        let wanted = plain(said), names = buttons.map(plain)
        if let exact = names.firstIndex(of: wanted) { return exact }
        let starting = names.indices.filter { wanted.count >= 4 && names[$0].hasPrefix(wanted + " ") }
        return starting.count == 1 ? starting[0] : nil
    }
}
