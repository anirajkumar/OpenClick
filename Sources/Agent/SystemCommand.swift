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
    static let confirmWindow: TimeInterval = 20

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
        if matches("confirm( (shut ?down|restart|log ?out))?|yes (shut ?down|restart|log ?out)") { return .confirm }
        return nil
    }
}
