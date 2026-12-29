import Foundation

/// Who plans the steps. Claude speaks the app's own request shape; the others are
/// translated to and from the OpenAI chat-completions shape they all accept.
/// Pure, so it is unit-tested. Each key is only ever sent to its own provider.
enum AIProvider: String, CaseIterable, Identifiable {
    case claude, openai, gemini, openrouter, ollama, custom

    static let customURLKey = "OpenClickCustomAIURL"

    /// Any other service or model server with an OpenAI-compatible API. Plain HTTP only to this Mac.
    static func customEndpoint(_ text: String) -> URL? {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while address.hasSuffix("/") { address.removeLast() }
        guard let url = URL(string: address), let host = url.host, !host.isEmpty, url.user == nil,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)) else { return nil }
        return address.hasSuffix("/chat/completions") ? url : url.appendingPathComponent("chat/completions")
    }

    static let defaultsKey = "OpenClickAIProvider"
    static var current: AIProvider {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(AIProvider.init) ?? .claude
    }

    var id: String { rawValue }
    var needsKey: Bool { self != .ollama && self != .custom }   // a custom server may want none
    var keyAccount: String { self == .claude ? "anthropic_api_key" : "\(rawValue)_api_key" }
    var modelKey: String { "OpenClickModel.\(rawValue)" }

    var title: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "OpenAI"
        case .gemini: return "Gemini"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama"
        case .custom: return "Custom"
        }
    }

    var defaultModel: String {
        switch self {
        case .claude: return ComputerUseConfig.defaultModel
        case .openai: return "gpt-6-luna"
        case .gemini: return "gemini-3.5-flash-lite"
        case .ollama: return "bonsai-2:4b"
        case .openrouter, .custom: return ""   // there are hundreds: you name it
        }
    }

    var model: String {
        let saved = (UserDefaults.standard.string(forKey: modelKey) ?? "").trimmingCharacters(in: .whitespaces)
        return saved.isEmpty ? defaultModel : saved
    }

    var endpoint: URL {
        switch self {
        case .claude: return ComputerUseConfig.endpoint
        case .openai: return URL(string: "https://api.openai.com/v1/chat/completions")!
        case .gemini: return URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")!
        case .ollama: return URL(string: "http://127.0.0.1:11434/v1/chat/completions")!   // this Mac only
        case .openrouter: return URL(string: "https://openrouter.ai/api/v1/chat/completions")!
        case .custom:   // an address that isn't allowed goes nowhere
            return Self.customEndpoint(UserDefaults.standard.string(forKey: Self.customURLKey) ?? "")
                ?? URL(string: "http://127.0.0.1:9/invalid")!
        }
    }
}

/// Translates the app's Claude-shaped requests and replies to chat completions.
enum ChatCompletions {
    private static let point: [String: Any] = ["type": "array", "items": ["type": "integer"], "minItems": 2, "maxItems": 2,
                                               "description": "[x, y] in screenshot pixels"]
    private static let text: [String: Any] = ["type": "string"]
    private static let number: [String: Any] = ["type": "number"]
    private static let held: [String: Any] = ["type": "string", "description": "Optional keys to hold meanwhile: shift, ctrl, alt, super (Command), or joined with +"]

    /// The computer toolset written out as ordinary functions, with the same names and inputs.
    private static let computerActions: [(name: String, about: String, properties: [String: Any], required: [String])] = [
        ("screenshot", "Look at the screen.", [:], []),
        ("left_click", "Click.", ["coordinate": point, "text": held], ["coordinate"]),
        ("right_click", "Right-click.", ["coordinate": point, "text": held], ["coordinate"]),
        ("middle_click", "Middle-click.", ["coordinate": point, "text": held], ["coordinate"]),
        ("double_click", "Double-click.", ["coordinate": point, "text": held], ["coordinate"]),
        ("triple_click", "Triple-click.", ["coordinate": point, "text": held], ["coordinate"]),
        ("mouse_move", "Move the pointer.", ["coordinate": point], ["coordinate"]),
        ("left_click_drag", "Drag from one point to another.", ["start_coordinate": point, "coordinate": point, "text": held],
         ["start_coordinate", "coordinate"]),
        ("scroll", "Scroll.", ["coordinate": point, "scroll_direction": ["type": "string", "enum": ["up", "down", "left", "right"]],
                               "scroll_amount": number, "text": held], ["scroll_direction"]),
        ("type", "Type text.", ["text": text], ["text"]),
        ("key", "Press a key or shortcut, such as Return or cmd+t.", ["text": text], ["text"]),
        ("wait", "Wait some seconds.", ["duration": number], ["duration"]),
        ("cursor_position", "Where the pointer is.", [:], []),
    ]
    private static var computerNames: Set<String> { Set(computerActions.map(\.name)) }

    private static func function(_ name: String, _ about: String, _ parameters: Any) -> [String: Any] {
        ["type": "function", "function": ["name": name, "description": about, "parameters": parameters]]
    }

    static func request(from body: Data, provider: AIProvider, model: String) throws -> Data {
        guard let source = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw ComputerUseProtocolError.invalidResponse
        }
        var system = source["system"] as? String
            ?? (source["system"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
        system = system.replacingOccurrences(of: "Anthropic's Claude", with: "a \(provider.title) model")
        var messages: [[String: Any]] = [["role": "system", "content": system]]

        for message in source["messages"] as? [[String: Any]] ?? [] {
            let blocks = message["content"] as? [[String: Any]]
                ?? [["type": "text", "text": message["content"] as? String ?? ""]]
            if message["role"] as? String == "assistant" {
                var reply: [String: Any] = ["role": "assistant"]
                reply["content"] = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
                let calls: [[String: Any]] = blocks.filter { $0["type"] as? String == "tool_use" }.map { block in
                    let input = (try? JSONSerialization.data(withJSONObject: block["input"] ?? [String: Any](), options: [.sortedKeys])) ?? Data()
                    var call: [String: Any] = ["id": block["id"] ?? "", "type": "function",
                                               "function": ["name": block["name"] ?? "", "arguments": String(decoding: input, as: UTF8.self)]]
                    // Gemini insists on getting this back.
                    if let extra = block["extra_content"] { call["extra_content"] = extra }
                    return call
                }
                if !calls.isEmpty { reply["tool_calls"] = calls }
                messages.append(reply)
                continue
            }
            var parts: [[String: Any]] = []
            var pictures: [[String: Any]] = []
            for block in blocks {
                if block["type"] as? String == "tool_result" {
                    let inner = block["content"] as? [[String: Any]] ?? []
                    let said = block["content"] as? String
                        ?? inner.compactMap { $0["text"] as? String }.joined(separator: "\n")
                    messages.append(["role": "tool", "tool_call_id": block["tool_use_id"] ?? "",
                                     "content": said.isEmpty ? "Done." : said])
                    pictures += inner.compactMap(picture)
                } else if let image = picture(block) {
                    parts.append(image)
                } else if let words = block["text"] as? String {
                    parts.append(["type": "text", "text": words])
                }
            }
            // Tool messages can't carry pictures here, so the screenshot follows as its own message.
            if !pictures.isEmpty { parts = [["type": "text", "text": "The screen after those actions:"]] + pictures + parts }
            if !parts.isEmpty { messages.append(["role": "user", "content": parts]) }
        }

        var request: [String: Any] = ["model": model, "messages": messages]
        request[provider == .openai ? "max_completion_tokens" : "max_tokens"] = source["max_tokens"] ?? ComputerUseConfig.maxTokens
        if provider == .openai { request["reasoning_effort"] = "none" }   // required for function calling
        let tools: [[String: Any]] = (source["tools"] as? [[String: Any]] ?? []).flatMap { tool -> [[String: Any]] in
            if tool["type"] as? String == ComputerUseConfig.toolType {
                return computerActions.map {
                    function($0.name, $0.about, ["type": "object", "properties": $0.properties, "required": $0.required])
                }
            }
            return [function(tool["name"] as? String ?? "", tool["description"] as? String ?? "",
                             tool["input_schema"] ?? ["type": "object"])]
        }
        if !tools.isEmpty { request["tools"] = tools }
        return try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
    }

    private static func picture(_ block: [String: Any]) -> [String: Any]? {
        guard block["type"] as? String == "image", let source = block["source"] as? [String: Any],
              let data = source["data"] as? String else { return nil }
        let type = source["media_type"] as? String ?? "image/jpeg"
        return ["type": "image_url", "image_url": ["url": "data:\(type);base64,\(data)"]]
    }

    /// Rewrites a reply into the Claude shape `ComputerUseProtocol.parseResponse` reads. Errors pass through.
    static func response(from data: Data) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: data)
        if let list = object as? [Any], let first = list.first { object = first }   // Gemini wraps errors in a list
        guard let root = object as? [String: Any] else { throw ComputerUseProtocolError.invalidResponse }
        if let error = root["error"] {
            let message = (error as? [String: Any])?["message"] as? String ?? error as? String ?? "Unknown API error"
            return try JSONSerialization.data(withJSONObject: ["error": ["message": message]])
        }
        guard let choice = (root["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any] else { throw ComputerUseProtocolError.invalidResponse }
        let finish = choice["finish_reason"] as? String, cutOff = finish == "length"
        var content: [[String: Any]] = []
        if let words = message["content"] as? String, !words.isEmpty { content.append(["type": "text", "text": words]) }
        for (index, call) in (message["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
            guard let function = call["function"] as? [String: Any], let name = function["name"] as? String else { continue }
            let raw = function["arguments"] as? String ?? "{}"
            // A half-written call must never become an action with missing values.
            guard let input = try? JSONSerialization.jsonObject(with: Data((raw.isEmpty ? "{}" : raw).utf8)) as? [String: Any] else {
                if cutOff { continue }   // the length limit: the model is asked to go on in smaller pieces
                throw ComputerUseProtocolError.invalidResponse
            }
            let id = (call["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "call_\(UUID().uuidString)_\(index)"
            var block: [String: Any] = ["type": "tool_use", "id": id, "name": name, "input": input]
            if computerNames.contains(name) { block["toolset_name"] = "computer" }
            if let extra = call["extra_content"] { block["extra_content"] = extra }
            content.append(block)
        }
        if content.isEmpty && cutOff { content.append(["type": "text", "text": "…"]) }
        let stop = finish == "content_filter" || message["refusal"] is String ? "refusal"
            : content.contains { $0["type"] as? String == "tool_use" } ? "tool_use" : cutOff ? "max_tokens" : "end_turn"
        // The token counts, in Claude's names, for the local usage log.
        let used = root["usage"] as? [String: Any]
        let usage: [String: Any] = ["input_tokens": used?["prompt_tokens"] ?? 0, "output_tokens": used?["completion_tokens"] ?? 0]
        return try JSONSerialization.data(withJSONObject: ["content": content, "stop_reason": stop, "usage": usage])
    }
}
