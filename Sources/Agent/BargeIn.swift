import Foundation

/// Talking over a reply. The microphone hears the reply from the speakers too, so what is heard is held
/// against what is being said: only words that aren't in it, or not in its order, are yours. Pure.
enum BargeIn {
    enum Cut: Equatable {
        case stop      // "stop", "wait": just be quiet
        case listen    // be quiet and take what was said
    }

    /// `talking`: in a conversation, in a language the recogniser follows. Otherwise only "stop" and "Hey Click" count,
    /// so a film or a reply read in Hindi doesn't cut it off.
    static func cut(heard: String, over reply: String, talking: Bool) -> Cut? {
        if wakeTail(heard, over: reply) != nil { return .listen }
        if Phrasing.isInterrupt(heard: heard, speaking: reply) { return .stop }
        guard talking else { return nil }
        if yours(heard, over: reply, least: 3) != nil { return .listen }
        if let few = yours(heard, over: reply), let order = TaskControl.parse(few), order != .resume { return .stop }
        return nil
    }

    /// Your own words in what was heard, or nil when it is all echo.
    static func yours(_ heard: String, over reply: String, least: Int = 1) -> String? {
        if let tail = wakeTail(heard, over: reply) { return yours(tail, over: reply, least: least) ?? "" }
        let words = heard.split(separator: " ").map(String.init), echoes = echo(words, of: reply)
        for start in words.indices where !echoes[start] {
            let own = echoes[start...].filter { !$0 }.count
            if own >= least, (words.count - start - own) * 4 <= own { return words[start...].joined(separator: " ") }
        }
        return nil
    }

    /// What follows "Hey Click", unless the reply says that itself.
    private static func wakeTail(_ heard: String, over reply: String) -> String? {
        func flat(_ text: String) -> String { String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }) }
        let low = flat(heard)
        guard low.count == heard.count, let found = WakeWord.last(in: low), WakeWord.last(in: flat(reply)) == nil else { return nil }
        return String(heard.dropFirst(low.distance(from: low.startIndex, to: found.upperBound))).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
    }

    private static let numbers: Set<String> = Set("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million point percent dollars pounds euros rupees degrees oh am pm first second third half past quarter".split(separator: " ").map(String.init))

    /// An echo is in the reply, and near another word that is near it there too. A word you happen to share isn't.
    private static func echo(_ heard: [String], of reply: String) -> [Bool] {
        let said = reply.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.map { Sounds.squash(String($0)) }.filter { !$0.isEmpty }
        let counts = reply.contains(where: \.isNumber)
        let sounds = said.map(Sounds.skeleton)
        let words = heard.map(Sounds.squash)
        let places = words.map { word -> [Int] in
            let sound = Sounds.skeleton(word)
            return said.indices.filter { i in
                let own = said[i]
                if own == word { return true }
                if min(own.count, word.count) >= 4, own.hasPrefix(word) || own.hasSuffix(word) || word.hasPrefix(own) { return true }
                // Misheard: names come back as whatever sounds like them.
                return sound.count >= 2 && sound == sounds[i] || min(sound.count, sounds[i].count) >= 3 && Sounds.distance(sound, sounds[i]) <= 1
            }
        }
        return words.indices.map { k in
            if words[k].isEmpty || counts && (numbers.contains(words[k]) || words[k].contains(where: \.isNumber)) { return true }
            return [-2, -1, 1, 2].contains { step in
                guard words.indices.contains(k + step) else { return false }
                return places[k].contains { p in places[k + step].contains { q in step > 0 ? (1...3).contains(q - p) : (1...3).contains(p - q) } }
            }
        }
    }
}

/// Right Option (commands) and Right Command (dictation), told apart from the keys on the left.
enum HoldKey {
    static let command: UInt16 = 54, option: UInt16 = 61

    /// Whether that key went down or up; nil for every other key. The usual flags say only "an Option key",
    /// so with the left one also held a release would look like a press.
    static func isDown(key: UInt16, flags: UInt) -> Bool? {
        let (either, left, right): (UInt, UInt, UInt)
        switch key {
        case command: (either, left, right) = (0x10_0000, 0x08, 0x10)
        case option: (either, left, right) = (0x08_0000, 0x20, 0x40)
        default: return nil
        }
        // Some keyboards and tools don't say which side it was.
        return flags & right != 0 || (flags & either != 0 && flags & left == 0)
    }
}
