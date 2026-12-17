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

    static func shouldPaste(_ text: String) -> Bool {
        text.count >= pasteThreshold || text.contains("\n")
    }

    /// Puts `text` on the clipboard, runs `paste` (which sends Cmd+V), then restores the
    /// previous clipboard unless something else changed it in the meantime.
    static func with(text: String, paste: () throws -> Void) throws {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        try with(item: item, paste: paste)
    }

    /// The same for a file, which chat apps attach when pasted.
    static func with(file: URL, paste: () throws -> Void) throws {
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        try with(item: item, paste: paste)
    }

    private static func with(item: NSPasteboardItem, paste: () throws -> Void) throws {
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map(PreservedItem.init)

        board.clearContents()
        // Hint to clipboard managers not to record this temporary value.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.writeObjects([item])
        let expectedChangeCount = board.changeCount

        defer {
            // Give the target app time to read the clipboard before we put it back.
            Thread.sleep(forTimeInterval: 0.3)
            if board.changeCount == expectedChangeCount {
                board.clearContents()
                if !saved.isEmpty { board.writeObjects(saved.map { $0.makeItem() }) }
            }
        }
        try paste()
    }
}
