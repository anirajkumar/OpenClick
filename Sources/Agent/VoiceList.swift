import SwiftUI

/// The chosen voice on one line; "Change" opens a searchable list. Tap a name to choose it, play to hear it.
struct VoiceList: View {
    let provider: TTSProvider
    let apiKey: String
    let voices: [CloudVoice]
    @Binding var selection: String
    @State private var search = ""
    @State private var playing: String?
    @State private var error = ""
    @State private var expanded = false

    private var shown: [CloudVoice] {
        let words = search.lowercased().split(separator: " ")
        return voices.filter { voice in
            let text = (voice.name + " " + (voice.language.map(CloudSpeech.name) ?? "")).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let voice = voices.first(where: { $0.id == selection }) {
                    playButton(voice)
                    Text(voice.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                } else {
                    Text("No voice chosen from this list").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(expanded ? "Close" : "Change") { expanded.toggle(); search = "" }
            }
            if expanded { list }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange) }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search voices by name or language (\(voices.count))", text: $search)
                .textFieldStyle(.roundedBorder)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { row($0).id($0.id) }
                    }
                    .padding(4)
                }
                .frame(height: 210)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.25)))
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
            }
        }
    }

    private func playButton(_ voice: CloudVoice) -> some View {
        Button { play(voice) } label: {
            Image(systemName: playing == voice.id ? "waveform" : "play.fill")
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(voice.name)")
    }

    private func row(_ voice: CloudVoice) -> some View {
        let chosen = voice.id == selection
        return HStack(spacing: 8) {
            playButton(voice)
            Button { selection = voice.id; expanded = false } label: {
                HStack {
                    Text(voice.name).lineLimit(1)
                    Spacer()
                    if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(PanelStyle.orange) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(chosen ? PanelStyle.orange.opacity(0.18) : .clear))
    }

    private func play(_ voice: CloudVoice) {
        playing = voice.id
        error = ""
        Task {
            let problem = await Speaker.shared.preview(provider, voice: voice, apiKey: apiKey)
            if playing == voice.id { playing = nil; error = problem ?? "" }
        }
    }
}
