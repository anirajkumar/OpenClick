import Foundation

/// Tokens OpenClick itself used, per day and model, kept on this Mac. Costs are estimates from
/// list prices; the provider's bill is the real figure. Pure apart from load and save.
struct UsageLog: Codable, Equatable {
    struct Count: Codable, Equatable {
        var requests = 0, input = 0, output = 0, cacheRead = 0, cacheWrite = 0
        var tokens: Int { input + output + cacheRead + cacheWrite }

        static func + (a: Count, b: Count) -> Count {
            Count(requests: a.requests + b.requests, input: a.input + b.input, output: a.output + b.output,
                  cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite)
        }
    }

    /// "2026-12-17" -> model -> what it used.
    var days: [String: [String: Count]] = [:]
    var lastModel = ""
    var last = Count()

    /// US dollars per million tokens: input, output, cache read. Only prices we know.
    static let prices: [(prefix: String, input: Double, output: Double, cacheRead: Double)] = [
        ("claude-haiku-5-5", 0.10, 0.50, 0.01), ("claude-sonnet-5-5", 2, 10, 0.10), ("claude-opus-5-5", 4, 20, 0.20),
    ]

    static func cost(_ count: Count, model: String) -> Double? {
        if model.hasPrefix("ollama/") { return 0 }   // runs on this Mac
        guard let p = prices.first(where: { model.hasPrefix($0.prefix) }) else { return nil }
        return (Double(count.input) * p.input + Double(count.cacheWrite) * p.input * 1.25
                + Double(count.cacheRead) * p.cacheRead + Double(count.output) * p.output) / 1_000_000
    }

    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Reads the token counts from a reply in the Claude shape.
    mutating func add(reply: Data, model: String, date: Date = Date()) {
        guard let root = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              let usage = root["usage"] as? [String: Any] else { return }
        func number(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        let count = Count(requests: 1, input: number("input_tokens"), output: number("output_tokens"),
                          cacheRead: number("cache_read_input_tokens"), cacheWrite: number("cache_creation_input_tokens"))
        guard count.tokens > 0 else { return }
        let key = Self.day(date)
        days[key, default: [:]][model] = (days[key]?[model] ?? Count()) + count
        lastModel = model
        last = count
        for old in days.keys.sorted().dropLast(400) { days[old] = nil }
    }

    static var defaultFile: URL { Memory.defaultFile.deletingLastPathComponent().appendingPathComponent("usage.json") }

    static func load(from file: URL = defaultFile) -> UsageLog {
        (try? JSONDecoder().decode(UsageLog.self, from: Data(contentsOf: file))) ?? UsageLog()
    }

    func save(to file: URL = defaultFile) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) {
            try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
}

/// "How much have I spent this week?" Answered from the log, with no AI call.
struct UsageQuestion: Equatable {
    enum Kind: Equatable { case cost, tokens, requests, breakdown, last, model }
    enum Period: String, Equatable {
        case today, yesterday, week = "this week", lastWeek = "last week", month = "this month", lastMonth = "last month",
             sevenDays = "in the last seven days", all = "so far"
    }

    let kind: Kind
    var period: Period = .today

    /// `text` is lower case with punctuation removed.
    static func parse(_ text: String) -> UsageQuestion? {
        func has(_ pattern: String) -> Bool { text.range(of: "\\b(?:" + pattern + ")\\b", options: .regularExpression) != nil }
        if has("(which|what) (ai|model|ai model|provider) (am i|are you|is this) (using|on)|(which|what) (ai )?(model|provider) is (this|being used)") {
            return UsageQuestion(kind: .model)
        }
        // It has to be about the AI: money or tokens in general are ordinary questions.
        guard has("api (cost|bill|usage|spend|spending|tokens?|calls|requests?)|(cost|spent|spend|money|used).*\\bapi|api.*\\b(cost|used)|(tokens?) .*(used|spent|have i|did i)|(my|how many) tokens?|tokens? used|ai (cost|bill|usage|spend)|(my|openclick|claude) (usage|spend|spending|bill)|usage (report|summary)|(last|that) (request|task|question|command) cost|have (i|you) (spent|used) (on (ai|you)|so far|today|yesterday|this week|this month)|have you cost")
        else { return nil }
        guard has("how (much|many)|what|show|tell|usage|report|summary|tokens? used") else { return nil }
        let period: Period = has("yesterday") ? .yesterday : has("last week") ? .lastWeek : has("this week|the week|weekly") ? .week
            : has("last month") ? .lastMonth : has("this month|the month|monthly") ? .month : has("(last|past) (7|seven) days") ? .sevenDays
            : has("so far|in total|total|all time|altogether|overall") && !has("today") ? .all : .today
        if has("(last|that) (request|task|question|command)") { return UsageQuestion(kind: .last) }
        if has("breakdown|by model|report|summary|most") { return UsageQuestion(kind: .breakdown, period: period) }
        if has("requests?|times|calls") { return UsageQuestion(kind: .requests, period: period) }
        if has("tokens?") && !has("cost|money|spent|spend") { return UsageQuestion(kind: .tokens, period: period) }
        return UsageQuestion(kind: .cost, period: period)
    }

    func includes(_ day: String, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        func key(_ offset: Int, from date: Date) -> String {
            UsageLog.day(calendar.date(byAdding: .day, value: offset, to: date) ?? date, calendar: calendar)
        }
        func within(_ component: Calendar.Component, _ back: Int) -> Bool {
            guard let date = calendar.date(byAdding: component, value: -back, to: now),
                  let span = calendar.dateInterval(of: component, for: date) else { return false }
            return day >= UsageLog.day(span.start, calendar: calendar)
                && day <= UsageLog.day(span.end.addingTimeInterval(-1), calendar: calendar)
        }
        switch period {
        case .today: return day == key(0, from: now)
        case .yesterday: return day == key(-1, from: now)
        case .week: return within(.weekOfYear, 0)
        case .lastWeek: return within(.weekOfYear, 1)
        case .month: return within(.month, 0)
        case .lastMonth: return within(.month, 1)
        case .sevenDays: return day >= key(-6, from: now) && day <= key(0, from: now)
        case .all: return true
        }
    }

    /// The first two sentences are spoken; anything after is for the window.
    func answer(from log: UsageLog, provider: String, model: String, now: Date = Date()) -> String {
        if kind == .model { return "You're using \(provider), model \(model)." }
        func money(_ value: Double) -> String {
            value == 0 ? "nothing" : value < 0.01 ? "less than one cent" : String(format: "about $%.2f", value)
        }
        func plural(_ n: Int, _ word: String) -> String { "\(n.formatted()) \(word)\(n == 1 ? "" : "s")" }
        if kind == .last {
            guard log.last.tokens > 0 else { return "I haven't made an AI request yet." }
            let price = UsageLog.cost(log.last, model: log.lastModel).map { "cost \(money($0)) and " } ?? ""
            return "The last request \(price)used \(plural(log.last.tokens, "token")). It was \(log.lastModel)."
        }
        var models: [String: UsageLog.Count] = [:]
        for (day, used) in log.days where includes(day, now: now) {
            for (name, count) in used { models[name] = (models[name] ?? UsageLog.Count()) + count }
        }
        let total = models.values.reduce(UsageLog.Count(), +)
        guard total.requests > 0 else { return "OpenClick has no AI usage recorded \(period.rawValue)." }
        let known = models.compactMap { UsageLog.cost($0.value, model: $0.key) }
        let unpriced = models.count - known.count
        let cost = known.isEmpty ? "I don't know this model's price" : money(known.reduce(0, +))
            + (unpriced > 0 ? " plus models I have no price for" : "")
        var reply: String
        switch kind {
        case .tokens: reply = "You used \(plural(total.tokens, "token")) \(period.rawValue). Cost: \(cost)."
        case .requests: reply = "OpenClick made \(plural(total.requests, "AI request")) \(period.rawValue). Cost: \(cost)."
        default:
            reply = "AI usage \(period.rawValue): \(cost). That's \(plural(total.requests, "request")) and \(plural(total.tokens, "token"))."
        }
        reply += " This is an estimate of what OpenClick used; your provider's bill is the exact figure."
        if kind == .breakdown {
            for (name, count) in models.sorted(by: { $0.value.tokens > $1.value.tokens }) {
                reply += "\n• \(name): \(plural(count.requests, "request")), \(plural(count.tokens, "token")), "
                    + (UsageLog.cost(count, model: name).map(money) ?? "price unknown")
            }
        }
        return reply
    }
}
