import Combine
import IOKit.ps
import SwiftUI

@MainActor
final class AgentWindowController {
    static let shared = AgentWindowController()

    let agent = ComputerUseAgent()
    private var window: NSWindow?
    private let sight = WindowSight()
    private var phaseObserver: AnyCancellable?

    /// True only while the window is actually on screen (not hidden, not in the Dock).
    var windowVisible: Bool { !animating && (window.map { $0.isVisible && !$0.isMiniaturized } ?? false) }

    /// "Minimize" tucks the window away to the menu-bar mascot instead of the Dock.
    @MainActor private final class HideHelper: NSObject {
        @objc func hide(_ sender: Any?) { AgentWindowController.shared.hideToBar() }
        @objc func close(_ sender: Any?) { AgentWindowController.shared.closeCompletely() }
    }
    private let hideHelper = HideHelper()
    private var restoreFrame: NSRect?
    private var animating = false
    private var presenting = false

    /// The window shrinks into (and grows out of) the status bar at top centre.
    private func iconRect(for w: NSWindow) -> NSRect { ListeningHUD.shared.barRect() }
    /// Who had the keyboard before the window opened; it gets it back when the window goes.
    private var before: NSRunningApplication?
    /// Clicked while the window was still shrinking: open it again as soon as it has.
    private var reopen = false

    private func giveFocusBack() {
        if NSApp.isActive, let before, !before.isTerminated { before.activate(options: []) }
        before = nil
    }

    /// Close: stop listening and any task, and leave only the menu-bar icon (no top bar).
    fileprivate func closeCompletely() {
        guard let w = window, w.isVisible, !animating else { return }
        ListeningHUD.shared.docked = false
        ListeningHUD.shared.dismissed = true
        stopEverything()
        agent.dismissResult()
        restoreFrame = WindowRestore.frame(current: w.frame, saved: restoreFrame, presenting: presenting)
        w.orderOut(nil)
        giveFocusBack()
        ListeningHUD.shared.refresh()
    }

    /// Minimize: shrink the window into the menu-bar mascot, then hide it.
    fileprivate func hideToBar() {
        guard let w = window, w.isVisible, !animating else { return }
        animating = true
        ListeningHUD.shared.docked = true
        ListeningHUD.shared.fadeInPlace = true
        ListeningHUD.shared.refresh()   // bar fades in right away, while the window is still shrinking into it
        let original = WindowRestore.frame(current: w.frame, saved: restoreFrame, presenting: presenting)
        restoreFrame = original
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if !Self.calm { w.animator().setFrame(self.iconRect(for: w), display: true) }
            w.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                w.orderOut(nil)
                w.setFrame(original, display: false)
                w.alphaValue = 1
                self.animating = false
                if self.reopen { self.reopen = false; self.present(w) } else { self.giveFocusBack() }
            }
        })
    }

    /// Reduce Motion in System Settings: fade, don't fly.
    private static var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Open: grow the window out of the menu-bar mascot to where it was.
    private func present(_ w: NSWindow) {
        ListeningHUD.shared.docked = false
        ListeningHUD.shared.dismissed = false
        // Opening the window with Hands-free on means it listens again.
        let voice = VoiceCommandController.shared
        if voice.handsFree && voice.sleeping { voice.resume() }
        let target = restoreFrame ?? w.frame
        restoreFrame = target
        presenting = true
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { before = front }
        w.setFrame(Self.calm ? target : iconRect(for: w), display: false)
        w.alphaValue = 0
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.05, 0.4, 1)
            w.animator().setFrame(target, display: true)
            w.animator().alphaValue = 1
        }, completionHandler: {
            Task { @MainActor in self.presenting = false }
        })
    }

    /// One-tap kill switch (bar tap / mascot click): stop the task, the voice and any speech.
    func stopEverything() {
        CameraShot.shared.close()
        if agent.isRunning { agent.stop() }
        ScreenTourOverlay.shared.close()
        // Pause (mic off) but keep the hands-free switch on; a mascot click resumes.
        if VoiceCommandController.shared.handsFreeActive { VoiceCommandController.shared.pause() }
        Speaker.shared.stop()
    }

    /// "Stop listening" from the menu: stop the work and tuck the bar away until "Hey Click".
    func hush() {
        CameraShot.shared.close()
        if agent.isRunning { agent.stop() }
        ScreenTourOverlay.shared.close()
        Speaker.shared.stop()
        VoiceCommandController.shared.hush()
        ListeningHUD.shared.refresh()
    }

    /// Nothing of yours keeps running or showing when the guard takes over.
    func stopForGuard() {
        CameraShot.shared.close()
        if agent.isRunning { agent.stop() }
        ScreenTourOverlay.shared.close()
        SystemControl.forget()
        MessagesControl.shared.forget()
    }

    /// Tap on the top bar: stop while it listens or works; start listening when it isn't.
    func barTapped() {
        let voice = VoiceCommandController.shared
        if agent.isRunning || voice.awake {
            // Stops the work and the conversation, not the listening.
            if agent.isRunning { agent.stop() }
            ScreenTourOverlay.shared.close()
            Speaker.shared.stop()
            voice.endConversation()
        } else if voice.micOpen {
            stopEverything()
        } else if voice.handsFree {
            voice.resume()
        } else {
            voice.handsFree = true
        }
    }

    /// False when minimised or closed to the top bar.
    var isOnScreen: Bool { window?.isVisible == true }

    func toggle() {
        let move = IconClick.move(visible: window?.isVisible == true, here: window?.isOnActiveSpace == true, shrinking: animating)
        if move == .tuck { hideToBar() } else { show() }
    }

    private var pendingMessage: (MessageRequest, Date)?
    private var wrongChat: (DirectMessage, Date)?
    private var pendingReminder: (when: Date?, asked: Date, sticky: Bool)?

    private func startTask(_ text: String) {
        let key = ComputerUseAgent.storedAPIKey()
        guard !key.isEmpty || ComputerUseAgent.isInstant(text) else {
            say(AppSettingsStorage.isLocked ? "I can't read your saved key. Quit OpenClick, open it again and allow it to use the Keychain."
                : ComputerUseAgent.needsAI)
            return
        }
        // A soft tick instead of saying "On it" before every task; results are still spoken.
        if !FastCommandParser.isFast(text) && !self.agent.isRunning {
            switch TalkMode.current() {
            case .talkative: Speaker.shared.say(agent.followsUp(text) ? "I see, let me look." : ["On it!", "Sure, let me do that.", "You got it, working on it."].randomElement()!)
            case .normal: NSSound(named: "Tink")?.play()
            case .silent: break
            }
        }
        self.agent.start(task: text, apiKey: key, model: ComputerUseAgent.storedModel())
    }

    private func handle(_ step: @escaping @MainActor () async -> MessagesControl.Outcome) {
        Task {
            switch await step() {
            case .say(let reply): self.say(reply)
            case .task(let task): self.startTask(task)
            }
        }
    }

    private func say(_ reply: String) {
        agent.showReply(reply)
        Speaker.shared.say(reply)
    }

    private func run(_ command: LocalCommand) {
        let reply: String
        if case .system = command {} else { SystemControl.forget() }
        switch command {
        case .system(let system):
            reply = SystemControl.run(system)
            agent.showReply(reply)
            Speaker.shared.say(reply)
            // A question you must answer has to be seen, even when silent.
            if case .power(let action) = system, action.needsConfirmation { show() }
            // If an app holds up the shut down with a question, read it out and ask.
            if system == .confirm {
                Task { [weak self] in
                    for _ in 0..<5 {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if let question = DialogReader.ask() { self?.say(question); return }
                    }
                }
            }
            return
        case .usage(let question):
            let provider = AIProvider.current
            reply = question.answer(from: UsageLog.load(), provider: provider.rawValue.capitalized,
                                    model: provider == .claude ? ComputerUseAgent.storedModel() : provider.model)
            show()   // the figures are worth seeing
            agent.showReply(reply)
            Speaker.shared.say(reply)
            return
        case .talk(let mode):
            UserDefaults.standard.set(mode.rawValue, forKey: TalkMode.key)
            if mode == .silent { Speaker.shared.stop() }
            reply = "\(mode.title) mode."
            agent.showReply(reply)
            Speaker.shared.say(reply)
            return
        case .help:
            reply = LocalCommand.helpText(tip: LocalCommand.tips.randomElement() ?? LocalCommand.tips[0])
            show()
        case .time:
            reply = "It's \(DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short))."
        case .date:
            reply = "Today is \(DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .none))."
        case .dateAndTime:
            reply = "It's \(DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)) on \(DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .none))."
        case .battery:
            reply = Self.batteryReply()
        case .volume(let script, let done):
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            reply = error == nil ? done : "I couldn't change the volume."
            agent.showReply(reply)
            return
        }
        agent.showReply(reply)
        Speaker.shared.say(reply)
    }

    private static func batteryReply() -> String {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        for source in IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef] {
            if let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
               let level = details[kIOPSCurrentCapacityKey] as? Int {
                let charging = details[kIOPSIsChargingKey] as? Bool == true
                return "Battery is at \(level) percent\(charging ? " and charging" : "")."
            }
        }
        return "I couldn't read the battery."
    }

    private let dictationTyper = ComputerActionExecutor()
    private var lastSpoken: String?   // for "type that"; kept in memory only

    /// Puts words into whatever field has the cursor.
    private func dictate(_ text: String) {
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else { return }
        let ownWindowHadFocus = NSApp.isActive
        if ownWindowHadFocus { NSApp.deactivate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (ownWindowHadFocus ? 0.3 : 0.05)) {
            let size = ComputerActionExecutor.mainDisplayPointSize()
            let scaling = ScreenScaling(pointSize: size, imageSize: ScreenScaling.imageSize(for: size))
            do { _ = try self.dictationTyper.perform(.type(text), scaling: scaling) }
            catch { NSSound.beep() }
        }
    }

    /// Hold Right Option to talk; the transcript becomes the agent's task.
    func startVoice() {
        let voice = VoiceCommandController.shared
        voice.isBusy = { [weak self] in (self?.agent.isRunning ?? false) || Speaker.shared.isSpeaking }
        voice.canSteer = { [weak self] in (self?.agent.steerable ?? false) && !Speaker.shared.isSpeaking }
        TutorialGuide.shared.takeOver = { [weak self] topic in
            self?.agent.start(task: "Show me how to do this: " + topic, apiKey: ComputerUseAgent.storedAPIKey(),
                              model: ComputerUseAgent.storedModel())
        }
        GazeTracker.shared.follow(voice.$awake)
        AgendaControl.shared.start()
        WellbeingControl.shared.start()
        DayAheadControl.shared.start()
        GuardControl.keepPhotosTidy()
        TutorialGuide.shared.follow = { [weak self] question in await self?.agent.follow(question) }
        voice.onCommand = { [weak self] raw in
            guard let self else { return }
            var text = FastCommandParser.splitGlued(raw)
            // Guarding: visitors can leave a message or ask to unlock, and nothing else.
            if GuardControl.shared.armed { GuardControl.shared.heard(WakeWord.strip(text)); return }
            AppLog.write("heard", text)   // everything said to it, so nothing is dropped without a trace
            if case .start(let silent) = GuardCommand.parse(WakeWord.strip(text)) {
                self.stopForGuard()
                GuardControl.shared.start(silent: silent)
                return
            }
            // "OK type …" goes into the text box as it is, before anything in it can be taken for a request.
            if !self.agent.isRunning, self.pendingMessage == nil, !SystemControl.isWaiting, DictationCommand.begins(WakeWord.strip(raw)),
               let words = DictationCommand.text(from: WakeWord.strip(raw), previous: self.lastSpoken) {
                // After "OK type" and a change of mind.
                if !["cancel", "never mind", "nevermind", "forget it"].contains(words.lowercased().trimmingCharacters(in: .punctuationCharacters)) { self.dictate(words) }
                return
            }
            // Its own window, also while it works.
            if let order = OwnWindowOrder.parse(text) {
                switch order {
                case .tuck: if self.windowVisible { self.hideToBar() } else { self.say("I'm already tucked away.") }
                case .show: self.show()
                }
                return
            }
            if self.agent.isRunning {
                let said = WakeWord.strip(text)
                if Safety.isAsking, let yes = SystemCommand.answer(said) {
                    if yes { Speaker.shared.say("Press Now on the card to confirm.") } else { Safety.decline() }
                    return
                }
                switch TaskControl.parse(said) {
                case .stop: self.agent.stop(); return
                case .pause: if self.agent.pause() { return }
                case .resume: if self.agent.steerable { self.agent.carryOn(); return }
                case nil: break
                }
            }
            if ScreenDrawings.shared.isShowing, ScreenDrawing.isClear(WakeWord.strip(text)) {
                ScreenDrawings.shared.clear()
                return
            }
            // "Open this", with your eyes saying which.
            if GazeTracker.enabled, !self.agent.isRunning, let look = GazeCommand.parse(WakeWord.strip(text)) {
                Task { if let problem = await GazeTracker.shared.act(look) { self.say(problem) } }
                return
            }
            if let mode = BarMode.parse(WakeWord.strip(text)) {
                UserDefaults.standard.set(mode.rawValue, forKey: BarMode.key)
                ListeningHUD.shared.refresh()
                Speaker.shared.say(mode.reply)
                return
            }
            if RepeatRequest.matches(text) {
                let last = Speaker.shared.lastSpoken
                Speaker.shared.say(last.isEmpty ? "I haven't said anything yet." : last, force: true)
                return
            }
            // A dialog was just read out: the name of one of its buttons presses it.
            if let done = DialogReader.answer(text) { self.say(done); return }
            // "I'm back" with no guard running: say so, rather than let the AI invent a report.
            if GuardCommand.parse(WakeWord.strip(text)) == .stop {
                self.say("Welcome back. I wasn't in Guard mode, so I have nothing to report.")
                return
            }
            if DialogChoice.isAsking(text) { self.say(DialogReader.ask() ?? "I don't see a dialog."); return }
            // Partway through a lesson: "let me try" turns it into a guide.
            if let lesson = self.agent.lesson, ["let me try", "let me do it", "hey click let me try"]
                .contains(text.lowercased().trimmingCharacters(in: .punctuationCharacters)) {
                self.agent.stop(reason: "Your turn.")
                self.agent.start(task: "Guide me: " + lesson, apiKey: ComputerUseAgent.storedAPIKey(), model: ComputerUseAgent.storedModel())
                return
            }
            // Anything else said during a task changes it.
            if !SystemControl.isWaiting, self.agent.tell(WakeWord.strip(text)) { return }
            // While a guide is open: "next", "back", "show me".
            if TutorialGuide.shared.isOpen, !SystemControl.isWaiting, let step = Tutorial.command(text) {
                TutorialGuide.shared.perform(step)
                return
            }
            if self.agent.interrupted != nil, !self.agent.isRunning, Tutorial.isResume(text) {
                self.agent.resume(apiKey: ComputerUseAgent.storedAPIKey(), model: ComputerUseAgent.storedModel())
                return
            }
            if !self.agent.isRunning, self.agent.interrupted == nil, Tutorial.isResume(text) {
                self.say("There's nothing to resume.")
                return
            }
            // While "Should I shut down?" waits, "yes", "go ahead" or "no" answer it.
            if SystemControl.isWaiting, let yes = SystemCommand.answer(text) {
                if yes { self.run(.system(.confirm)); return }
                let reply = SystemControl.cancel()
                self.agent.showReply(reply)
                Speaker.shared.say(reply)
                return
            }
            // Nudges and computer time, before the calendar: "every hour" isn't an appointment.
            if let request = Wellbeing.parse(text) {
                SystemControl.forget()
                self.say(WellbeingControl.shared.perform(request))
                return
            }
            // The words for a message asked for a moment ago.
            text = DirectMessage.heard(WakeWord.strip(text))
            if CameraShot.shared.isOpen, CameraRequest.isClose(text) {
                CameraShot.shared.close()
                self.say("Camera closed.")
                return
            }
            // "Is this the right one?" about the open WhatsApp chat.
            if let (waiting, _) = MessagesControl.shared.checking, MessagesControl.shared.isChecking, !self.agent.isRunning {
                if DirectMessage.isYes(text) {
                    let reply = self.agent.finalReply
                    Task { self.say(await MessagesControl.shared.sendToOpenChat(reply: reply)) }
                    return
                }
                MessagesControl.shared.forget()
                if MessageRequest.isCancel(text), text.lowercased().hasPrefix("no") {
                    self.pendingMessage = nil
                    self.wrongChat = (waiting, Date())
                    self.say("Okay, nothing sent. Who should it go to? Say the full name.")
                    return
                }
                if MessageRequest.isCancel(text) { self.say("Okay, I won't send anything."); return }
            }
            if let (waiting, asked) = self.wrongChat {
                self.wrongChat = nil
                if Date().timeIntervalSince(asked) < 90 {
                    if MessageRequest.isCancel(text) { self.say("Okay, I won't send anything."); return }
                    let corrected = DirectMessage(to: text.trimmingCharacters(in: .punctuationCharacters), words: waiting.words, isWhatsApp: true)
                    self.handle { await MessagesControl.shared.start(corrected) }
                    return
                }
            }
            // A drafted iMessage waits for your word.
            if MessagesControl.shared.isAsking {
                if MessageRequest.isCancel(text) { MessagesControl.shared.forget(); self.say("Okay, I won't send anything."); return }
                self.handle { await MessagesControl.shared.choose(text) }
                return
            }
            if MessagesControl.shared.hasDraft {
                let said = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if ["send", "send it", "yes send it", "send the message", "confirm"].contains(said) {
                    Task { self.say(await MessagesControl.shared.send()) }
                    return
                }
                MessagesControl.shared.forget()
                if MessageRequest.isCancel(text) { self.say("Okay, I left it unsent."); return }
            }
            if let (message, asked) = self.pendingMessage {
                self.pendingMessage = nil
                if Date().timeIntervalSince(asked) < 90 {
                    if MessageRequest.isCancel(text) { self.say("Okay, I won't send anything."); return }
                    if message.isDirect {
                        let direct = DirectMessage(to: message.to, words: text, isWhatsApp: message.app?.lowercased() == "whatsapp")
                        self.handle { await MessagesControl.shared.start(direct) }
                        return
                    }
                    text = message.task(saying: text)
                }
            }
            if let corrected = Correction.task(from: text, previous: self.lastSpoken) {
                SystemControl.forget()
                self.lastSpoken = corrected
                self.startTask(corrected)
                return
            }
            // Anything with "type" in it is plain dictation, ahead of email, messages and the model:
            // no mouse, no API key.
            if let words = DictationCommand.text(from: text, previous: self.lastSpoken) {
                SystemControl.forget()
                self.dictate(words)
                return
            }
            self.lastSpoken = text
            // Email choice and "open my email": no AI needed.
            if let provider = EmailSettings.providerChange(text) {
                UserDefaults.standard.set(provider.rawValue, forKey: EmailSettings.providerKey)
                self.say("Okay, I'll use \(provider.rawValue.capitalized) for email.")
                return
            }
            if let open = EmailSettings.current().openRequest(text) {
                SystemControl.forget()
                if let url = EmailSettings.inbox(open.provider, account: open.account) {
                    NSWorkspace.shared.open(url)
                } else if let mail = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail") {
                    NSWorkspace.shared.openApplication(at: mail, configuration: NSWorkspace.OpenConfiguration())
                }
                self.say("Opening your email.")
                return
            }
            // Email and search go to the agent: no calendar, dictation or other shortcut may claim them.
            if MailRequest.matches(text), !Tutorial.isDemo(text), !Tutorial.matches(text) {
                SystemControl.forget()
                self.startTask(text)
                return
            }
            if let request = FileSend.parse(text) {
                SystemControl.forget()
                self.handle { await MessagesControl.shared.start(request) }
                return
            }
            if let direct = DirectMessage.parse(text) {
                SystemControl.forget()
                self.handle { await MessagesControl.shared.start(direct) }
                return
            }
            if let message = MessageRequest.parse(text) {
                SystemControl.forget()
                self.pendingMessage = (message, Date())
                self.say(message.question)
                return
            }
            // Anything else in WhatsApp: bring it to the front, then let the agent do it.
            if WhatsAppRequest.matches(text), MessageRequest.parse(text) == nil {
                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") {
                    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
                }
                SystemControl.forget()
                self.startTask(text)
                return
            }
            if AgendaControl.shared.announcement != nil, let all = Agenda.acknowledgement(text) {
                AgendaControl.shared.acknowledge(all: all)
                self.say("Okay.")
                return
            }
            if DayAheadControl.shared.isShowing, Agenda.acknowledgement(text) != nil {
                DayAheadControl.shared.close()
                return
            }
            if DayAhead.isRequest(WakeWord.strip(text)) { DayAheadControl.shared.show(); return }
            // Calendar and reminders stay on the Mac: no key, no AI.
            // The answer to "What should I remind you about?".
            var request = Agenda.parse(text)
            if let waiting = self.pendingReminder {
                self.pendingReminder = nil
                if Date().timeIntervalSince(waiting.asked) < 90, request == nil {
                    if MessageRequest.isCancel(text) { self.say("Okay, no reminder."); return }
                    request = Agenda.answer(text, when: waiting.when)
                    if waiting.sticky, case .remind(let title, let when)? = request { request = .sticky(title: title, when: when) }
                }
            }
            if let request {
                SystemControl.forget()
                if case .askWhat(let when) = request { self.pendingReminder = (when, Date(), false) }
                if case .askSticky(let when) = request { self.pendingReminder = (when, Date(), true) }
                Task { @MainActor in
                    let reply = await AgendaControl.shared.perform(request)
                    self.say(reply)
                }
                return
            }
            // "Yes" to what the AI just asked, such as whether to go ahead with a hotel.
            if self.agent.isAsking, FollowUp.agrees(text) { self.startTask(text); return }
            if let local = LocalCommand.parse(text) { self.run(local); return }
            // A bare "yes go ahead" with nothing asked: no screenshot, no AI.
            if SystemCommand.answer(text) == true {
                let reply = "I'm not waiting on anything. Tell me what to do."
                self.agent.showReply(reply)
                Speaker.shared.say(reply)
                return
            }
            SystemControl.forget()
            self.startTask(text)
        }
        voice.onDictation = { [weak self] words in if !GuardControl.shared.armed { self?.dictate(words) } }
        let remote = PhoneRemote.shared
        remote.onCommand = { [weak voice] text in voice?.onCommand?(text) }
        remote.onStop = { [weak self] in
            guard let self else { return "" }
            let reply = RemoteReply.stopped(task: self.agent.isRunning, listening: VoiceCommandController.shared.handsFreeActive)
            self.stopEverything()
            return reply
        }
        // Resumes only what Stop paused: the phone never turns hands-free on by itself.
        remote.onStart = {
            let voice = VoiceCommandController.shared
            if voice.handsFree { voice.resume() }
            return RemoteReply.started(listening: voice.handsFree)
        }
        remote.status = { [weak self] in
            guard let agent = self?.agent else { return "" }
            let head = agent.isRunning ? ActivityText.from(log: agent.taskLog) : "Ready"
            return ([head] + agent.taskLog.suffix(6)).joined(separator: "\n")
        }
        remote.startIfEnabled()
        voice.start()
        OfflineOverlay.shared.start()
        StatusItemController.shared.start()
        ListeningHUD.shared.start()
        FloatingMascot.shared.startIfEnabled()
        // Get out of the way the moment a task starts; the status bulb shows progress.
        phaseObserver = agent.$phase.removeDuplicates().sink { [weak self] phase in
            guard let self else { return }
            switch phase {
            case .running: self.hideToBar()
            case .finished: if !self.agent.spokenByCaller, self.agent.speakFinal || TalkMode.current() == .talkative { Speaker.shared.say(self.agent.finalReply.isEmpty ? "Done." : self.agent.finalReply) }
            case .stopped(let reason): Speaker.shared.say(reason)
            case .failed(let message): Speaker.shared.say(OfflineVoice.failure(message))
            case .idle: break
            }
        }
    }

    func show() {
        if let window = window {
            if animating {
                reopen = true
            } else if window.isVisible {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            } else {
                present(window)
            }
            return
        }
        let hosting = NSHostingController(rootView: AgentPanelView(agent: agent).modifier(PausedUnseen(sight: sight)))
        hosting.sizingOptions = []   // let us shrink the window freely for the hide animation
        let newWindow = NSWindow(contentViewController: hosting)
        newWindow.title = "OpenClick"
        newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        newWindow.titlebarAppearsTransparent = true
        newWindow.titleVisibility = .hidden
        newWindow.isMovableByWindowBackground = true
        newWindow.isOpaque = false
        newWindow.backgroundColor = .clear
        newWindow.appearance = NSAppearance(named: .darkAqua)
        newWindow.setContentSize(NSSize(width: 440, height: 640))
        newWindow.level = .floating
        newWindow.collectionBehavior.insert(.moveToActiveSpace)   // comes to you, not you to it
        OwnWindows.hideFromAI(newWindow)
        newWindow.isReleasedWhenClosed = false
        newWindow.center()
        newWindow.contentMinSize = NSSize(width: 320, height: 420)
        window = newWindow
        sight.follow(newWindow)
        if let mini = newWindow.standardWindowButton(.miniaturizeButton) {
            mini.target = hideHelper
            mini.action = #selector(HideHelper.hide(_:))
        }
        if let close = newWindow.standardWindowButton(.closeButton) {
            close.target = hideHelper
            close.action = #selector(HideHelper.close(_:))
        }
        // A menu-bar app has no menus to carry these.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak newWindow] event in
            guard let self, let newWindow, event.window === newWindow,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return event }
            switch event.charactersIgnoringModifiers {
            case "m": self.hideToBar(); return nil
            case "w": self.closeCompletely(); return nil
            default: return event
            }
        }
        restoreFrame = newWindow.frame
        present(newWindow)
    }
}

struct AgentPanelView: View {
    @ObservedObject private var agenda = AgendaControl.shared
    @ObservedObject var agent: ComputerUseAgent
    @ObservedObject private var voice = VoiceCommandController.shared
    @State private var task: String = ""
    @State private var apiKey: String = ComputerUseAgent.storedAPIKey()
    @State private var model: String = ComputerUseAgent.storedModel()
    @State private var showSettings: Bool = false
    @AppStorage(SetupView.doneKey) private var setupDone = false
    @AppStorage(CloudSpeech.languageKey) private var languages: String = ""
    @State private var connected: Bool = !ComputerUseAgent.storedAPIKey().isEmpty

    var body: some View {
        ZStack {
            PanelBackground(active: busy)
            if !setupDone {
                SetupView(apiKey: $apiKey, connected: $connected) {
                    setupDone = true
                    NSApp.keyWindow?.level = .floating
                }
                .frame(minWidth: 400, minHeight: 540)
            } else { agentBody }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: connected)
    }

    /// Mascot and rings animate only while working or while you are actually speaking.
    private var lively: Bool { voice.micOpen && voice.speaking }
    private var busy: Bool { agent.isRunning || lively }

    private var canRun: Bool { !task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private static let suggestions = ["Open 3 new tabs", "Open Notes", "What can you do?"]

    @ViewBuilder private var agentBody: some View {
        if showSettings {
            SettingsView(apiKey: $apiKey, connected: $connected) { showSettings = false }
                .frame(minWidth: 300, minHeight: 400)
        } else {
            agentMain
        }
    }

    /// Fits whatever size the window is: a short one gives up the mascot first, then the suggestions.
    private var agentMain: some View {
        GeometryReader { space in
            agentStack(height: space.size.height)
                .frame(width: space.size.width, height: space.size.height, alignment: .top)
        }
    }

    private func agentStack(height: CGFloat) -> some View {
        VStack(spacing: height < 560 ? 8 : 12) {
            header
            if !connected {
                Button { showSettings = true } label: {
                    Label("Connect an AI to do more than simple commands", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 8)
                        .glassCard(radius: 12, highlight: true)
                }
                .buttonStyle(.plain)
            }
            hero(mascot: height >= 600 ? 78 : height >= 500 ? 52 : 0)
            languageSwitcher
            composer
            if height >= 460 && !agent.isRunning && agent.log.isEmpty { chips }
            if case .failed(let why) = agent.phase, why.contains("Privacy & Security") {
                Button("Open Privacy & Security settings") { PermissionLinks.openPrivacyAndSecurity() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            activity
            HStack(spacing: 10) {
                ToggleTile(icon: voice.handsFree ? "ear.fill" : "ear", title: "Hands-free",
                           subtitle: "Say “Hey Click”", isOn: $voice.handsFree)
            }
            TalkModePicker()
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .padding(.top, 2)
    }

    /// Which of your languages is being listened for (hidden when there's only one).
    @ViewBuilder private var languageSwitcher: some View {
        let chosen = CloudSpeech.selected(languages)
        if chosen.count > 1 {
            Picker("Listening in", selection: Binding(get: { chosen[0] },
                                                      set: { languages = CloudSpeech.activating($0, in: languages) })) {
                // Keep the buttons in a fixed order while the active one changes.
                ForEach(chosen.sorted(), id: \.self) { Text(CloudSpeech.name($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var header: some View {
        HStack {
            StatusPill(text: statusText, color: statusColor, pulsing: agent.isRunning)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13))
                    .frame(width: 28, height: 28)
                    .glassCard(radius: 14)
            }
            .buttonStyle(.plain)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
    }

    private var mascotMood: String {
        if agenda.announcement != nil { return "happy" }
        if agent.isRunning { return "working" }
        if voice.micOpen { return "listening" }
        switch agent.phase {
        case .finished: return "happy"
        case .stopped, .failed: return "sad"
        default: return "idle"
        }
    }

    private func hero(mascot: CGFloat) -> some View {
        VStack(spacing: 6) {
            if mascot > 0 {
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [PanelStyle.orange.opacity(0.35), .clear], center: .center,
                                             startRadius: 10, endRadius: mascot))
                    PulseRings(active: busy, color: voice.micOpen ? PanelStyle.pink : PanelStyle.orange)
                    MascotView(working: busy, size: mascot, mood: mascotMood)
                        .modifier(Jumping(on: agenda.jumping))
                }
                .frame(width: mascot * 1.8, height: mascot * 1.55)
            }
            WaveformBars(level: voice.level)
                .opacity(voice.micOpen ? 1 : 0.25)
            if let end = agenda.timerEnd, agenda.announcement == nil { Countdown(end: end) }
            Text(agenda.announcement ?? voiceHint)
                .font(.system(size: agenda.announcement == nil ? 14 : 17, weight: agenda.announcement == nil ? .medium : .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .lineLimit(agenda.announcement == nil ? 2 : nil)
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture { agenda.acknowledge() }
                .foregroundStyle(voice.problem == nil ? Color.primary.opacity(0.85) : Color.red)
                .animation(.easeInOut, value: voiceHint)
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField(agent.isRunning ? "Tell me what to change…" : "Ask or tell me what to do…", text: $task)
                .textFieldStyle(.plain)
                .font(.system(size: 14, design: .rounded))
                .onSubmit {
                    guard canRun else { return }
                    let changing = agent.isRunning
                    run()
                    if changing { task = "" }
                }
            Button {
                if agent.isRunning { agent.stop() } else { run() }
            } label: {
                Image(systemName: agent.isRunning ? "stop.fill" : "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(PanelStyle.gradient))
                    .opacity(canRun || agent.isRunning ? 1 : 0.4)
            }
            .buttonStyle(.plain)
            .disabled(!canRun && !agent.isRunning)
            .accessibilityLabel(agent.isRunning ? "Stop" : "Run")
        }
        .padding(.leading, 16)
        .padding([.trailing, .vertical], 6)
        .glassCard(radius: 21, highlight: agent.isRunning || canRun)
    }

    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            chipRow
            ScrollView(.horizontal, showsIndicators: false) { chipRow }
        }
    }

    private var chipRow: some View {
        HStack(spacing: 6) {
            ForEach(Self.suggestions, id: \.self) { suggestion in
                Button { task = suggestion; run() } label: {
                    Text(suggestion)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glassCard(radius: 13)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var activity: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if agent.log.isEmpty {
                    EarlierTalks()
                }
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(agent.log.enumerated()), id: \.offset) { index, line in
                        ActivityRow(line: line)
                            .id(index)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(12)
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: agent.log.count)
            }
            .glassCard()
            .overlay(alignment: .topTrailing) {
                if !agent.log.isEmpty {   // before that, the list has its own link
                    Button { HistoryWindow.open() } label: { Image(systemName: "clock.arrow.circlepath").font(.system(size: 12)).padding(8) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Past conversations")
                }
            }
            .onChange(of: agent.log.count) { count in
                if count > 0 { withAnimation { proxy.scrollTo(count - 1, anchor: .bottom) } }
            }
        }
    }

    private var statusColor: Color {
        switch agent.phase {
        case .idle: return .gray
        case .running: return .orange
        case .finished: return .green
        case .stopped: return .yellow
        case .failed: return .red
        }
    }

    private var voiceHint: String {
        if let problem = voice.problem { return problem }
        if voice.awake { return voice.heard.isEmpty ? (voice.notice.isEmpty ? "I'm listening…" : voice.notice) : "“\(voice.heard)”" }
        if voice.listening { return voice.heard.isEmpty ? "Listening…" : "“\(voice.heard)”" }
        if voice.handsFree && voice.sleeping { return "Paused · switch Hands-free off and on to resume." }
        if voice.handsFreeActive {
            return voice.ambient.isEmpty ? "Listening for “Hey Click”…" : "Listening for “Hey Click” · heard “\(voice.ambient)”"
        }
        if agent.isRunning { return "On it…" }
        return "Hold Right ⌥ and say what to do, or type it."
    }

    private var statusText: String {
        switch agent.phase {
        case .idle: return "Ready"
        case .running: return ActivityText.from(log: agent.taskLog)
        case .finished: return "Finished"
        case .stopped(let reason): return reason
        case .failed(let message): return message
        }
    }

    private func run() {
        AppSettingsStorage.save(apiKey, account: ComputerUseAgent.apiKeyAccount)
        AppSettingsStorage.save(model, account: ComputerUseAgent.modelAccount)
        VoiceCommandController.shared.onCommand?(task)
    }
}

enum PermissionLinks {
    /// macOS 27 moved Accessibility under "Device Control and Data Access"; the old
    /// per-pane URLs no longer land there, so open Privacy & Security itself.
    static func openPrivacyAndSecurity() {
        let urls = ["x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
                    "x-apple.systempreferences:com.apple.preference.security"]
        for u in urls { if let url = URL(string: u), NSWorkspace.shared.open(url) { return } }
    }
}


/// Settings: answer only to your voice, and step aside during calls.
private struct VoiceIDFields: View {
    @AppStorage(VoiceID.enabledKey) private var onlyMe = true
    @AppStorage(MicUse.pauseKey) private var pauseOnCalls = true
    @State private var known = VoiceID.isLearned
    @State private var status = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(known ? "Learn my voice again" : "Learn my voice") {
                    status = ""
                    VoiceLearner.shared.open { status = $0; known = VoiceID.isLearned }
                }
                if known { Button("Forget my voice") { VoiceID.forget(); known = false; status = "Forgotten." } }
            }
            if known && VoiceID.isBroken {
                Text("Your recording wasn’t clear, so “Hey Click” answers nobody. Learn your voice again, or untick the box below.")
                    .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if known { Toggle("Answer only to my voice", isOn: $onlyMe).toggleStyle(.checkbox).font(.system(size: 12)) }
            Toggle("Pause while another app uses the microphone", isOn: $pauseOnCalls).toggleStyle(.checkbox).font(.system(size: 12))
            Text("Other people’s “Hey Click” and commands are ignored. It is checked on this Mac, and is a help in a noisy room, not a password. Pausing needs macOS 14.2 or later.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty { Text(status).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }
}

/// Settings: where alerts go, and buttons to start guarding.
private struct GuardFields: View {
    var close: () -> Void
    @AppStorage(GuardControl.alertKey) private var alertTo = ""
    @State private var status = ""
    @State private var knowsFace = OwnerFace.isLearned

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Your iPhone number or Apple ID for alerts", text: $alertTo).textFieldStyle(.roundedBorder).font(.system(size: 12))
            Text("Say “guard my laptop”, or “silent guard”. Photos stay in Pictures › OpenClick Guard for three days; alerts send them by iMessage. Unlock with Touch ID or your password. Keep the lid open. Tell people they may be photographed where the law requires it.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Send test alert") {
                    guard let to = GuardText.address(alertTo) else { status = "Enter a phone number with country code, or an email."; return }
                    status = "Sending…"
                    GuardControl.send("Test alert from your Mac.", photo: nil, to: to) { problem in
                        status = problem ?? "Sent. Check that your iPhone buzzed."
                    }
                }
                Button("Guard now") { close(); VoiceCommandController.shared.onCommand?("guard my laptop") }
                Button("Silent guard") { close(); VoiceCommandController.shared.onCommand?("silent guard") }
            }
            HStack {
                Button(knowsFace ? "Learn my face again" : "Learn my face") {
                    status = ""
                    FaceLearner.shared.open { status = $0; knowsFace = OwnerFace.isLearned }
                }
                if knowsFace { Button("Forget my face") { OwnerFace.forget(); knowsFace = false; status = "Forgotten." } }
            }
            Text("So it greets you instead of asking a stranger’s questions. It stays on this Mac, and you still unlock with Touch ID.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !status.isEmpty { Text(status).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }
}

struct SettingsView: View {
    @Binding var apiKey: String
    @Binding var connected: Bool
    var close: () -> Void
    @AppStorage(Speaker.voiceKey) private var systemVoice: String = ""
    @AppStorage(Speaker.providerKey) private var provider: String = ""
    @AppStorage(CloudSpeech.languageKey) private var language: String = ""
    @State private var keys: [TTSProvider: String] = Dictionary(uniqueKeysWithValues: TTSProvider.allCases.map {
        ($0, AppSettingsStorage.load(account: $0.keyAccount) ?? "") })
    @State private var voiceIDs: [TTSProvider: String] = Dictionary(uniqueKeysWithValues: TTSProvider.allCases.map {
        ($0, UserDefaults.standard.string(forKey: Speaker.voiceIDKey($0)).flatMap { $0.isEmpty ? nil : $0 } ?? $0.defaultVoiceID) })
    @State private var status = ""
    @ObservedObject private var remote = PhoneRemote.shared
    @AppStorage(PhoneRemote.enabledKey) private var remoteOn = false
    @AppStorage(PhoneRemote.secureKey) private var remoteSecure = true
    @AppStorage(PhoneRemote.nameKey) private var remoteName = "openclick"
    @AppStorage(PhoneRemote.screenKey) private var remoteScreen = false
    @AppStorage(MascotView.use3DKey) private var mascot3D = true
    @AppStorage(FloatingMascot.enabledKey) private var floating = false
    @AppStorage(SafetyRules.askKey) private var askFirst = true
    @AppStorage(AgendaControl.alertsKey) private var agendaAlerts = false
    @State private var agendaNote = ""
    @AppStorage(AppLog.key) private var keepLog = false
    @AppStorage(BarMode.key) private var barMode = BarMode.always.rawValue
    @AppStorage(HUDStyle.key) private var hudStyle = HUDStyle.aura.rawValue
    @AppStorage(HUDPart.bigKey) private var hudBig = false
    @AppStorage(HUDPart.key) private var hudHidden = ""
    @AppStorage(EmailSettings.providerKey) private var emailApp = "mail"
    @AppStorage(EmailSettings.accountsKey) private var emailAccounts = ""
    @AppStorage(SafetyRules.countdownKey) private var countdown = 10
    @AppStorage(SafetyRules.driveKey) private var allowControl = true
    @AppStorage(SafetyRules.toleranceKey) private var tolerance = "standard"
    @AppStorage(ActionSpeed.key) private var actionSpeed = ActionSpeed.balanced.rawValue
    @AppStorage(PrivacyRules.appsKey) private var privateApps = PrivacyRules.usual
    @AppStorage(PrivacyRules.titlesKey) private var privateTitles = ""
    @AppStorage(PrivacyRules.unsharedKey) private var unshared = false
    @State private var voices: [CloudVoice] = []
    @State private var voiceStatus = ""

    private func loadVoices() async {
        voices = []
        voiceStatus = ""
        guard let p = selected, !(keys[p] ?? "").isEmpty else { return }
        voiceStatus = "Loading voices…"
        var all: [CloudVoice] = []
        do {
            for _ in 0..<30 {
                guard let req = p.voicesRequest(apiKey: keys[p] ?? "", after: all.last?.id) else { break }
                let (data, response) = try await URLSession.shared.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else {
                    voiceStatus = "Couldn't load voices (HTTP \(code)). Check the API key."
                    return
                }
                let page = p.parseVoices(data)
                all += page.voices
                if !page.hasMore || page.voices.isEmpty { break }
            }
        } catch {
            if !Task.isCancelled { voiceStatus = "Couldn't load voices. Check your connection." }
            return
        }
        guard !Task.isCancelled else { return }
        voices = all.sorted { $0.name < $1.name }
        voiceStatus = all.isEmpty ? "No voices found." : ""
    }

    private func languageNote(_ chosen: [String]) -> String {
        switch CloudSpeech.engine(for: chosen, hasElevenLabs: !keys[.elevenlabs, default: ""].isEmpty,
                                  hasCartesia: !keys[.cartesia, default: ""].isEmpty) {
        case .onDevice: return chosen.count == 1 ? "English is recognised on your Mac." : "English is active and recognised on your Mac. Switch languages in the main window or say “Hey Click, switch to …”."
        case .elevenLabs: return "What you say after “Hey Click” (or holding Right ⌥) is sent to ElevenLabs, which detects the language. The wake phrase stays on your Mac."
        case .cartesia: return "Cartesia listens in one language at a time: what you say after “Hey Click” is sent to it. Switch in the main window or say “Hey Click, switch to …”."
        case nil: return "Other languages need a Cartesia API key: choose Cartesia under Voice, paste it, then Done. Until then only English is heard."
        }
    }

    private var selected: TTSProvider? { TTSProvider(rawValue: provider) }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Settings").font(.system(size: 20, weight: .bold, design: .rounded))
                Spacer()
                Button { save(); close() } label: {
                    Text("Done").font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .background(Capsule().fill(PanelStyle.gradient))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)

            ScrollView {
                VStack(spacing: 10) {
                    claudeCard
                    LoginToggle()
                    safetyCard
                    card("Guard mode", icon: "eye.fill") { GuardFields(close: { save(); close() }) }
                    agendaCard
                    wellbeingCard
                    emailCard
                    barCard
                    voiceIDCard
                    eyeSection
                    logCard
                    card("Memory", icon: "brain") { MemoryFields() }
                    languageCard
                    voiceCard
                    mascotCard
                    remoteCard
                    Button("Show the setup guide again") {
                        save(); close()
                        UserDefaults.standard.set(false, forKey: SetupView.doneKey)
                    }
                    .buttonStyle(.link).font(.caption)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
        }
        .padding(.top, 2)
        .onExitCommand { save(); close() }
        // Voice keys save themselves too, not only with Done.
        .task(id: Typed(keys: keys, voices: voiceIDs)) {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { save() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in save() }
        .onChange(of: apiKey) { connected = !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !AIProvider.current.needsKey }
        .task(id: "\(provider)|\(selected.map { keys[$0] ?? "" } ?? "")") {
            try? await Task.sleep(nanoseconds: 600_000_000)   // wait for typing or pasting to finish
            if !Task.isCancelled { await loadVoices() }
        }
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(PanelStyle.gradient))
                Text(title).font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard(radius: 16)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var claudeCard: some View {
        card("AI provider", icon: "sparkles") {
            ProviderFields(apiKey: $apiKey)
        }
    }

    private var safetyCard: some View {
        card("Safety", icon: "shield.fill") {
            Toggle("Ask before sending, deleting, paying or entering a password", isOn: $askFirst)
                .toggleStyle(.switch).font(.system(size: 12))
            Stepper("Countdown: \(countdown) s", value: $countdown, in: 3...30)
                .font(.system(size: 12)).disabled(!askFirst)
            note("If you don’t choose Now in time, it is not done.")
            Toggle("Allow mouse and keyboard control", isOn: $allowControl)
                .toggleStyle(.switch).font(.system(size: 12))
            note("Stop at any time: press Esc twice.")
            Picker("Pointer tolerance", selection: $tolerance) {
                Text("Sensitive").tag("sensitive")
                Text("Standard").tag("standard")
                Text("Assistive").tag("assistive")
            }
            .pickerStyle(.segmented).font(.system(size: 12))
            note("Moving the pointer this much pauses a task. Say “continue” to go on.")
            Picker("Action speed", selection: $actionSpeed) {
                ForEach(ActionSpeed.allCases, id: \.rawValue) { Text($0.rawValue.capitalized).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).font(.system(size: 12))
            note("Deliberate glides the pointer so you can follow. Fast clicks as soon as it arrives.")
            Text("Private apps, separated by commas").font(.system(size: 12))
            TextField("", text: $privateApps, axis: .vertical).textFieldStyle(.roundedBorder).font(.system(size: 12)).lineLimit(1...4)
            Text("Private windows, by words in their title").font(.system(size: 12))
            TextField("For example the name of your bank", text: $privateTitles).textFieldStyle(.roundedBorder).font(.system(size: 12))
            note("These are blacked out in every screenshot, and the AI may not click or type in them. A website counts only while its tab is the one showing. Screenshots come from the screen you are working on, whichever it is.")
            Toggle("Hide OpenClick from screen sharing", isOn: $unshared)
                .toggleStyle(.switch).font(.system(size: 12))
                .onChange(of: unshared) { _ in OwnWindows.settingChanged() }
            note("Off, OpenClick shows in your screenshots, recordings and shared screens, with your conversation and reminders. On, it is left out of all of them. The AI never sees it either way.")
        }
    }

    @AppStorage(AgendaControl.secondsKey) private var reminderSeconds = 20
    @AppStorage(DayAheadControl.enabledKey) private var dayAhead = true

    private var eyeSection: some View {
        card("Eye tracking", icon: "eye") { GazeFields() }
    }

    private var voiceIDCard: some View {
        card("My voice", icon: "person.wave.2") { VoiceIDFields() }
    }

    private var agendaCard: some View {
        card("Calendar and reminders", icon: "calendar") {
            Toggle("Remind me about events and reminders", isOn: Binding(get: { agendaAlerts }, set: { on in
                Task { @MainActor in
                    let allowed = await AgendaControl.shared.setAlerts(on)
                    agendaNote = on && !allowed ? "macOS didn’t allow it. Turn on OpenClick under Privacy & Security, Calendars and Reminders." : ""
                }
            }))
            .toggleStyle(.checkbox).font(.system(size: 12))
            note("Events 10 minutes before, reminders when due. Includes accounts added in System Settings, such as Google. A cloud voice, if chosen, receives the titles it reads out.")
            if !agendaNote.isEmpty { note(agendaNote) }
            Toggle("Show my day ahead when I first use the Mac each day", isOn: $dayAhead)
                .toggleStyle(.checkbox).font(.system(size: 12))
                .onChange(of: dayAhead) { _ in DayAheadControl.shared.start() }
            HStack { Button("Show it now") { DayAheadControl.shared.show() }; note("Or say “what's my day like”.") }
            Picker("Reminder stays for", selection: $reminderSeconds) {
                ForEach([10, 20, 30, 60], id: \.self) { Text("\($0) seconds").tag($0) }
            }
            .font(.system(size: 12))
            note("Say “sticky reminder to…” for one that stays until you tap it or say “got it”.")
        }
    }

    private var wellbeingCard: some View {
        card("Wellbeing", icon: "heart") { WellbeingFields() }
    }

    private var emailCard: some View {
        card("Email and messages", icon: "envelope") {
            Picker("Open email in", selection: $emailApp) {
                Text("Mail").tag("mail")
                Text("Gmail").tag("gmail")
                Text("Outlook").tag("outlook")
            }
            .pickerStyle(.segmented)
            Text("My accounts, one per line. The first is the default.").font(.system(size: 12))
            TextEditor(text: $emailAccounts)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 54)
            note("For example “work = me@company.com”, then say “open my work email”.")
            Button("Forget remembered contacts") { UserDefaults.standard.removeObject(forKey: MessagesControl.choicesKey) }
                .font(.caption)
            note("When several contacts share a name, OpenClick asks once and remembers your pick.")
        }
    }

    private var barCard: some View {
        card("HUD", icon: "sparkles.rectangle.stack") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(HUDStyle.allCases, id: \.self) { style in
                    let on = HUDStyle.from(hudStyle) == style
                    Button { hudStyle = style.rawValue } label: {
                        HStack(spacing: 9) {
                            Image(systemName: style.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(PanelStyle.gradient).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(style.title).font(.system(size: 12, weight: .bold))
                                Text(style.about).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(9).frame(maxWidth: .infinity, minHeight: 48).glassCard(radius: 12, highlight: on).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Picker("Size", selection: $hudBig) { Text("Small").tag(false); Text("Big").tag(true) }.pickerStyle(.segmented)
            DisclosureGroup("Show in the big size") {
                ForEach(HUDPart.allCases, id: \.self) { part in
                    Toggle(part.title, isOn: Binding(get: { !HUDPart.hidden(hudHidden).contains(part) }, set: { _ in hudHidden = HUDPart.toggled(part, in: hudHidden) }))
                        .toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: 12))
            Picker("When to show the HUD", selection: $barMode) {
                ForEach(BarMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden()
            note("Click the small HUD to make it big. Right-click it to change the style or hide a part. Drag Orbit and Buddy anywhere.")
            note("Auto-hide shows it only while I'm listening to you, working or speaking. Or say “hide the bar” and “show the bar”.")
        }
    }

    private var logCard: some View {
        card("Troubleshooting log", icon: "doc.text") {
            Toggle("Keep a log on this Mac", isOn: $keepLog).toggleStyle(.checkbox).font(.system(size: 12))
            HStack {
                Button("Past conversations") { HistoryWindow.open() }
                Button("Show log") { NSWorkspace.shared.activateFileViewerSelecting([AppLog.file]) }
                Button("Delete log") { AppLog.delete() }
            }
            .font(.caption)
            note("What you said, what OpenClick did and said. It can include names and message words. Never keys or screenshots; it is not uploaded.")
        }
    }

    private var languageCard: some View {
        card("Languages you speak", icon: "globe") {
            let chosen = CloudSpeech.selected(language)
            Menu(chosen.map(CloudSpeech.name).joined(separator: ", ")) {
                ForEach(CloudSpeech.languages, id: \.self) { code in
                    Toggle(CloudSpeech.name(code), isOn: Binding(get: { chosen.contains(code) }, set: { on in
                        let new = on ? chosen + [code] : chosen.filter { $0 != code }
                        language = new.joined(separator: ",")
                    }))
                    .disabled(!chosen.contains(code) && chosen.count >= CloudSpeech.maxLanguages)
                }
            }
            note("Up to \(CloudSpeech.maxLanguages). " + languageNote(chosen))
        }
    }

    private var voiceCard: some View {
        card("Voice for spoken replies", icon: "waveform") {
            Picker("Engine", selection: $provider) {
                Text("System voice (free, on-device)").tag("")
                if LocalVoiceEngine.supported { Text("Offline voice, Female or Male (free, on-device)").tag(LocalVoice.engine) }
                ForEach(TTSProvider.allCases, id: \.rawValue) { Text($0.title + " (API key)").tag($0.rawValue) }
            }
            .labelsHidden()
            if let p = selected {
                SecureField("Paste your \(p.title) API key", text: Binding(get: { keys[p] ?? "" }, set: { keys[p] = $0 }))
                    .textFieldStyle(.roundedBorder)
                if !voices.isEmpty {
                    VoiceList(provider: p, apiKey: keys[p] ?? "", voices: voices,
                              selection: Binding(get: { voiceIDs[p] ?? "" }, set: { voiceIDs[p] = $0 }))
                }
                if !voiceStatus.isEmpty { note(voiceStatus) }
                DisclosureGroup("Use a voice ID instead") {
                    TextField("\(p.title) voice ID (not a key)", text: Binding(get: { voiceIDs[p] ?? "" }, set: { voiceIDs[p] = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                .font(.system(size: 11))
                note("Replies and voice samples are sent to \(p.title) and may use your credits. If it fails, the system voice is used.")
            } else if provider == LocalVoice.engine, LocalVoiceEngine.supported {
                LocalVoiceSettings()
            } else {
                Picker("Voice", selection: $systemVoice) {
                    Text("Automatic (best installed)").tag("")
                    ForEach(Speaker.availableVoices(), id: \.identifier) { Text(Speaker.label(for: $0)).tag($0.identifier) }
                }
                .labelsHidden()
            }
            HStack {
                Button("Test voice") { save(); Speaker.shared.saveOfflineClips(); Speaker.shared.say("Hi, I'm OpenClick. How does this sound?", force: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { status = Speaker.shared.lastCloudError ?? "" } }
                Text(status).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var mascotCard: some View {
        card("Mascot", icon: "face.smiling") {
            Picker("", selection: $mascot3D) {
                Text("3D").tag(true)
                Text("2D").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden()
            HStack {
                Text("Floating mascot on the desktop").font(.system(size: 12))
                Spacer()
                Toggle("Floating mascot on the desktop", isOn: Binding(get: { floating }, set: { FloatingMascot.shared.setEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            note("Drag it anywhere. Tap to speak; it sends when you pause.")
        }
    }

    private var remoteCard: some View {
        card("Phone remote", icon: "iphone") {
            HStack {
                Text("Control this Mac from your iPhone").font(.system(size: 12))
                Spacer()
                Toggle("Control this Mac from your iPhone", isOn: Binding(get: { remoteOn }, set: { remote.setEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            if remoteOn {
                HStack(spacing: 6) {
                    Text("Address name").font(.system(size: 12))
                    TextField("openclick", text: $remoteName).textFieldStyle(.roundedBorder)
                        .onSubmit { remote.restart() }
                    Text(".local").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("Apply") { remote.restart() }
                }
                HStack {
                    Text("Secure connection (HTTPS)").font(.system(size: 12))
                    Spacer()
                    Toggle("Secure connection (HTTPS)", isOn: Binding(get: { remoteSecure },
                                                                      set: { remoteSecure = $0; remote.restart() }))
                        .toggleStyle(.switch).labelsHidden()
                }
                if !remoteSecure {
                    Text("Without it, anyone on this Wi-Fi could copy your secret link and control this Mac.")
                        .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if remoteSecure {
                    HStack {
                        Text("Show my screen on the phone").font(.system(size: 12))
                        Spacer()
                        Toggle("Show my screen on the phone", isOn: $remoteScreen).toggleStyle(.switch).labelsHidden()
                    }
                    note("Anyone with your link can then see this Mac's screen, including anything private on it.")
                    Button("AirDrop certificate to iPhone") { remote.sendCertificate() }
                    note("Once, on the iPhone: Settings → General → VPN & Device Management → install the profile. Then General → About → Certificate Trust Settings → turn it on. Do this again if you change the name.")
                }
            }
            if let link = remote.link {
                VStack(spacing: 10) {
                    if let qr = PhoneRemote.qrImage(link) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: 150, height: 150)
                            .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                    }
                    Text("Scan with your iPhone camera (same Wi-Fi)").font(.system(size: 12, weight: .medium))
                    HStack {
                        Button("Copy link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link, forType: .string)
                        }
                        Button("New link") { remote.resetLink() }
                    }
                }
                .frame(maxWidth: .infinity)
                note("Anyone with this link can control your Mac" + (remoteSecure ? "." : ", and it isn't encrypted: use it only on a network you trust."))
            }
            if let problem = remote.problem { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
    }

    /// What saves itself while you type; the AI key does so in ProviderFields.
    private struct Typed: Equatable { var keys: [TTSProvider: String]; var voices: [TTSProvider: String] }

    private func save() {
        let claude = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        AppSettingsStorage.save(claude, account: ComputerUseAgent.apiKeyAccount)
        connected = !claude.isEmpty || !AIProvider.current.needsKey
        for p in TTSProvider.allCases {
            AppSettingsStorage.save((keys[p] ?? "").trimmingCharacters(in: .whitespacesAndNewlines), account: p.keyAccount)
            UserDefaults.standard.set((voiceIDs[p] ?? "").trimmingCharacters(in: .whitespacesAndNewlines), forKey: Speaker.voiceIDKey(p))
        }
    }
}

struct TalkModePicker: View {
    @AppStorage(TalkMode.key) private var mode = TalkMode.current().rawValue

    var body: some View {
        Picker(selection: $mode) {
            ForEach(TalkMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0.rawValue) }
        } label: { Text("Voice") }
        .pickerStyle(.segmented)
        .labelsHidden()
        .onChange(of: mode) { if $0 == TalkMode.silent.rawValue { Speaker.shared.stop() } }
    }
}

/// What you talked about before this launch.
private struct EarlierTalks: View {
    @State private var talks: [History.Talk] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if talks.isEmpty {
                Text("Your conversation and actions appear here.\nHold Right ⌥ to command, Right ⌘ to dictate.")
                    .font(.system(size: 11, design: .rounded)).multilineTextAlignment(.center)
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 28)
            } else {
                HStack {
                    Text("Earlier").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                    Spacer()
                    Button("See all & delete") { HistoryWindow.open() }.buttonStyle(.link).font(.system(size: 11))
                }
                ForEach(talks) { TalkRow(talk: $0) }
            }
        }
        .padding(12)
        .onAppear { talks = Array(History.talks().filter { $0.ask != nil }.suffix(15).reversed()) }
    }
}
