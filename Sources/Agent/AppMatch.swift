import Foundation

/// How a word sounds, roughly: its consonants. "Purchase" and "perch" come out one letter apart. Pure.
enum Sounds {
    static func squash(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    static func skeleton(_ text: String) -> String {
        var s = squash(text)
        for (from, to) in [("ch", "x"), ("sh", "s"), ("ph", "f"), ("ck", "k"), ("q", "k"), ("c", "k"), ("z", "s")] { s = s.replacingOccurrences(of: from, with: to) }
        var kept = ""
        for letter in s where !"aeiouyhw".contains(letter) && kept.last != letter { kept.append(letter) }
        return kept
    }

    /// How many letters have to be added, dropped or changed.
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in a.indices {
            var corner = row[0]
            row[0] = i + 1
            for j in b.indices {
                let next = min(row[j + 1] + 1, row[j] + 1, corner + (a[i] == b[j] ? 0 : 1))
                corner = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}

/// Which installed app was meant, when the name was run together, spelled out or misheard. Pure.
enum AppMatch {
    enum Found: Equatable {
        case sure(Int)
        /// Close enough to ask about, not to open.
        case maybe(Int)
    }

    /// "My recently developed Tree Perch app" is Tree Perch.
    static func bare(_ said: String) -> String {
        said.lowercased().replacingOccurrences(of: #"^((the|my|our|a|new|newly|recently|just|own|latest|developed|built|made|created|installed) )+(?=\S)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\S)( app| application|\.app)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func find(_ said: String, in names: [String]) -> Found? {
        let lowered = names.map { $0.lowercased() }
        for name in [said.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces), bare(said)] where !name.isEmpty {
            if let exact = lowered.firstIndex(of: name) ?? names.firstIndex(where: { Sounds.squash($0) == Sounds.squash(name) && !Sounds.squash(name).isEmpty })
                ?? lowered.firstIndex(where: { $0.contains(name) }) { return .sure(exact) }
        }
        // Every way it may have been meant: as heard, or without a word that only repeats or spells another.
        let words = bare(said).split(separator: " ").map(String.init), sounds = words.map(Sounds.skeleton)
        var ways = [words]
        if words.count > 2 {
            for i in words.indices where words.indices.contains(where: { $0 != i && sounds[i].count > 1 && sounds[$0].count > 1 && Sounds.distance(sounds[i], sounds[$0]) <= 1 }) {
                ways.append(words.enumerated().filter { $0.offset != i }.map(\.element))
            }
        }
        /// The only one that fits; copies of one app count once.
        func only(_ fits: (String) -> Bool) -> Int? {
            let found = names.indices.filter { fits(names[$0]) }
            return Set(found.map { Sounds.squash(names[$0]) }).count == 1 ? found.first : nil
        }
        let heard = ways.map { Sounds.skeleton($0.joined()) }
        if let same = only({ let own = Sounds.skeleton($0); return own.count >= 4 && heard.contains(own) }) { return .sure(same) }
        let spelled = ways.map { Sounds.squash($0.joined()) }
        return only { name in
            let own = Sounds.skeleton(name), letters = Sounds.squash(name)
            return own.count >= 5 && heard.contains { Sounds.distance($0, own) <= 1 }
                || letters.count >= 8 && spelled.contains { Sounds.distance($0, letters) <= 2 }
        }.map(Found.maybe)
    }

    /// Apps Spotlight knows of that you would mean by name: not parts of other apps, leftovers, backups or fresh downloads.
    static func isSensible(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.last?.hasSuffix(".app") == true, !parts.dropLast().contains(where: { $0.hasSuffix(".app") || $0.hasPrefix(".") }) else { return false }
        return Set(parts).isDisjoint(with: ["Library", "System", "Volumes", "Downloads", "DerivedData", "Intermediates.noindex", "node_modules", "private", "Backups"])
            && !parts.contains { $0.hasSuffix("-iphonesimulator") || $0.hasSuffix("-iphoneos") }
    }

    static func question(_ name: String, closest: String) -> String { "I couldn't find an app called \(name). Did you mean \(spoken(closest))?" }

    /// "Yes" to that question, as the request it stands for.
    static func accepted(_ answer: String, after reply: String) -> String? {
        guard DirectMessage.isYes(answer) || answer.lowercased().hasPrefix("yes open"), reply.hasPrefix("I couldn't find an app called "), reply.hasSuffix("?"),
              let asked = reply.range(of: ". Did you mean ", options: .backwards) else { return nil }
        return "open \(reply[asked.upperBound...].dropLast())"
    }

    /// For the speech recogniser: "TreePerch" as it is said.
    static func spoken(_ name: String) -> String {
        name.replacingOccurrences(of: #"(?<=[a-z])(?=[A-Z])"#, with: " ", options: .regularExpression)
    }
}
