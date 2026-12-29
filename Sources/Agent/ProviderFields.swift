import SwiftUI

/// Pick who plans the steps, then paste that provider's key. Used by setup, Connect and Settings.
struct ProviderFields: View {
    @Binding var apiKey: String
    @AppStorage(AIProvider.defaultsKey) private var chosen = AIProvider.claude.rawValue
    @State private var model = AIProvider.current.model
    @AppStorage(AIProvider.customURLKey) private var address = ""
    /// Whose key is in the field: the menu may already say another.
    @State private var shown = AIProvider.current

    private var provider: AIProvider { AIProvider(rawValue: chosen) ?? .claude }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("AI provider", selection: $chosen) {
                ForEach(AIProvider.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.menu).labelsHidden()
            if provider == .custom {
                TextField("https://your-service.example/v1", text: $address).textFieldStyle(.roundedBorder)
                if !address.isEmpty && AIProvider.customEndpoint(address) == nil {
                    Text("Use an https:// address, or http://127.0.0.1 for this Mac.")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
            if provider != .ollama {
                SecureField(provider == .custom ? "API key, if it needs one" : "Paste your \(provider.title) API key", text: $apiKey).textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("Model").font(.system(size: 12))
                TextField(provider.defaultModel.isEmpty ? "model name" : provider.defaultModel, text: $model).textFieldStyle(.roundedBorder)
                    .onChange(of: model) { UserDefaults.standard.set($0, forKey: provider.modelKey) }
            }
            if let link = keyPage { Link("Get a key", destination: link).font(.system(size: 12)) }
            if AppSettingsStorage.isLocked {
                Text("macOS didn’t let OpenClick open your saved keys, so changes here last only until you quit. Quit, open it again and choose Always Allow.")
                    .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // The key saves itself, so closing the window, quitting or choosing another provider can't lose it.
        .task(id: apiKey) {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { store() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in store() }
        .onDisappear(perform: store)
        .onChange(of: chosen) { _ in
            store()
            shown = provider
            apiKey = AppSettingsStorage.load(account: provider.keyAccount) ?? ""
            model = provider.model
        }
    }

    private func store() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key != "local", key != AppSettingsStorage.load(account: shown.keyAccount) ?? "" else { return }
        AppSettingsStorage.save(key, account: shown.keyAccount)
    }

    private var keyPage: URL? {
        switch provider {
        case .claude: return URL(string: "https://console.anthropic.com/settings/keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .ollama: return URL(string: "https://ollama.com/download")
        case .openrouter: return URL(string: "https://openrouter.ai/keys")
        case .custom: return nil
        }
    }

    private var hint: String {
        switch provider {
        case .claude: return "Best tested here. The key stays on this Mac and is sent only to Anthropic."
        case .openai: return "New and less tested than Claude. Screenshots go to OpenAI."
        case .gemini: return "New and less tested than Claude. Screenshots go to Google; on a free key Google may use them to improve its products."
        case .openrouter: return "Hundreds of models through one key; type the model’s name from their list. It must see images and use tools. Screenshots go to OpenRouter and the model’s maker."
        case .custom: return "Any OpenAI-compatible service or server. Your screenshots and key go to the address above, so only use one you trust."
        case .ollama: return "Free, and with a local model nothing leaves this Mac. Expect missed clicks. Install Ollama, then run: ollama pull \(provider.defaultModel)"
        }
    }
}
