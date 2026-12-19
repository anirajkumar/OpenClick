import AppKit
import SwiftUI

@MainActor
enum HistoryWindow {
    private static var window: NSWindow?

    static func open() {
        window?.close()
        let made = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        made.title = "Past conversations"
        made.isReleasedWhenClosed = false
        made.level = .floating
        made.contentView = NSHostingView(rootView: HistoryView())
        made.center()
        NSApp.activate(ignoringOtherApps: true)
        made.makeKeyAndOrderFront(nil)
        window = made
    }
}

struct HistoryView: View {
    @State private var talks: [History.Talk] = History.talks()
    @State private var chosen: Set<Int> = []
    @State private var search = ""
    @State private var confirming = false
    @AppStorage(AppLog.key) private var keepLog = false

    private var shown: [History.Talk] {
        talks.reversed().filter { search.isEmpty || $0.lines.joined().localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 10) {
            TextField("Search", text: $search).textFieldStyle(.roundedBorder)
            if shown.isEmpty {
                Spacer()
                Text(keepLog ? "Nothing here yet." : "Keeping a log is off, so nothing is saved.").foregroundStyle(.secondary)
                Spacer()
            } else {
                List(shown) { talk in
                    Toggle(isOn: Binding(get: { chosen.contains(talk.id) },
                                         set: { if $0 { chosen.insert(talk.id) } else { chosen.remove(talk.id) } })) {
                        TalkRow(talk: talk)
                    }
                    .toggleStyle(.checkbox)
                }
            }
            HStack {
                Button(shown.allSatisfy { chosen.contains($0.id) } && !shown.isEmpty ? "Select none" : "Select all") {
                    let ids = Set(shown.map(\.id))
                    if ids.isSubset(of: chosen) { chosen.subtract(ids) } else { chosen.formUnion(ids) }
                }
                Spacer()
                Text("Saved only on this Mac").font(.caption).foregroundStyle(.secondary)
                Button("Delete \(chosen.count) selected", role: .destructive) { confirming = true }
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(14)
        .frame(minWidth: 460, minHeight: 420)
        .confirmationDialog("Delete \(chosen.count) conversation\(chosen.count == 1 ? "" : "s")? This can't be undone.", isPresented: $confirming) {
            Button("Delete", role: .destructive) { delete() }
        }
    }

    private func delete() {
        let gone = talks.filter { chosen.contains($0.id) }
        History.delete(gone)
        // The same requests may be in "recent tasks", which the AI is given.
        var memory = Memory.load()
        memory.forgetRecent(gone.compactMap(\.ask))
        memory.save()
        AgentWindowController.shared.agent.clearLog()
        chosen = []
        talks = History.talks()
    }
}

struct TalkRow: View {
    let talk: History.Talk

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(talk.date, format: .dateTime.day().month().hour().minute().second()).font(.caption2).foregroundStyle(.secondary)
            if let ask = talk.ask { Text(ask).font(.system(size: 12, weight: .semibold)) }
            if let reply = talk.replies.last { Text(reply).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(3) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
