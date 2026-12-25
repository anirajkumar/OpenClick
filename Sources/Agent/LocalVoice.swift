import Foundation
import NaturalLanguage

/// The offline voices (Supertonic 3): which text they may read, and how it is cut up.
enum LocalVoice: String, CaseIterable {
    case female, male

    /// Stored as the reply voice engine, next to the cloud providers' names.
    static let engine = "offline"
    static let key = "OpenClickOfflineVoice"
    static let languages = Set("ar bg cs da de el en es et fi fr hi hr hu id it ja ko lt lv nl pl pt ro ru sk sl sv tr uk vi"
        .split(separator: " ").map(String.init))

    var title: String { self == .female ? "Female" : "Male" }
    var number: Int { self == .female ? 0 : 5 }

    /// The language to read this in, or nil when the Mac's own voice has to (Telugu, for example).
    /// `chosen` is the language found among those picked in Settings; without one, English unless the
    /// writing says otherwise.
    static func language(for text: String, chosen: String?) -> String? {
        if let chosen { return languages.contains(chosen) ? chosen : nil }
        let foreign = text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value > 0x24F && !(0x1E00...0x1EFF).contains($0.value) }
        guard foreign else { return "en" }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage.map({ CloudSpeech.normalize($0.rawValue) }), languages.contains(found) else { return nil }
        return found
    }

    /// The voices' licence rules out medical advice, so replies that look like it use another voice.
    /// ponytail: English words only; a word list is a rough net, not a promise.
    static func looksMedical(_ text: String) -> Bool {
        text.range(of: #"\b(\d+ ?(mg|mcg|ml)|dos(e|es|age)|symptoms?|diagnos\w+|medicines?|medications?|medical|prescri\w+|treatments?|therap(y|ies)|antibiotics?|tablets? (a|per|every|twice|once)|painkillers?|ibuprofen|paracetamol|aspirin|insulin|vaccin\w+|disease|infections?|fever|blood (pressure|sugar)|cancer|tumou?rs?|diabet\w+|pregnan\w+|surgery|overdose|see a doctor|your doctor)\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Sentence by sentence, so the first one is heard early. Very long ones are cut at a comma or
    /// space, and scraps ("Hi.") go with the sentence after them.
    static func pieces(_ text: String, limit: Int = 200) -> [String] {
        var out: [String] = []
        var current = ""
        func close() {
            let done = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if done.contains(where: { $0.isLetter || $0.isNumber }) { out.append(done) }
            current = ""
        }
        let letters = Array(text)
        for (i, letter) in letters.enumerated() {
            current.append(letter)
            let spaceNext = i + 1 == letters.count || letters[i + 1].isWhitespace
            let ends = "。！？।".contains(letter) || (".!?".contains(letter) && spaceNext) || letter.isNewline
            if ends && current.count >= 12 { close(); continue }
            guard current.count >= limit else { continue }
            let cut = current.lastIndex { ",;:،、".contains($0) } ?? current.lastIndex { $0.isWhitespace }
            guard let cut, current.distance(from: current.startIndex, to: cut) > 40 else { close(); continue }
            let rest = String(current[current.index(after: cut)...])
            current = String(current[...cut])
            close()
            current = rest
        }
        close()
        return out
    }
}
