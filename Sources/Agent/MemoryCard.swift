import SwiftUI

/// Settings: see and delete what is remembered.
struct MemoryFields: View {
    @AppStorage(Memory.recentKey) private var rememberRecent = false
    @State private var memory = Memory.load()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Remember my recent tasks", isOn: $rememberRecent).font(.system(size: 12))
                .onChange(of: rememberRecent) { on in if !on { change { $0.recent = []; $0.summary = nil } } }
            Text("Kept in a file on this Mac, summarised once a day. It goes along with requests to your AI provider. Say “remember …” to add a fact.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(memory.facts, id: \.self) { fact in
                HStack {
                    Text(fact).font(.system(size: 12))
                    Spacer()
                    Button { change { $0.facts.removeAll { $0 == fact } } } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).accessibilityLabel("Forget \(fact)")
                }
            }
            if !memory.facts.isEmpty || !memory.recent.isEmpty {
                Button("Clear all (\(memory.facts.count) facts, \(memory.recent.count) recent tasks)") { change { $0 = Memory() } }
            }
        }
        .onAppear { memory = Memory.load() }
    }

    private func change(_ edit: (inout Memory) -> Void) {
        memory = Memory.load()
        edit(&memory)
        memory.save()
    }
}
