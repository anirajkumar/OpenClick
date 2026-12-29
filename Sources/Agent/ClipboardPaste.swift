import AppKit

/// Typing long text with synthetic key events is slow and drops characters, so
/// long text is pasted instead. The user's clipboard is snapshotted first and
/// restored afterwards.
private struct PreservedEntry {
    enum Value { case string(String), propertyList(Any), data(Data) }
    let type: NSPasteboard.PasteboardType
    let value: Value
}

private struct PreservedItem {
    let entries: [PreservedEntry]

    init(item: NSPasteboardItem) {
        entries = item.types.compactMap { type in
            if let s = item.string(forType: type) { return PreservedEntry(type: type, value: .string(s)) }
            if let p = item.propertyList(forType: type) { return PreservedEntry(type: type, value: .propertyList(p)) }
            if let d = item.data(forType: type) { return PreservedEntry(type: type, value: .data(d)) }
            return nil
        }
    }

    func makeItem() -> NSPasteboardItem {
        let item = NSPasteboardItem()
        for entry in entries {
            switch entry.value {
            case .string(let s): item.setString(s, forType: entry.type)
            case .propertyList(let p): item.setPropertyList(p, forType: entry.type)
            case .data(let d): item.setData(d, forType: entry.type)
            }
        }
        return item
    }
}

enum ClipboardPaste {
    /// Text at or above this length (or containing a newline) is pasted rather than typed.
    static let pasteThreshold = 24

    /// A slow app may read the clipboard well after Cmd+V, so what was there comes back this much later.
    static let restoreAfter: TimeInterval = 2
    private static var pending: (saved: [PreservedItem], change: Int, board: NSPasteboard)?
    private static var pasting = false

    /// Puts the user's own clipboard back now, unless something else was copied since. Main thread only.
    static func restore() {
        guard !pasting, let waiting = pending else { return }
        pending = nil
        guard waiting.board.changeCount == waiting.change else { return }
        waiting.board.clearContents()
        if !waiting.saved.isEmpty { waiting.board.writeObjects(waiting.saved.map { $0.makeItem() }) }
    }

    static func shouldPaste(_ text: String) -> Bool {
        text.count >= pasteThreshold || text.contains("\n")
    }

    /// Puts `text` on the clipboard, runs `paste` (which sends Cmd+V), then restores the
    /// previous clipboard unless something else changed it in the meantime.
    static func with(text: String, on board: NSPasteboard = .general, paste: () throws -> Void) throws {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        try with(item: item, on: board, paste: paste)
    }

    /// The same for a file, which chat apps attach when pasted.
    static func with(file: URL, paste: () throws -> Void) throws {
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        try with(item: item, on: .general, paste: paste)
    }

    private static func with(item: NSPasteboardItem, on board: NSPasteboard, paste: () throws -> Void) throws {
        // Straight after another paste, what is on the clipboard is ours: the user's own is still waiting.
        let waiting = pending.flatMap { $0.board.name == board.name && $0.change == board.changeCount ? $0.saved : nil }
        let saved = waiting ?? (board.pasteboardItems ?? []).map(PreservedItem.init)

        board.clearContents()
        // Hint to clipboard managers not to record this temporary value.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.writeObjects([item])
        let change = board.changeCount
        pending = (saved, change, board)
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreAfter) {
            if pending?.change == change, pending?.board.name == board.name { restore() }
        }
        pasting = true
        defer {
            // The key that comes next, such as Return, must not overtake the paste.
            Thread.sleep(forTimeInterval: 0.3)
            pasting = false
        }
        try paste()
    }
}
