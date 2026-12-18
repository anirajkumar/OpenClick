import Foundation

/// The last few drawn models, kept on this Mac so they reopen without a new AI request.
struct DiagramLibrary {
    struct Item: Codable, Equatable {
        let question: String
        let diagram: Diagram
    }

    static let maxItems = 20
    static var defaultFile: URL {
        Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("models.json")
    }

    private(set) var items: [Item] = []

    static func load(from file: URL = defaultFile) -> DiagramLibrary {
        let items = (try? JSONDecoder().decode([Item].self, from: Data(contentsOf: file))) ?? []
        return DiagramLibrary(items: items)
    }

    /// Newest first; drawing the same thing again replaces the old one.
    mutating func add(_ diagram: Diagram, question: String) {
        items.removeAll { $0.diagram.title == diagram.title }
        items.insert(Item(question: question, diagram: diagram), at: 0)
        items = Array(items.prefix(Self.maxItems))
    }

    func save(to file: URL = defaultFile) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) {
            try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }

    /// Your own real models: "heart.usdz" in this folder is shown for "show me a human heart in 3D".
    static var modelsFolder: URL { Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("3D Models", isDirectory: true) }
    static let modelTypes: Set = ["usdz", "usda", "usdc", "obj", "stl", "dae", "scn", "ply"]

    static func model(for task: String, among files: [URL]) -> URL? {
        guard DiagramRequest.matches(task) else { return nil }
        let asked = Set(words(task))
        // The most specific name wins: "iphone 13" over "iphone".
        return files.filter { modelTypes.contains($0.pathExtension.lowercased()) }
            .map { (url: $0, name: words($0.deletingPathExtension().lastPathComponent)) }
            .filter { !$0.name.isEmpty && $0.name.allSatisfy(asked.contains) }
            .max { $0.name.count < $1.name.count }?.url
    }

    static func ownModel(for task: String) -> URL? {
        model(for: task, among: (try? FileManager.default.contentsOfDirectory(at: modelsFolder, includingPropertiesForKeys: nil)) ?? [])
    }

    /// Parts and explanations already written for this model: "heart.usdz" takes those of "The Human Heart".
    func explanation(for file: URL) -> Diagram? {
        let name = Self.words(file.deletingPathExtension().lastPathComponent)
        return items.first { item in name.allSatisfy(Self.words(item.diagram.title).contains) }?.diagram
    }

    /// The words that name the thing: "can you draw a T-Rex in 3D again" is "trex".
    private static func subject(_ text: String) -> String {
        let filler: Set = ["show", "open", "reopen", "bring", "again", "back", "last", "saved", "me", "the", "that", "a", "an",
                           "my", "it", "up", "please", "can", "could", "you", "try", "to", "model", "drawing", "diagram",
                           "3d", "in", "of", "one", "draw", "explain", "make", "render", "how", "works", "work"]
        return words(text).filter { !filler.contains($0) }.joined()
    }

    private static func words(_ text: String) -> [String] {
        var t = " " + text.lowercased().replacingOccurrences(of: "-", with: "") + " "
        for spoken in [" three d ", " 3 d "] { t = t.replacingOccurrences(of: spoken, with: " 3d ") }
        return t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The saved model for a repeated request, or for "show the T-Rex again". Nil means draw or do something else.
    func find(_ task: String) -> Diagram? {
        let words = Self.words(task)
        // "A new one" asks for a fresh drawing; "this" is about whatever is on screen now.
        if words.contains(where: ["new", "redraw", "fresh", "different", "another", "this", "screen"].contains) { return nil }
        let asksBack = words.contains(where: ["show", "open", "reopen", "bring"].contains)
            && words.contains(where: ["again", "back", "last", "saved", "reopen", "3d", "model"].contains)
        guard asksBack || DiagramRequest.matches(task) else { return nil }
        let wanted = Self.subject(task)
        if wanted.isEmpty {
            return asksBack && words.contains(where: ["model", "drawing", "diagram", "3d"].contains) ? items.first?.diagram : nil
        }
        guard wanted.count >= 3 else { return nil }
        return items.first {
            let title = Self.subject($0.diagram.title), asked = Self.subject($0.question)
            // A repeated request must name the same thing; "again" may name just part of it.
            return title == wanted || asked == wanted || asksBack && (title.contains(wanted) || asked.contains(wanted))
        }?.diagram
    }
}
