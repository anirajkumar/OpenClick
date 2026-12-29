import AppKit
import Foundation

/// Runs the Claude computer-use loop: screenshot -> model -> action -> repeat.
/// Stops on: task completion, step limit, Esc pressed twice, an API/executor error, or the Stop button.
/// Pauses when the user moves the mouse, and takes new instructions while it works.
@MainActor
final class ComputerUseAgent: ObservableObject {
    enum Phase: Equatable {
        case idle
        case running
        case finished
        case stopped(String)
        case failed(String)
    }

    static var apiKeyAccount: String { AIProvider.current.keyAccount }
    static let modelAccount = "anthropic_agent_model"

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var log: [String] = []
    /// After deleting history, so it doesn't stay on screen.
    func clearLog() { log = []; taskStart = 0; talks = [] }
    /// Where this task's lines begin: earlier ones stay so you can scroll back to them.
    private var taskStart = 0
    var taskLog: [String] { Array(log.dropFirst(taskStart)) }
    private func newTask() { log = Array(log.suffix(200)); taskStart = log.count }
    /// The last few requests and answers, kept in memory only, so follow-ups make sense.
    private var talks: [FollowUp.Talk] = []
    func followsUp(_ text: String) -> Bool { talks.last.map { Date().timeIntervalSince($0.at) < 600 } == true && FollowUp.matches(text) }
    var isAsking: Bool { FollowUp.isAsking(talks.last) }
    private func justBefore() -> String { FollowUp.note(talks) }
    @Published private(set) var stepCount = 0

    private var runTask: Task<Void, Never>?
    private var ticket = RunTicket()
    /// The run whose code is still executing, even if it was stopped.
    private var working: Int?
    /// The run this code belongs to; nil outside any run, such as the Stop button.
    @TaskLocal private static var current: Int?
    private var escapeMonitors: [Any] = []
    private var lastEscapeTime: Date?
    private let executor = ComputerActionExecutor()

    /// True while waiting for you to say "continue". Nothing is clicked, typed or sent meanwhile.
    @Published private(set) var isPaused = false
    /// Said while working, not yet passed on.
    private var changes: [String] = []
    private var wantsPause: String?
    /// Why the rest of this turn's actions are not done.
    private var skipping: String?
    /// Only the screen agent can change course; a single question to the model can't.
    private(set) var steerable = false
    private var toldToType = false
    /// Words to type could be anything, so such a task is never kept.
    private var isDictation: Bool { toldToType || DictationCommand.text(from: currentTask) != nil }

    /// Something you said or typed during a task. False when it can't be added to what is running.
    func tell(_ words: String) -> Bool {
        guard isRunning, steerable else { return false }
        changes.append(String(words.prefix(1000)))
        currentTask += "; " + words
        if DictationCommand.text(from: words) != nil { toldToType = true }
        log.append("You: \(words)")   // not through `append`: it may be something to type
        carryOn()
        return true
    }

    func pause(_ why: String = "Paused.") -> Bool {
        guard isRunning, steerable else { return false }
        if !isPaused { wantsPause = why; append("Paused: \(why)") }
        return true
    }

    /// Your word, after which only a new move of the mouse pauses it again.
    func carryOn() {
        wantsPause = nil
        isPaused = false
        executor.resetCursorTracking()
    }

    /// The model's closing sentence for the last run (read aloud when finished).
    @Published private(set) var finalReply = ""
    /// False for instant commands: the bar shows the result, but nothing is said aloud (it only slows you down).
    private(set) var speakFinal = true
    /// The reply shown by `showReply` is spoken by whoever called it.
    private(set) var spokenByCaller = false

    var isRunning: Bool { phase == .running }

    /// The chosen provider's key. Ollama runs on this Mac and needs none, so it always counts as connected.
    static func storedAPIKey() -> String {
        let saved = AppSettingsStorage.load(account: apiKeyAccount) ?? ""
        return saved.isEmpty && !AIProvider.current.needsKey ? "local" : saved
    }

    static func storedModel() -> String {
        AIProvider.current.model
    }

    // MARK: - Control

    private static var lastWarmUp = Date.distantPast

    /// Opens the connection to the API while you are still speaking. Sends nothing of yours.
    static func warmUp() {
        guard Date().timeIntervalSince(lastWarmUp) > 30, !storedAPIKey().isEmpty else { return }
        lastWarmUp = Date()
        var request = URLRequest(url: AIProvider.current.endpoint)
        request.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: request).resume()
    }

    func start(task: String, apiKey: String, model: String) {
        guard !isRunning else { return }
        var trimmedTask = task.trimmingCharacters(in: .whitespacesAndNewlines)
        if isAsking, let reply = talks.last?.reply, let open = AppMatch.accepted(trimmedTask, after: reply) { trimmedTask = open }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTask.isEmpty else { return }
        // "Remember …" and "forget …" are handled here: no model, nothing sent.
        if TalkMode.isAcknowledgment(trimmedTask), !(isAsking && FollowUp.agrees(trimmedTask)) {
            speakFinal = false
            finalReply = ""
            return
        }
        // A saved 3D model reopens with no key and no AI request.
        // Your own model is shown with a saved explanation; without one the AI writes it (below), if there is a key.
        let file = DiagramLibrary.ownModel(for: trimmedTask)
        let saved = file.map { DiagramLibrary.load().explanation(for: $0) } ?? DiagramLibrary.load().find(trimmedTask)
        let bare = Self.storedAPIKey().isEmpty ? file.map { Diagram(title: $0.deletingPathExtension().lastPathComponent.capitalized, summary: "Your own 3D model.", parts: []) } : nil
        if !CameraRequest.matches(trimmedTask), let diagram = saved ?? bare {
            DiagramWindow.shared.show(diagram, file: file)
            // So that follow-up questions know what is on screen.
            chatHistory = Array((chatHistory + [ComputerUseProtocol.userTextMessage(trimmedTask),
                ["role": "assistant", "content": [["type": "text", "text": "I showed the saved 3D model of \(diagram.title). \(diagram.summary)"]]]]).suffix(8))
            newTask(); log.append("Task: \(trimmedTask)")
            currentTask = ""
            finalReply = diagram.summary
            speakFinal = true
            phase = .idle
            phase = .finished
            return
        }
        if let command = MemoryCommand.parse(trimmedTask) {
            var memory = Memory.load()
            let reply = command.apply(to: &memory)
            memory.save()
            if command == .forgetAll {
                chatHistory = []
                talks = []
                interrupted = nil
                lesson = nil
                UnfinishedTask.clear()
                try? FileManager.default.removeItem(at: DiagramLibrary.defaultFile)
            }
            newTask(); log.append("Task: \(trimmedTask)")
            currentTask = ""
            finalReply = reply
            speakFinal = true
            phase = .idle   // so that two replies in a row are both announced
            phase = .finished
            return
        }
        // "Open Notes" works with nothing set up; shortcuts need Accessibility; the rest needs the AI and your screen.
        let opensOnly = FastCommandParser.parseSequence(trimmedTask)?.allSatisfy { if case .system = $0 { return true } else { return false } } ?? false
        if let missing = Self.isInstant(trimmedTask) ? (opensOnly ? nil : Self.missingControl()) : Self.missing(apiKey: trimmedKey) {
            phase = .failed(missing)
            return
        }

        newTask()
        compactMemory(apiKey: apiKey)
        currentTask = trimmedTask
        if DictationCommand.text(from: trimmedTask) == nil { UnfinishedTask(task: trimmedTask, done: [], at: Date()).save() }
        stepCount = 0
        finalReply = ""
        speakFinal = true
        executor.resetCursorTracking()
        executor.followFront()
        changes = []
        toldToType = false
        wantsPause = nil
        skipping = nil
        isPaused = false
        steerable = false
        ScreenDrawings.shared.clear()
        phase = .running
        installEscapeMonitor()
        append("Task: \(trimmedTask)")

        let id = ticket.next()
        runTask = Task { [weak self] in
            guard let self else { return }
            // A run that was just stopped may still be letting go. Three seconds at most: it could be stuck.
            for _ in 0..<30 where self.working != nil && !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard !Task.isCancelled else { return }
            self.working = id
            defer { if self.working == id { self.working = nil } }
            self.stepCount = 0
            self.finalReply = ""
            self.speakFinal = true
            await Self.$current.withValue(id) { await self.runLoop(task: trimmedTask, apiKey: trimmedKey, model: model) }
        }
    }

    nonisolated static let needsAI = "That needs an AI. Connect one in Settings first."

    /// Done on the Mac alone: no AI, and no picture of the screen.
    static func isInstant(_ task: String) -> Bool {
        FastCommandParser.isFast(task) || InstantPlan.parse(task) != nil || ClickCommand.target(task) != nil
            || WindowPlan.parse(task) != nil || SpokenSum.steps(from: task) != nil
    }

    private static func missingControl() -> String? {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) ? nil
            : "Turn on OpenClick in Privacy & Security > Device Control and Data Access (Accessibility), then quit and reopen the app."
    }

    /// What the AI still needs before it can work on the screen.
    private static func missing(apiKey: String) -> String? {
        if apiKey.isEmpty { return needsAI }
        if let control = missingControl() { return control }
        return CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() ? nil
            : "Turn on OpenClick in Privacy & Security > Screen Recording, then quit and reopen the app."
    }

    /// Clear a finished/stopped/failed result so status displays go back to idle.
    func dismissResult() { if !isRunning { phase = .idle } }

    func stop(reason: String = "Stopped by user") {
        guard isRunning else { return }
        runTask?.cancel()
        finish(.stopped(reason))
    }

    /// Shows a reply that was worked out on the Mac, without starting a run.
    func showReply(_ reply: String) {
        guard !isRunning else { return }
        speakFinal = false
        finalReply = reply
        spokenByCaller = true
        phase = .finished
        spokenByCaller = false
    }

    private func finish(_ newPhase: Phase) {
        // A stopped run has nothing left to say, and must not end the one after it.
        if Self.current != nil { guard isRunning, ticket.accepts(Self.current) else { return } }
        removeEscapeMonitor()
        CursorOverlay.shared.stop()
        PauseCard.close()
        steerable = false
        isPaused = false
        phase = newPhase
        if !currentTask.isEmpty, !isDictation {
            talks = talks.suffix(4) + [FollowUp.Talk(ask: currentTask, reply: finalReply, at: Date())]
        }
        switch newPhase {
        case .finished:
            UnfinishedTask.clear()
            append("Done.")
            // Dictated words are never kept.
            if UserDefaults.standard.bool(forKey: Memory.recentKey), !currentTask.isEmpty, !isDictation {
                var memory = Memory.load()
                memory.record(task: currentTask, result: finalReply, day: UsageLog.day(Date()))
                memory.save()
            }
        case .stopped(let reason):
            if !currentTask.isEmpty { interrupted = (currentTask, taskLog.filter { $0.hasPrefix("Step ") }) }
            append(reason)
        case .failed(let message):
            // Kept, so "resume" carries on once the connection or the account is back.
            if !currentTask.isEmpty { interrupted = (currentTask, taskLog.filter { $0.hasPrefix("Step ") }) }
            append("Error: \(message)")
        default: break
        }
    }

    // MARK: - Loop

    private func runLoop(task: String, apiKey: String, model: String) async {
        do {
            if CameraRequest.matches(task) || (CameraShot.shared.isOpen && CameraRequest.isAboutView(task)) {
                await runCamera(task, apiKey: apiKey)
                return
            }
            // Teaching comes before every shortcut: a lesson must never be done silently.
            teaching = Tutorial.isDemo(task)
            lesson = teaching ? task : nil
            if Tutorial.matches(task), !DiagramRequest.matches(task) { await runTutorial(task, apiKey: apiKey); return }
            var note = resumeNote
            resumeNote = nil
            interrupted = nil
            if !teaching, note == nil, !MailRequest.matches(task), !WhatsAppRequest.matches(task) {   // shortcuts would redo what is already done
            if let plan = WindowPlan.parse(task) { await runWindows(plan); return }
        let onX = TrendingCommand.isOnX("\(FrontmostContext.summary())")
        if let page = TrendingCommand.destination(task, onX: onX), await openOnX(page, sameTab: onX) { return }
        if let text = DictationCommand.text(from: task), await runDictation(text) { return }
        if let sum = SpokenSum.steps(from: task), await runSum(sum) { return }
        // Press a named control through Accessibility: no screenshot, no model.
        if let name = ClickCommand.target(task), ScreenControls.press(name) {
            speakFinal = false
            stepCount = 1
            append("Step 1: click \(name)")
            finalReply = "Done."
            finish(.finished)
            return
        }
        if let fast = FastCommandParser.parseSequence(task), await runFast(fast) { return }
            if let steps = InstantPlan.parse(task) {
                guard let left = await runInstant(steps) else { return }
                note = left
            }
            if ScreenTour.matches(task) { await runTour(task, apiKey: apiKey); return }
            if DiagramRequest.matches(task) { await runDiagram(task, apiKey: apiKey); return }
            if QuestionHeuristic.isQuestion(task), await runChat(task, apiKey: apiKey, model: ComputerUseConfig.chatModel) { return }
            }
            // A shortcut that turned out to need the AI after all.
            if let missing = Self.missing(apiKey: apiKey) { finish(.failed(missing)); return }
            steerable = true
            let screens = Displays.all().count
            var (capture, controls) = try await look()
            var messages: [[String: Any]] = [ComputerUseProtocol.userTextMessage(task + (note ?? "") + "\n\n[" + FrontmostContext.summary() + "]\n" + controls + justBefore() + remembered(), imageBase64: capture.base64JPEG)]

            var repeatGuard = RepeatGuard()
            var nudges = 0

            for _ in 0..<ComputerUseConfig.maxSteps {
                try Task.checkCancellation()

                let body = try ComputerUseProtocol.requestBody(model: model, messages: messages, teaching: teaching, screens: screens)
                early = [:]
                skipping = nil
                let shot = capture.scaling   // all of this turn's coordinates refer to this picture
                var onEarlyTool: (@Sendable (ToolUseRequest) async throws -> Void)?
                if !teaching {   // a lesson says each step before doing it
                    onEarlyTool = { [weak self] toolUse in try await self?.runEarly(toolUse, scaling: shot) }
                }
                let data = try await Self.send(body: body, apiKey: apiKey, onRetry: { [weak self] message in
                    Task { @MainActor in self?.append(message) }
                }, onEarlyTool: onEarlyTool)
                let turn = try ComputerUseProtocol.parseResponse(data)
                messages.append(["role": "assistant", "content": turn.assistantContent])

                if !turn.text.isEmpty { append("Claude: \(SpokenText.forUser(turn.text))") }
                if turn.stopReason == "refusal" {
                    finish(.failed("Claude declined this request."))
                    return
                }
                guard !turn.toolUses.isEmpty else {
                    if !changes.isEmpty {   // you added something just as it finished
                        (capture, controls) = try await look()
                        messages.append(ComputerUseProtocol.userTextMessage(Steering.note(changes: changes, tookOver: false) + "\n" + controls, imageBase64: capture.base64JPEG))
                        changes = []
                        continue
                    }
                    if nudges < 2, turn.stopReason == "max_tokens" {
                        nudges += 1
                        messages.append(ComputerUseProtocol.userTextMessage("Your reply hit the length limit and was cut off; an unfinished tool call was not run. Carry on from there in smaller pieces."))
                        continue
                    }
                    if nudges < 2, UnfinishedReply.matches(turn.text) {
                        nudges += 1
                        messages.append(ComputerUseProtocol.userTextMessage("You haven't finished. Do that now with a tool call, then give the result."))
                        continue
                    }
                    finalReply = SpokenText.forUser(turn.text)
                    finish(.finished)
                    return
                }

                if repeatGuard.isStuck(turn.toolUses, screen: capture.base64JPEG) {
                    finish(.stopped("I kept trying the same thing and nothing changed, so I stopped."))
                    return
                }

                var resultBlocks: [[String: Any]] = []
                var computerFailed = early.values.contains { $0.failed }
                for (index, toolUse) in turn.toolUses.enumerated() {
                    let isLast = index == turn.toolUses.count - 1
                    try Task.checkCancellation()
                    if let done = early[toolUse.id] {
                        resultBlocks.append(done.block)
                        capture = done.capture ?? capture
                        continue
                    }
                    noticeInterruption()
                    var block: [String: Any]
                    if let skipping {
                        block = Self.notDone(toolUse, skipping)
                    } else if toolUse.isComputer && computerFailed {
                        stepCount += 1
                        block = ["type": "tool_result", "tool_use_id": toolUse.id, "is_error": true,
                                 "content": "Not executed: an earlier computer action in this turn failed."]
                    } else {
                        stepCount += 1
                        if teaching {
                            try await narrate(index == 0 ? turn.text : "", before: toolUse, scaling: shot)
                            noticeInterruption()
                        }
                        if let skipping {
                            block = Self.notDone(toolUse, skipping)
                        } else {
                            let result = await runTool(toolUse, scaling: shot, withScreenshot: isLast, last: capture)
                            if let newCapture = result.capture { capture = newCapture }
                            block = result.block
                            if toolUse.isComputer && block["is_error"] as? Bool == true { computerFailed = true }
                        }
                    }
                    if toolUse.isComputer { block["toolset_name"] = "computer" }
                    resultBlocks.append(block)
                }
                noticeInterruption()
                let tookOver = wantsPause != nil
                if let why = wantsPause { try await waitUntilContinued(why) }
                if tookOver || skipping != nil || !changes.isEmpty {
                    // What you said, with the screen as it is now.
                    (capture, controls) = try await look()
                    let words = [Steering.note(changes: changes, tookOver: tookOver), capture.note, FrontmostContext.summary(), controls]
                    changes = []
                    resultBlocks += ComputerUseProtocol.userTextMessage(words.filter { !$0.isEmpty }.joined(separator: "\n"), imageBase64: capture.base64JPEG)["content"] as? [[String: Any]] ?? []
                }
                messages.append(["role": "user", "content": resultBlocks])
            }
            finish(.stopped("Reached the \(ComputerUseConfig.maxSteps)-step limit."))
        } catch is PausedTooLong {
            finish(.stopped("I was paused for ten minutes, so I stopped. Say resume to carry on."))
        } catch is CancellationError {
            if isRunning { finish(.stopped("Stopped")) }
        } catch {
            if isRunning { finish(.failed(error.localizedDescription + (stepCount > 0 ? " Say “resume” to carry on from here." : ""))) }
        }
    }

    private struct TookOver: Error {}
    private struct PausedTooLong: Error {}

    /// The screen and its named controls, read side by side.
    private func look() async throws -> (ComputerActionExecutor.Capture, String) {
        let expected = executor.scalingNow()
        let reading = Task.detached(priority: .userInitiated) { ScreenControls.summary(scaling: expected) }
        let capture = try executor.captureScreen()
        var controls = await reading.value
        let scaling = capture.scaling
        if scaling != expected {   // the screen in use changed in between
            controls = await Task.detached(priority: .userInitiated) { ScreenControls.summary(scaling: scaling) }.value
        }
        return (capture, [capture.note, controls].filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    /// You moved the mouse, asked for a pause or changed the task: nothing more of this turn is done.
    private func noticeInterruption() {
        if wantsPause == nil, userTookOver() { wantsPause = "You moved the mouse, so I paused." }
        if wantsPause != nil { skipping = "the user paused you" } else if !changes.isEmpty { skipping = "the user changed the request" }
    }

    private static func notDone(_ toolUse: ToolUseRequest, _ why: String) -> [String: Any] {
        ["type": "tool_result", "tool_use_id": toolUse.id, "is_error": true, "content": "Not done: \(why)."]
    }

    /// Holds still until you say "continue", give a new instruction, or stop it.
    private func waitUntilContinued(_ why: String) async throws {
        try Task.checkCancellation()
        wantsPause = nil
        CursorOverlay.shared.stop()
        MascotFollower.shared.hide()
        isPaused = true
        if log.last != "Paused: \(why)" { append("Paused: \(why)") }
        Speaker.shared.say(why + " Say continue when you're ready.")
        PauseCard.show(why, resume: { [weak self] in self?.carryOn() }, stop: { [weak self] in self?.stop() })
        defer { isPaused = false; PauseCard.close() }
        let end = Date().addingTimeInterval(600)
        while isPaused {
            try await Task.sleep(nanoseconds: 100_000_000)
            if Date() > end { throw PausedTooLong() }
        }
        wantsPause = nil
        append("Carrying on")
        try await Task.sleep(nanoseconds: 500_000_000)   // your hand is leaving the mouse
        executor.resetCursorTracking()
    }

    /// Looks again once the app has reacted and stopped moving, rather than after a fixed time.
    private func settle(since before: [UInt8]?, least: Double) async {
        let began = Date()
        var settling = ScreenSettle(before: before ?? [])
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 30_000_000)
            if settling.isReady(executor.signatureNow(), elapsed: Date().timeIntervalSince(began), least: least) { return }
        }
    }

    private(set) var currentTask = ""

    private var compacting = false

    /// Folds earlier days, or a long today, into a short summary. A failure just tries again later.
    private func compactMemory(apiKey: String) {
        let today = UsageLog.day(Date())
        guard !compacting, !apiKey.isEmpty, UserDefaults.standard.bool(forKey: Memory.recentKey),
              case let folded = Memory.load().foldable(today: today), !folded.isEmpty,
              let history = Memory.load().toCompact(today: today),
              var request = try? JSONSerialization.jsonObject(with: QuestionHeuristic.requestBody(
                  model: ComputerUseConfig.chatModel, messages: [ComputerUseProtocol.userTextMessage(history)])) as? [String: Any]
        else { return }
        request["system"] = Memory.compactPrompt
        request["max_tokens"] = 600
        guard let body = try? JSONSerialization.data(withJSONObject: request) else { return }
        compacting = true
        Task {
            defer { compacting = false }
            guard let data = try? await Self.send(body: body, apiKey: apiKey, onRetry: { _ in }),
                  let notes = try? ComputerUseProtocol.parseResponse(data).text, !notes.isEmpty,
                  UserDefaults.standard.bool(forKey: Memory.recentKey) else { return }
            var memory = Memory.load()
            memory.compacted(notes, folded: folded)
            memory.save()
        }
    }

    private func remembered() -> String {
        let text = Memory.load().context(includeRecent: UserDefaults.standard.bool(forKey: Memory.recentKey))
        return text.isEmpty ? "" : "\n\n" + text
    }
    /// A task stopped partway, so that "resume" can finish it. Kept in memory only.
    private(set) var interrupted: (task: String, done: [String])? = UnfinishedTask.load().map { ($0.task, $0.done) }
    private var resumeNote: String?

    func resume(apiKey: String, model: String) {
        guard let left = interrupted, !isRunning else { return }
        resumeNote = "\n\nYou were stopped partway through this task. Already done:\n"
            + (left.done.isEmpty ? "nothing yet" : left.done.suffix(15).joined(separator: "\n"))
            + "\nLook at the screen and carry on from there. Do not repeat what is already done."
        start(task: left.task, apiKey: apiKey, model: model)
    }

    private var teaching = false
    /// The "show me how" request last taught, so "let me try" can hand it over.
    private(set) var lesson: String?

    /// Says the step and circles its target, then waits until it has been heard or read.
    private func narrate(_ sentence: String, before toolUse: ToolUseRequest, scaling: ScreenScaling) async throws {
        let line = sentence.isEmpty ? "Now the next action." : String(sentence.prefix(300))
        let input = ComputerUseProtocol.decodeInput(toolUse.inputJSON)
        if let box = input["coordinate"] as? [NSNumber], box.count == 2 {
            let at = scaling.screenPoint(fromImage: CGPoint(x: box[0].doubleValue, y: box[1].doubleValue))
            let mark = ScreenTour.Mark(rect: CGRect(x: at.x - 24, y: at.y - 24, width: 48, height: 48),
                                       label: "Showing you", explanation: line)
            ScreenTourOverlay.shared.show(ScreenTour(summary: "", marks: [mark]), quiet: true)
        }
        defer { ScreenTourOverlay.shared.close() }   // never in the next screenshot
        Speaker.shared.say(line)
        let words = Double(line.split(separator: " ").count)
        try await Task.sleep(nanoseconds: UInt64(max(1.5, words * 0.3) * 1_000_000_000))
        while Speaker.shared.isSpeaking { try await Task.sleep(nanoseconds: 150_000_000) }
    }

    /// Results of actions run while the reply was still arriving, by tool call.
    private var early: [String: (block: [String: Any], failed: Bool, capture: ComputerActionExecutor.Capture?)] = [:]

    /// Same checks as an ordinary step; only the screenshot is left to the last action.
    private func runEarly(_ toolUse: ToolUseRequest, scaling: ScreenScaling) async throws {
        try Task.checkCancellation()
        noticeInterruption()
        var block: [String: Any]
        if let skipping {
            block = Self.notDone(toolUse, skipping)
            if toolUse.isComputer { block["toolset_name"] = "computer" }
            early[toolUse.id] = (block, false, nil)
            return
        }
        stepCount += 1
        var capture: ComputerActionExecutor.Capture?
        if toolUse.isComputer && early.values.contains(where: { $0.failed }) {
            block = ["type": "tool_result", "tool_use_id": toolUse.id, "is_error": true,
                     "content": "Not executed: an earlier computer action in this turn failed."]
        } else {
            let result = await runTool(toolUse, scaling: scaling, withScreenshot: false, last: nil)
            block = result.block
            capture = result.capture
        }
        let failed = toolUse.isComputer && block["is_error"] as? Bool == true
        if toolUse.isComputer { block["toolset_name"] = "computer" }
        early[toolUse.id] = (block, failed, capture)
    }

    private var chatHistory: [[String: Any]] = []

    /// Answers a chat/general question with the model: no screenshot, no tools. False falls back to the agent.
    private func runChat(_ question: String, apiKey: String, model: String) async -> Bool {
        do {
            var messages = chatHistory
            messages.append(ComputerUseProtocol.userTextMessage(question))
            // Memory goes with this request only, not into the chat history.
            let asked = chatHistory + [ComputerUseProtocol.userTextMessage(question + justBefore() + remembered())]
            let body = try QuestionHeuristic.requestBody(model: model, messages: asked)
            let data = try await Self.send(body: body, apiKey: apiKey) { [weak self] message in
                Task { @MainActor in self?.append(message) }
            }
            let turn = try ComputerUseProtocol.parseResponse(data)
            guard !turn.text.isEmpty, !turn.text.contains(QuestionHeuristic.handOver) else { return false }
            messages.append(["role": "assistant", "content": [["type": "text", "text": turn.text]]])
            chatHistory = Array(messages.suffix(8))   // short memory so follow-ups work
            append("Claude: \(SpokenText.forUser(turn.text))")
            finalReply = SpokenText.forUser(turn.text)
            finish(.finished)
            return true
        } catch is CancellationError {
            return true
        } catch {
            return false
        }
    }

    /// One photo from the camera, then an answer about it (or a 3D model of what is in it).
    private func runCamera(_ question: String, apiKey: String) async {
        do {
            let wasOpen = CameraShot.shared.isOpen
            if CameraRequest.isOpeningOnly(question) {
                try await CameraShot.shared.open()
                finalReply = "I can see you. Show me and ask, and say close the camera when you're done."
                finish(.finished)
                return
            }
            append("Step 1: take a photo")
            let video = CameraRequest.wantsVideo(question)
            // A moment to get ready when the camera has only just opened.
            let frames = try await CameraShot.shared.take(count: video ? 4 : 1, countdown: wasOpen ? 0 : 3)
            try Task.checkCancellation()
            if DiagramRequest.matches(question) { await runDiagram(question, apiKey: apiKey, photo: frames[0]); return }
            var message = ComputerUseProtocol.userTextMessage(question + remembered(), imageBase64: frames[0])
            if frames.count > 1, var content = message["content"] as? [[String: Any]] {
                for frame in frames.dropFirst().reversed() {
                    let extra = ComputerUseProtocol.userTextMessage("", imageBase64: frame)["content"] as? [[String: Any]] ?? []
                    if let picture = extra.first(where: { $0["type"] as? String == "image" }) { content.insert(picture, at: 1) }
                }
                message["content"] = content
            }
            var request = try JSONSerialization.jsonObject(with: QuestionHeuristic.requestBody(
                model: ComputerUseConfig.chatModel,
                messages: chatHistory + [message])) as? [String: Any] ?? [:]
            request["system"] = CameraRequest.prompt
            let data = try await Self.send(body: JSONSerialization.data(withJSONObject: request), apiKey: apiKey) { [weak self] message in
                Task { @MainActor in self?.append(message) }
            }
            try Task.checkCancellation()
            let answer = try ComputerUseProtocol.parseResponse(data).text
            guard !answer.isEmpty else {
                finish(.failed("I couldn't make out the photo. Please try again."))
                return
            }
            // The words are kept for follow-ups; the photo is not.
            chatHistory = Array((chatHistory + [ComputerUseProtocol.userTextMessage(question),
                                                ["role": "assistant", "content": [["type": "text", "text": answer]]]]).suffix(8))
            stepCount = 1
            finalReply = answer
            finish(.finished)
        } catch is CancellationError {
        } catch {
            finish(.failed(error.localizedDescription))
        }
    }

    /// Circles, points at and explains things on the screen. Nothing is clicked or typed.
    private func runTour(_ question: String, apiKey: String) async {
        do {
            append("Step 1: look at the screen and mark it up")
            ScreenTourOverlay.shared.close()   // not part of the picture
            let capture = try executor.captureScreen()
            ThinkingSound.start()
            defer { ThinkingSound.stop() }
            let body = try ScreenTour.requestBody(question: question + remembered(), imageBase64: capture.base64JPEG)
            let data = try await Self.send(body: body, apiKey: apiKey) { [weak self] message in
                Task { @MainActor in self?.append(message) }
            }
            try Task.checkCancellation()
            guard let tour = ScreenTour.parse(try ComputerUseProtocol.parseResponse(data).text, scaling: capture.scaling) else {
                finish(.failed("I couldn't work out what to mark. Please try again."))
                return
            }
            stepCount = 1
            speakFinal = false   // each mark is spoken as it appears
            finalReply = tour.summary
            ScreenTourOverlay.shared.show(tour)
            finish(.finished)
        } catch is CancellationError {
        } catch {
            finish(.failed(error.localizedDescription))
        }
    }

    /// "How do I…": a step-by-step guide. Nothing on the screen is read or touched.
    private func runTutorial(_ question: String, apiKey: String) async {
        do {
            append("Step 1: write the guide")
            ThinkingSound.start()
            defer { ThinkingSound.stop() }
            let body = try Tutorial.requestBody(question: question + remembered())
            let data = try await Self.send(body: body, apiKey: apiKey) { [weak self] message in
                Task { @MainActor in self?.append(message) }
            }
            try Task.checkCancellation()
            guard let tutorial = Tutorial.parse(try ComputerUseProtocol.parseResponse(data).text) else {
                finish(.failed("I couldn't write that guide. Please try again."))
                return
            }
            stepCount = 1
            speakFinal = false   // the guide speaks each step
            finalReply = tutorial.title + "\n" + tutorial.steps.enumerated()
                .map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n")
            chatHistory = Array((chatHistory + [ComputerUseProtocol.userTextMessage(question),
                                                ["role": "assistant", "content": [["type": "text", "text": finalReply]]]]).suffix(8))
            TutorialGuide.shared.show(tutorial)
            finish(.finished)
        } catch is CancellationError {
        } catch {
            finish(.failed(error.localizedDescription))
        }
    }

    /// One look at the screen for a guide that is following along. Nothing is clicked.
    func follow(_ question: String) async -> Tutorial.Progress? {
        let key = Self.storedAPIKey()
        ScreenTourOverlay.shared.close()   // not part of the picture
        guard !key.isEmpty, let capture = try? executor.captureScreen(),
              let body = try? Tutorial.followBody(question, imageBase64: capture.base64JPEG),
              let data = try? await Self.send(body: body, apiKey: key, onRetry: { _ in }),
              let text = try? ComputerUseProtocol.parseResponse(data).text, !Task.isCancelled else { return nil }
        return Tutorial.progress(text, scaling: capture.scaling)
    }

    /// Explains something with a labelled 3D drawing. A failure is reported, never
    /// handed to the screen agent, which would go and search the web instead.
    private func runDiagram(_ question: String, apiKey: String, photo: String? = nil) async {
        do {
            append("Step 1: draw it in 3D")
            ThinkingSound.start()
            defer { ThinkingSound.stop() }   // done, failed or stopped
            let image = try photo ?? (DiagramRequest.needsScreen(question) ? executor.captureScreen().base64JPEG : nil)
            // What was being talked about, so that "draw it in 3D" works.
            let earlier = chatHistory.suffix(2).compactMap { ($0["content"] as? [[String: Any]])?.first?["text"] as? String }
            let context = earlier.isEmpty ? "" : "\n\nJust talked about: " + earlier.joined(separator: " / ")
            let body = try Diagram.requestBody(question: question + context + remembered(), imageBase64: image)
            let data = try await Self.send(body: body, apiKey: apiKey) { [weak self] message in
                Task { @MainActor in self?.append(message) }
            }
            try Task.checkCancellation()
            guard let diagram = Diagram.parse(try ComputerUseProtocol.parseResponse(data).text) else {
                finish(.failed("I couldn't turn that into a 3D model. Please try again."))
                return
            }
            stepCount = 1
            DiagramWindow.shared.show(diagram, file: DiagramLibrary.ownModel(for: question))
            var library = DiagramLibrary.load()
            library.add(diagram, question: question)
            library.save()
            finalReply = diagram.summary
            // So that follow-up questions know what is on screen.
            let drawn = "I drew a 3D model of \(diagram.title) with these parts: \(diagram.parts.map(\.name).joined(separator: ", ")). \(diagram.summary)"
            chatHistory = Array((chatHistory + [ComputerUseProtocol.userTextMessage(question),
                                                ["role": "assistant", "content": [["type": "text", "text": drawn]]]]).suffix(8))
            finish(.finished)
        } catch is CancellationError {
        } catch {
            finish(.failed(error.localizedDescription))
        }
    }

    /// Tiles windows and opens folders. No model, no screenshot.
    private func runWindows(_ plan: [WindowPlan.Step]) async {
        speakFinal = false
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        do {
            stepCount = 1
            append("Step 1: arrange windows")
            try await WindowArranger.run(plan) { _ = try self.executor.perform($0, scaling: scaling) }
            finalReply = "Done."
            finish(.finished)
        } catch is CancellationError {
        } catch {
            speakFinal = true
            finish(.failed(error.localizedDescription))
        }
    }

    /// Opens an X page: in the same tab when X is in front, otherwise in your browser.
    private func openOnX(_ page: String, sameTab: Bool) async -> Bool {
        speakFinal = false
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        do {
            stepCount = 1
            append("Step 1: open the X page")
            if sameTab {
                for action in [ComputerAction.key("cmd+l"), .type(page), .key("Return")] {
                    try Task.checkCancellation()
                    _ = try executor.perform(action, scaling: scaling)
                    try await Task.sleep(nanoseconds: 120_000_000)
                }
            } else {
                _ = try await SystemActionExecutor.perform(.openURL(URL(string: page)!, app: nil))
            }
            finalReply = "Done."
            finish(.finished)
            return true
        } catch is CancellationError {
            return true
        } catch {
            speakFinal = true
            return false
        }
    }

    /// Types dictated words into the focused field. No model, no screenshot.
    private func runDictation(_ text: String) async -> Bool {
        speakFinal = false
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        do {
            // If our own window had focus, give it back to the app you were in first.
            let ours = NSApp.isActive
            if ours { NSApp.deactivate() }
            try await Task.sleep(nanoseconds: ours ? 350_000_000 : 40_000_000)
            stepCount = 1
            append("Step 1: type your words")
            _ = try executor.perform(.type(text), scaling: scaling)
            finalReply = "Typed."
            finish(.finished)
            return true
        } catch is CancellationError {
            return true
        } catch {
            speakFinal = true
            finish(.failed(error.localizedDescription))
            return true
        }
    }

    /// Types a sum straight into Calculator: far faster than clicking its buttons, and nothing leaves the Mac.
    private func runSum(_ steps: [[String]]) async -> Bool {
        speakFinal = false
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        do {
            append("Step 1: open Calculator")
            _ = try await SystemActionExecutor.perform(.openApp("Calculator"))
            try await Task.sleep(nanoseconds: 150_000_000)
            for step in steps {
                stepCount += 1
                append("Step \(stepCount + 1): type \(step.joined())")
                for chunk in step {
                    try Task.checkCancellation()
                    _ = try executor.perform(.type(chunk), scaling: scaling)
                    try await Task.sleep(nanoseconds: 40_000_000)
                }
                _ = try executor.perform(.key("Return"), scaling: scaling)
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            finalReply = "The answer is on the Calculator."
            finish(.finished)
            return true
        } catch is CancellationError {
            return true
        } catch {
            speakFinal = true
            return false
        }
    }

    /// Opening an app already waits until it is in front; a page or anything else gets time to appear.
    private static func pause(after action: SystemAction) -> UInt64 {
        if case .openApp = action { return 100_000_000 }
        return 450_000_000
    }

    /// Runs instant commands without the model. Returns false (before doing anything visible) to fall back to Claude.
    private func runFast(_ commands: [FastCommand]) async -> Bool {
        speakFinal = false
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        var reply = "Done."
        do {
            for (index, command) in commands.enumerated() {
                try Task.checkCancellation()
                switch command {
                case .keys(let combo, let times):
                    if FastCommandParser.needsBrowser(combo), index == 0,
                       !FastCommandParser.isBrowser(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") {
                        speakFinal = true
                        return false   // let Claude work out what it means in this app
                    }
                    append("Step \(stepCount + 1): press \(combo)" + (times > 1 ? " ×\(times)" : ""))
                    for i in 0..<times {
                        _ = try executor.perform(.key(combo), scaling: scaling)
                        if i < times - 1 { try await Task.sleep(nanoseconds: 120_000_000) }
                    }
                    reply = "Done."
                case .system(let action):
                    append("Step \(stepCount + 1): \(Self.describe(action))")
                    var text = try await SystemActionExecutor.perform(action)
                    if text.hasPrefix("No app named"), case .openApp(let name) = action, let site = FastCommandParser.site(for: name) {
                        text = try await SystemActionExecutor.perform(.openURL(site, app: nil))
                    } else if text.hasPrefix("No app named"), case .openApp(let name) = action, let close = SystemActionExecutor.closest(to: name) {
                        text = AppMatch.question(name, closest: close)
                        speakFinal = true   // a question has to be heard
                    } else if text.hasPrefix("No app named"), index == 0 {
                        speakFinal = true
                        return false   // let Claude work out what was meant
                    }
                    reply = text
                }
                stepCount += 1
                // Let a launched app or page take focus before the next command.
                if index < commands.count - 1 {
                    var pause: UInt64 = 150_000_000
                    if case .system(let action) = command { pause = Self.pause(after: action) }
                    try await Task.sleep(nanoseconds: pause)
                }
            }
            finalReply = reply
            finish(.finished)
            return true
        } catch is CancellationError {
            return true
        } catch {
            speakFinal = true
            return false
        }
    }

    /// Shortcuts and named controls in a row, with no AI. Nil when finished; otherwise what is already done,
    /// for the model to carry on from.
    private func runInstant(_ steps: [InstantPlan.Step]) async -> String? {
        let size = ComputerActionExecutor.mainDisplayPointSize()
        let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
        var done: [String] = []
        func rest() -> String {
            done.isEmpty ? "" : "\n\nAlready done: " + done.joined(separator: ", ") + ". Carry on from there and do not repeat it."
        }
        do {
            for step in steps {
                try Task.checkCancellation()
                let what: String
                switch step {
                case .click(let name):
                    what = "click \(name)"
                    // An app that was only just opened needs a moment to show its controls.
                    var pressed = ScreenControls.press(name)
                    let end = Date().addingTimeInterval(done.isEmpty ? 0 : 2.5)
                    while !pressed, Date() < end {
                        try await Task.sleep(nanoseconds: 200_000_000)
                        pressed = ScreenControls.press(name)
                    }
                    guard pressed else { return rest() }
                case .fast(.keys(let combo, let times)):
                    if FastCommandParser.needsBrowser(combo),
                       !FastCommandParser.isBrowser(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") { return rest() }
                    what = "press \(combo)"
                    for _ in 0..<times {
                        _ = try executor.perform(.key(combo), scaling: scaling)
                        try await Task.sleep(nanoseconds: 120_000_000)
                    }
                case .fast(.system(let action)):
                    what = Self.describe(action)
                    let reply = try await SystemActionExecutor.perform(action)
                    if reply.hasPrefix("No app named") { return rest() }
                    try await Task.sleep(nanoseconds: Self.pause(after: action))
                }
                done.append(what)
                stepCount += 1
                append("Step \(stepCount): \(what)")
                try await Task.sleep(nanoseconds: 60_000_000)
            }
            speakFinal = false
            finalReply = "Done."
            finish(.finished)
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return rest()
        }
    }

    private struct ToolRunResult {
        let block: [String: Any]
        let capture: ComputerActionExecutor.Capture?
    }

    private func runTool(
        _ toolUse: ToolUseRequest,
        scaling: ScreenScaling,
        withScreenshot: Bool,
        last: ComputerActionExecutor.Capture?
    ) async -> ToolRunResult {
        func errorBlock(_ message: String) -> ToolRunResult {
            let block = ComputerUseProtocol.toolResultMessage(
                toolUseID: toolUse.id, imageBase64: nil, text: message, isError: true
            )
            return ToolRunResult(block: Self.firstContentBlock(of: block), capture: nil)
        }

        /// The picture, unless it is exactly what the model saw last: then words are quicker.
        func result(_ text: [String?], _ seen: (ComputerActionExecutor.Capture, String)?, always: Bool = false) -> ToolRunResult {
            let same = !always && seen != nil && last?.scaling == seen?.0.scaling && last?.base64JPEG == seen?.0.base64JPEG
            let words = text + [FrontmostContext.summary(), same ? "The screen looks exactly as it did in your last screenshot." : seen?.1]
            let block = ComputerUseProtocol.toolResultMessage(
                toolUseID: toolUse.id, imageBase64: same ? nil : seen?.0.base64JPEG,
                text: words.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
            return ToolRunResult(block: Self.firstContentBlock(of: block), capture: seen?.0)
        }

        if toolUse.name == ScreenDrawing.toolName {
            guard let drawings = ScreenDrawing.parse(ComputerUseProtocol.decodeInput(toolUse.inputJSON), scaling: scaling) else {
                return errorBlock("shapes is missing.")
            }
            append("Step \(stepCount): " + (drawings.isEmpty ? "draw nothing more" : "draw on the screen"))
            ScreenDrawings.shared.show(drawings)
            return result([drawings.isEmpty ? "Cleared." : "Drawn. The user sees it; your screenshots don't."], nil)
        }
        if toolUse.name == ComputerUseProtocol.lookToolName {
            let number = (ComputerUseProtocol.decodeInput(toolUse.inputJSON)["number"] as? NSNumber)?.intValue ?? 0
            guard executor.look(at: number) else { return errorBlock("There is no screen \(number).") }
            append("Step \(stepCount): look at screen \(number)")
            do { return result([], try await look(), always: true) } catch { return errorBlock(error.localizedDescription) }
        }

        if SystemActionParser.toolNames.contains(toolUse.name) {
            do {
                let action = try SystemActionParser.parse(
                    name: toolUse.name, input: ComputerUseProtocol.decodeInput(toolUse.inputJSON))
                append("Step \(stepCount): \(Self.describe(action))")
                if case .openApp(let name) = action {
                    // Also by the app it leads to: "1 Password" opens 1Password.
                    let app = await SystemActionExecutor.appURL(named: name)?.deletingPathExtension().lastPathComponent ?? name
                    if PrivateApps.isPrivate(app: name) || PrivateApps.isPrivate(app: app) { return errorBlock(PrivateApps.refusal) }
                }
                if let question = Safety.question(for: action, task: currentTask) {
                    guard await Safety.approve(question, abandon: { self.spokeUp() }) else {
                        try Task.checkCancellation()
                        if spokeUp() { noticeInterruption(); return errorBlock("Not done: the user said something else instead.") }
                        stop(reason: "I didn’t do it: you didn’t approve.")
                        return errorBlock("Not approved.")
                    }
                    executor.resetCursorTracking()   // you moved the pointer to answer
                }
                let text = try await SystemActionExecutor.perform(action)
                executor.followFront()
                guard withScreenshot else {
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    return result([text], nil)
                }
                await settle(since: last?.signature, least: 0.3)
                return result([text], try await look())
            } catch {
                return errorBlock(error.localizedDescription)
            }
        }

        guard toolUse.isComputer else {
            return errorBlock("Unknown tool: \(toolUse.name)")
        }

        do {
            // In the toolset the action is the tool's name.
            var input = ComputerUseProtocol.decodeInput(toolUse.inputJSON)
            input["action"] = toolUse.name
            let action = try ComputerActionParser.parse(input), held = try ComputerActionParser.modifiers(input)
            append("Step \(stepCount): \(Self.describe(action))" + (held.isEmpty ? "" : " holding \(held.joined(separator: "+"))"))
            if PrivateApps.refuses(action, scaling: scaling) { return errorBlock(PrivateApps.refusal) }

            var asked = false
            if let question = Safety.question(for: action, scaling: scaling, task: currentTask) {
                asked = true
                guard await Safety.approve(question, abandon: { self.spokeUp() }) else {
                    try Task.checkCancellation()
                    if spokeUp() { noticeInterruption(); return errorBlock("Not done: the user said something else instead.") }
                    stop(reason: "I didn’t do it: you didn’t approve.")
                    return errorBlock("Not approved.")
                }
                executor.resetCursorTracking()   // you moved the pointer to answer
                // The yes was for what was there when the card appeared.
                try await Task.sleep(nanoseconds: 150_000_000)
                guard Safety.question(for: action, scaling: scaling, task: currentTask) == question else {
                    return errorBlock("The screen changed while waiting for approval, so nothing was done. Look again.")
                }
            }
            Self.showCursorEffect(before: action)
            if let goal = ComputerActionExecutor.start(of: action).map(scaling.screenPoint(fromImage:)), Safety.controlAllowed,
               try await !executor.glide(to: goal, tolerance: Safety.tolerance) { throw TookOver() }
            var text = try executor.perform(action, scaling: scaling, held: held)
            if case .wait(let seconds) = action { try await wait(seconds) }
            for _ in 1..<min(max(input["repeat"] as? Int ?? 1, 1), 100) {
                try await Task.sleep(nanoseconds: 40_000_000)
                if userTookOver() { throw TookOver() }
                text = try executor.perform(action, scaling: scaling, held: held)
            }
            // Your hand is still on the mouse right after answering a card.
            if !asked { executor.holdCursor() }
            Self.showCursorEffect(after: action)
            // Give the UI a moment to react before looking at it again.
            // Only the last action of a batch needs a fresh screenshot (unless one was asked for).
            var needShot = withScreenshot
            if case .screenshot = action { needShot = true }
            var isLook = false
            switch action {
            case .screenshot: isLook = true
            case .wait, .cursorPosition: break
            default:
                if needShot { await settle(since: last?.signature, least: 0.15) } else { try? await Task.sleep(nanoseconds: 50_000_000) }
            }
            return result([text], needShot ? try await look() : nil, always: isLook)
        } catch is TookOver {
            noticeInterruption()
            return errorBlock("Not finished: the user paused you.")
        } catch {
            return errorBlock(error.localizedDescription)
        }
    }

    /// Waits without holding anything up: Stop, Esc Esc, moving the mouse and new instructions all end it at once.
    private func wait(_ seconds: Double) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            try await Task.sleep(nanoseconds: 100_000_000)
            if userTookOver() || spokeUp() { throw TookOver() }
        }
    }

    /// You spoke or asked for a pause since this turn began.
    private func spokeUp() -> Bool { !changes.isEmpty || wantsPause != nil }

    /// Ripple around the pointer while the agent drives it, and a burst on clicks.
    private static func showCursorEffect(before action: ComputerAction) {
        switch action {
        case .mouseMove, .leftClick, .rightClick, .middleClick, .doubleClick, .tripleClick, .drag, .scroll:
            CursorOverlay.shared.start()
        default: break
        }
    }

    private static func showCursorEffect(after action: ComputerAction) {
        switch action {
        case .leftClick, .rightClick, .middleClick, .doubleClick, .tripleClick: CursorOverlay.shared.burst()
        default: break
        }
    }

    private static func firstContentBlock(of message: [String: Any]) -> [String: Any] {
        ((message["content"] as? [[String: Any]])?.first) ?? [:]
    }

    // MARK: - Safety

    /// True if the cursor is somewhere other than where the agent last left it.
    private func userTookOver() -> Bool {
        guard let expected = executor.lastAgentCursor else { return false }
        let actual = ComputerActionExecutor.currentCursorLocation()
        return hypot(actual.x - expected.x, actual.y - expected.y) > Safety.tolerance
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        let pressed: (NSEvent) -> Void = { [weak self] event in
            // Not the Escape the agent itself presses.
            guard event.keyCode == 53, !event.isARepeat,
                  event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }
            Task { @MainActor in
                guard let self = self else { return }
                let now = Date()
                if let last = self.lastEscapeTime, now.timeIntervalSince(last) < 0.6 {
                    self.lastEscapeTime = nil
                    self.stop(reason: "Stopped with Esc Esc")
                } else {
                    self.lastEscapeTime = now
                }
            }
        }
        // The global one never hears keys typed into OpenClick's own windows.
        escapeMonitors = [NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: pressed),
                          NSEvent.addLocalMonitorForEvents(matching: .keyDown) { pressed($0); return $0 }].compactMap { $0 }
    }

    private func removeEscapeMonitor() {
        escapeMonitors.forEach(NSEvent.removeMonitor)
        escapeMonitors = []
        lastEscapeTime = nil
    }

    // MARK: - Helpers

    private func append(_ line: String) {
        guard ticket.accepts(Self.current) else { return }
        log.append(line)
        if line.hasPrefix("Step "), !currentTask.isEmpty, !isDictation {
            UnfinishedTask(task: currentTask, done: taskLog.filter { $0.hasPrefix("Step ") }.suffix(15).map { $0 }, at: Date()).save()
        }
        AppLog.write("did", line)
    }

    /// Only the token counts are kept, never what was asked or answered.
    nonisolated private static func record(_ reply: Data, body: Data, provider: AIProvider) {
        let asked = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["model"] as? String
        let model = provider == .claude ? asked ?? "claude" : "\(provider.rawValue)/\(provider.model)"
        Task { @MainActor in
            var log = UsageLog.load()
            log.add(reply: reply, model: model)
            log.save()
        }
    }

    nonisolated private static func send(
        body: Data, apiKey: String, onRetry: @escaping @Sendable (String) -> Void,
        onEarlyTool: (@Sendable (ToolUseRequest) async throws -> Void)? = nil
    ) async throws -> Data {
        let provider = AIProvider.current
        guard !apiKey.isEmpty else { throw ComputerUseProtocolError.api(message: needsAI) }
        var request = URLRequest(url: provider.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if provider == .claude {
            request.httpBody = body
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue(ComputerUseConfig.anthropicVersion, forHTTPHeaderField: "anthropic-version")
        } else {
            request.httpBody = try ChatCompletions.request(from: body, provider: provider, model: provider.model)
            if provider != .ollama && !apiKey.isEmpty && apiKey != "local" { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization") }
        }
        // ponytail: only Claude streams; the others act once the whole reply is in.
        let onEarlyTool = provider == .claude ? onEarlyTool : nil

        // Error bodies are parsed by ComputerUseProtocol.parseResponse, which
        // surfaces the API's own message.
        var attempt = 0
        var acted = false   // once something has been clicked or typed, never send the request again
        while true {
            do {
                let data: Data
                let response: URLResponse
                if let onEarlyTool {
                    let (bytes, streamed) = try await URLSession.shared.bytes(for: request)
                    response = streamed
                    if (streamed as? HTTPURLResponse)?.statusCode == 200 {
                        var reply = StreamAssembler()
                        var pending: ToolUseRequest?
                        for try await line in bytes.lines {
                            switch try reply.feed(line) {
                            case .toolStarted:
                                // Another action follows, so the previous one can run now, without a screenshot.
                                if let tool = pending { pending = nil; acted = true; try await onEarlyTool(tool) }
                            case .toolReady(let tool): pending = tool
                            case .fallback:
                                if acted { throw ComputerUseProtocolError.api(message: "The model changed partway, so I stopped.") }
                                pending = nil
                            case nil: break
                            }
                        }
                        let message = try reply.message()
                        record(message, body: body, provider: provider)
                        return message
                    }
                    var body = Data()
                    for try await byte in bytes { body.append(byte) }
                    data = body
                } else {
                    (data, response) = try await URLSession.shared.data(for: request)
                }
                if let http = response as? HTTPURLResponse,
                   RetryPolicy.isRetryable(status: http.statusCode),
                   attempt < RetryPolicy.maxAttempts - 1 {
                    let wait = RetryPolicy.delay(
                        attempt: attempt,
                        retryAfter: http.value(forHTTPHeaderField: "retry-after").flatMap(TimeInterval.init))
                    onRetry("Busy (\(http.statusCode)), retrying in \(Int(wait.rounded(.up)))s…")
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    attempt += 1
                    continue
                }
                let message = provider == .claude ? data : try ChatCompletions.response(from: data)
                record(message, body: body, provider: provider)
                return message
            } catch let error as URLError where !acted && RetryPolicy.isRetryable(error) && attempt < RetryPolicy.maxAttempts - 1 {
                let wait = RetryPolicy.delay(attempt: attempt, retryAfter: nil)
                onRetry("Connection problem, retrying in \(Int(wait.rounded(.up)))s…")
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                attempt += 1
            } catch let error as ComputerUseProtocolError where onEarlyTool != nil && !acted && attempt < RetryPolicy.maxAttempts - 1 {
                // The stream broke off or reported an error ("overloaded") before anything was done.
                let wait = RetryPolicy.delay(attempt: attempt, retryAfter: nil)
                onRetry("The reply was cut off (\(error.localizedDescription)), retrying in \(Int(wait.rounded(.up)))s…")
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                attempt += 1
            }
        }
    }

    private static func describe(_ action: ComputerAction) -> String {
        switch action {
        case .screenshot: return "look at screen"
        case .cursorPosition: return "read cursor position"
        case .mouseMove(let p): return "move to (\(Int(p.x)), \(Int(p.y)))"
        case .leftClick(let p): return "click" + describe(p)
        case .rightClick(let p): return "right-click" + describe(p)
        case .middleClick(let p): return "middle-click" + describe(p)
        case .doubleClick(let p): return "double-click" + describe(p)
        case .tripleClick(let p): return "triple-click" + describe(p)
        case .drag(let from, let to):
            return "drag (\(Int(from.x)), \(Int(from.y))) to (\(Int(to.x)), \(Int(to.y)))"
        case .key(let combo): return "press \(combo)"
        case .type(let text): return "type \"\(text.prefix(60))\""
        case .scroll(_, let direction, let amount): return "scroll \(direction.rawValue) \(amount)"
        case .wait(let seconds): return "wait \(seconds)s"
        }
    }

    private static func describe(_ action: SystemAction) -> String {
        switch action {
        case .openApp(let name): return "open \(name)"
        case .quitApp(let name): return "quit \(name)"
        case .openURL(let url, let app): return "open \(url.host ?? url.absoluteString)" + (app.map { " in \($0)" } ?? "")
        case .listApps: return "list running apps"
        }
    }

    private static func describe(_ point: CGPoint?) -> String {
        guard let point = point else { return "" }
        return " at (\(Int(point.x)), \(Int(point.y)))"
    }
}
