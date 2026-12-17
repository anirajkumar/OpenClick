import Foundation

/// A step-by-step guide to a "how do I…" question. Model output is bounded here. Pure.
struct Tutorial: Equatable {
    struct Step: Equatable {
        let title, detail: String
    }

    let title: String
    let steps: [Step]

    static let maxSteps = 12

    static func parse(_ reply: String) -> Tutorial? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let root = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any]
        else { return nil }
        let steps: [Step] = (root["steps"] as? [[String: Any]] ?? []).prefix(maxSteps).compactMap { step in
            let title = String((step["title"] as? String ?? "").prefix(80))
            let detail = String((step["detail"] as? String ?? "").prefix(500))
            return title.isEmpty || detail.isEmpty ? nil : Step(title: title, detail: detail)
        }
        guard !steps.isEmpty else { return nil }
        return Tutorial(title: String((root["title"] as? String ?? "How to").prefix(80)), steps: steps)
    }

    private static let opening = #"^(hey click[, ]+)?(please |can you |could you )?"#

    private static func lead(_ task: String) -> String {
        task.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ":", with: "")
    }

    /// "Show me how to…": OpenClick does it, explaining each step.
    static func isDemo(_ task: String) -> Bool {
        lead(task).range(of: opening + #"(show me how (to|i |we )|teach me (how )?to |teach me how i )"#,
                         options: .regularExpression) != nil
    }

    /// "Guide me…", "how do I…": you do it, OpenClick points.
    static func matches(_ task: String) -> Bool {
        let t = lead(task)
        let asks = opening + #"(guide me|how (to|do (i|you|we)|can (i|we)|should i)|where (do|can) (i|we)|where to (check|find|change|see)|show me where|(give me )?(a )?(tutorial|step by step)|walk me through how|what are the steps)\b"#
        return !isDemo(task) && t.range(of: asks, options: .regularExpression) != nil
            && t.range(of: #"\bhow (to|do (i|you)) (say|pronounce|spell)\b"#, options: .regularExpression) == nil
    }

    /// "Resume" after a task was stopped partway.
    static func isResume(_ said: String) -> Bool {
        var t = lead(said)
        if t.hasPrefix("hey click ") { t = String(t.dropFirst(10)) }
        return ["resume", "continue", "carry on", "keep going", "resume the task", "resume that"].contains(t)
    }

    enum Command: Equatable { case next, back, again, show, close, youDoIt }

    /// Only whole phrases, so ordinary requests still work while a guide is open.
    static func command(_ said: String) -> Command? {
        var t = said.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if t.hasPrefix("hey click ") { t = String(t.dropFirst(10)) }
        switch t {
        case "next", "next step", "done", "okay next", "ok next", "continue": return .next
        case "back", "previous", "previous step", "go back": return .back
        case "repeat", "again", "repeat that", "say that again", "repeat the step": return .again
        case "show me", "show me where", "point to it": return .show
        case "you do it", "do it for me": return .youDoIt
        case "close the tutorial", "close tutorial", "close the guide", "stop the tutorial", "end tutorial": return .close
        default: return nil
        }
    }

    static let prompt = """
    You are a patient teacher for someone using a Mac. Reply with JSON only, no other text:
    {"title":"short title","steps":[{"title":"a few words","detail":"one to three plain spoken sentences"}]}
    Give 3 to 10 steps in order. In each, say exactly what to click or type, where it is, and what they should then see.
    Cover macOS settings, apps and websites from what you know. If menus may differ between versions, say what to look for.
    Never ask them to tell you a password or code; tell them to type it themselves.
    """

    static func requestBody(question: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "model": "claude-sonnet-5-5",
            "max_tokens": 3000,
            "thinking": ["type": "between_tools"],
            "output_config": ["effort": "low"],
            "system": prompt,
            "messages": [ComputerUseProtocol.userTextMessage(question)],
        ], options: [.sortedKeys])
    }
}
