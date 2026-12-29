import AppKit
import CryptoKit
import CoreGraphics
import Foundation

enum ComputerUseProtocolTests {
    static func run() {
        testScaling()
        testHistory()
        testActionParsing()
        testResponseParsing()
        testRequestShape()
        testRetryPolicy()
        testSystemActions()
        testSpokenText()
        testFastCommands()
        testQuestions()
        testGuard()
        testWindowRestore()
        testRepeatGuard()
        testScreenTour()
        testDiagramLibrary()
        testTalkModes()
        testCameraRequest()
        testDialogChoice()
        testUsage()
        testSafetyRules()
        testReviewFixes()
        testLaunchFixes()
        testLocalVoice()
        testSteering()
        testPrivacyMask()
        testSettingsFile()
        testGuardWatchdog()
        testTutorial()
        testAgenda()
        testVoice()
        testListeningWake()
        testBargeIn()
        testKnownBugs()
        testAppNames()
        testWellbeing()
        testDayAhead()
        testHUD()
        testConnectionNotice()
        testMisfires()
        testOfflineVoice()
        testLogAndChat()
        testCameraFlow()
        testQuitMyself()
        testTimer()
        testFromTheLog()
        testDailyCompaction()
        testUnfinishedTask()
        testWhatsAppActions()
        testWhatsAppAndEmail()
        testMailAndMessages()
        testMessageRequest()
        testModeWordings()
        testSystemCommands()
        testDiagram()
        testMemory()
        testProviders()
        testRemoteScreen()
        testRemoteButtons()
        testStreaming()
        testTTS()
        testGaze()
        let big = Data("POST /voice HTTP/1.1\r\nContent-Length: 20000\r\n\r\n".utf8) + Data(count: 20000)
        guard case .ready(let voice) = RemoteRequest.parse(big) else { fatalError("voice upload rejected") }
        TestSupport.expectEqual(voice.audio.count, 20000)
        TestSupport.expectEqual(RemoteRequest.parse(Data("POST /command HTTP/1.1\r\nContent-Length: 20000\r\n\r\n".utf8)), .invalid)
        TestSupport.expectEqual(RemoteName.host(""), "openclick.local")
        TestSupport.expectEqual(RemoteName.host(" My Mac.local"), "my-mac.local")
        TestSupport.expectEqual(RemoteName.host("a\nDNS:evil.com"), "a-dns-evil-com.local")
        testPointer()
        testClickCommand()
        testSpeedUps()
        testLocalCommands()
        testWindowPlan()
        testTrending()
        testRepeat()
        testPhoneRemote()
        testDictation()
        testSpokenSum()
        testSpeechPause()
        testEyeTracking()
        testActivityText()
        testCloudSpeech()
    }

    private static func testScaling() {
        let size = ScreenScaling.imageSize(for: CGSize(width: 2560, height: 1440))
        TestSupport.expectEqual(size, CGSize(width: 1024, height: 576))
        let small = ScreenScaling.imageSize(for: CGSize(width: 800, height: 600))
        TestSupport.expectEqual(small, CGSize(width: 800, height: 600))

        let scaling = ScreenScaling(
            pointSize: CGSize(width: 2560, height: 1440),
            imageSize: CGSize(width: 1280, height: 720)
        )
        TestSupport.expectEqual(scaling.screenPoint(fromImage: CGPoint(x: 100, y: 50)), CGPoint(x: 200, y: 100))
        TestSupport.expectEqual(
            scaling.screenPoint(fromImage: CGPoint(x: 5000, y: -5)),
            CGPoint(x: 2559, y: 0)
        )
    }

    private static func testActionParsing() {
        do {
            let click = try ComputerActionParser.parse(["action": "left_click", "coordinate": [10, 20]])
            TestSupport.expectEqual(click, .leftClick(CGPoint(x: 10, y: 20)))

            let bare = try ComputerActionParser.parse(["action": "left_click"])
            TestSupport.expectEqual(bare, .leftClick(nil))

            let typed = try ComputerActionParser.parse(["action": "type", "text": "hello"])
            TestSupport.expectEqual(typed, .type("hello"))

            let scroll = try ComputerActionParser.parse([
                "action": "scroll", "coordinate": [1, 2], "scroll_direction": "down", "scroll_amount": 500,
            ])
            TestSupport.expectEqual(scroll, .scroll(at: CGPoint(x: 1, y: 2), direction: .down, amount: 50))

            let drag = try ComputerActionParser.parse([
                "action": "left_click_drag", "start_coordinate": [0, 0], "coordinate": [5, 5],
            ])
            TestSupport.expectEqual(drag, .drag(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 5, y: 5)))
        } catch {
            TestSupport.expect(false, "Valid actions must parse: \(error)")
        }

        TestSupport.expect(throwsError { _ = try ComputerActionParser.parse([:]) }, "Missing action must throw")
        TestSupport.expect(
            throwsError { _ = try ComputerActionParser.parse(["action": "mouse_move"]) },
            "mouse_move without coordinate must throw"
        )
        TestSupport.expect(
            throwsError { _ = try ComputerActionParser.parse(["action": "format_disk"]) },
            "Unknown action must throw"
        )
    }

    private static func testResponseParsing() {
        let json = """
        {"stop_reason":"tool_use","content":[
          {"type":"text","text":"Clicking."},
          {"type":"tool_use","id":"toolu_1","name":"computer",
           "input":{"action":"left_click","coordinate":[3,4]}}
        ]}
        """
        do {
            let turn = try ComputerUseProtocol.parseResponse(Data(json.utf8))
            TestSupport.expectEqual(turn.text, "Clicking.")
            TestSupport.expectEqual(turn.toolUses.count, 1)
            TestSupport.expectEqual(turn.toolUses[0].id, "toolu_1")
            TestSupport.expectEqual(turn.stopReason, "tool_use")
            let input = ComputerUseProtocol.decodeInput(turn.toolUses[0].inputJSON)
            TestSupport.expectEqual(input["action"] as? String, "left_click")
        } catch {
            TestSupport.expect(false, "Valid response must parse: \(error)")
        }

        let apiError = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        do {
            _ = try ComputerUseProtocol.parseResponse(Data(apiError.utf8))
            TestSupport.expect(false, "API error must throw")
        } catch let error as ComputerUseProtocolError {
            TestSupport.expectEqual(error, .api(message: "invalid x-api-key"))
        } catch {
            TestSupport.expect(false, "Unexpected error type: \(error)")
        }
    }

    private static func testRequestShape() {
        do {
            let body = try ComputerUseProtocol.requestBody(
                model: "m",
                messages: [ComputerUseProtocol.userTextMessage("hi")]
            )
            let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let tools = object?["tools"] as? [[String: Any]]
            TestSupport.expectEqual(tools?.first?["type"] as? String, ComputerUseConfig.toolType)
            TestSupport.expect(tools?.first?["name"] == nil, "the toolset takes no name or display size")
            TestSupport.expectEqual((object?["thinking"] as? [String: String])?["type"], "disabled")
            TestSupport.expectEqual(object?["model"] as? String, "m")
        } catch {
            TestSupport.expect(false, "Request body must encode: \(error)")
        }
    }

    private static func testRetryPolicy() {
        TestSupport.expect(RetryPolicy.isRetryable(status: 429), "429 must be retried")
        TestSupport.expect(RetryPolicy.isRetryable(status: 529), "529 (overloaded) must be retried")
        TestSupport.expect(!RetryPolicy.isRetryable(status: 400), "400 must not be retried")
        TestSupport.expect(!RetryPolicy.isRetryable(status: 401), "401 must not be retried")
        TestSupport.expect(RetryPolicy.isRetryable(URLError(.timedOut)), "timeouts must be retried")
        TestSupport.expect(!RetryPolicy.isRetryable(URLError(.cancelled)), "cancellation must not be retried")
        TestSupport.expectEqual(RetryPolicy.delay(attempt: 0, retryAfter: nil), 0.75)
        TestSupport.expectEqual(RetryPolicy.delay(attempt: 1, retryAfter: nil), 1.5)
        TestSupport.expectEqual(RetryPolicy.delay(attempt: 9, retryAfter: nil), 12)
        TestSupport.expectEqual(RetryPolicy.delay(attempt: 0, retryAfter: 5), 5)
        TestSupport.expectEqual(RetryPolicy.delay(attempt: 0, retryAfter: 999), 30)
    }

    private static func testSystemActions() {
        do {
            let open = try SystemActionParser.parse(name: "open_app", input: ["name": " Notes "])
            let quit = try SystemActionParser.parse(name: "quit_app", input: ["name": "WhatsApp"])
            let list = try SystemActionParser.parse(name: "list_apps", input: [:])
            TestSupport.expectEqual(open, .openApp("Notes"))
            TestSupport.expectEqual(quit, .quitApp("WhatsApp"))
            TestSupport.expectEqual(list, .listApps)
            let bare = try SystemActionParser.parse(name: "open_url", input: ["url": "irctc.co.in", "app": "Safari"])
            TestSupport.expectEqual(bare, .openURL(URL(string: "https://irctc.co.in")!, app: "Safari"))
        } catch {
            TestSupport.expect(false, "System actions must parse: \(error)")
        }
        TestSupport.expect(
            throwsError { _ = try SystemActionParser.parse(name: "open_app", input: [:]) },
            "open_app without a name must throw")
        TestSupport.expect(
            throwsError { _ = try SystemActionParser.parse(name: "open_url", input: ["url": "file:///etc/passwd"]) },
            "non-http URLs must be rejected")
        TestSupport.expect(
            throwsError { _ = try SystemActionParser.parse(name: "open_url", input: ["url": "javascript:alert(1)"]) },
            "javascript: URLs must be rejected")
        TestSupport.expect(
            throwsError { _ = try SystemActionParser.parse(name: "rm_rf", input: [:]) },
            "unknown tools must throw")
        let names = SystemActionParser.toolDefinitions().compactMap { $0["name"] as? String }
        TestSupport.expectEqual(Set(names), SystemActionParser.toolNames)
    }


    private static func testSpokenText() {
        TestSupport.expectEqual(SpokenText.shorten("**Done!** Opened Notes. Then I wrote a list. Extra."), "Done! Opened Notes.")
        TestSupport.expectEqual(SpokenText.shorten("See https://example.com/x?y=1 now."), "See a link now.")
        TestSupport.expectEqual(SpokenText.shorten("   \n  "), "")
        TestSupport.expect(SpokenText.shorten(String(repeating: "word ", count: 100)).count <= 280, "must respect the limit")
    }

    private static func testTTS() {
        let c = TTSProvider.cartesia.request(text: "hi", voiceID: "v1", apiKey: " k ")
        TestSupport.expectEqual(c?.url?.host, "api.cartesia.ai")
        TestSupport.expectEqual(c?.value(forHTTPHeaderField: "X-API-Key"), "k")
        TestSupport.expect(String(decoding: c?.httpBody ?? Data(), as: UTF8.self).contains("sonic-3.6"), "a current model (sonic-2 is retired)")
        let e = TTSProvider.elevenlabs.request(text: "hi", voiceID: "abc123", apiKey: "k")
        TestSupport.expectEqual(e?.url?.path, "/v1/text-to-speech/abc123")
        TestSupport.expectEqual(e?.value(forHTTPHeaderField: "xi-api-key"), "k")
        TestSupport.expect(TTSProvider.elevenlabs.request(text: "hi", voiceID: "a/../b", apiKey: "k") == nil, "voice id must not alter the path")
        TestSupport.expect(TTSProvider.cartesia.request(text: "hi", voiceID: "v", apiKey: " ") == nil, "needs a key")
        let page = TTSProvider.cartesia.parseVoices(Data(#"{"data":[{"id":"a","name":"Ann","language":"en"}],"has_more":true}"#.utf8))
        TestSupport.expectEqual(page.voices, [CloudVoice(id: "a", name: "Ann · en", language: "en")])
        TestSupport.expect(page.hasMore, "more pages")
        let eleven = TTSProvider.elevenlabs.parseVoices(Data(#"{"voices":[{"voice_id":"b","name":"Bo"}]}"#.utf8))
        TestSupport.expectEqual(eleven.voices, [CloudVoice(id: "b", name: "Bo")])
    }

    private static func testCloudSpeech() {
        let wav = CloudSpeech.wav([0, 1, -1, 2], sampleRate: 16000)
        TestSupport.expectEqual(wav.count, 44 + 8)
        TestSupport.expectEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        let req = CloudSpeech.request(wav: wav, engine: .cartesia("te"), apiKey: "k")
        TestSupport.expectEqual(req?.url?.path, "/stt")
        TestSupport.expect(String(decoding: req?.httpBody ?? Data(), as: UTF8.self).contains("name=\"language\"\r\n\r\nte\r\n"), "language field")
        let auto = CloudSpeech.request(wav: wav, engine: .elevenLabs(nil), apiKey: "k")
        TestSupport.expect(!String(decoding: auto?.httpBody ?? Data(), as: UTF8.self).contains("language_code"), "auto-detects")
        TestSupport.expect(CloudSpeech.request(wav: wav, engine: .cartesia("te"), apiKey: " ") == nil, "needs a key")
        TestSupport.expectEqual(CloudSpeech.transcript(from: Data(#"{"text":" నోట్స్ "}"#.utf8)), "నోట్స్")
        TestSupport.expectEqual(CloudSpeech.detectedLanguage(from: Data(#"{"language_code":"hin"}"#.utf8)), "hi")
        TestSupport.expectEqual(CloudSpeech.normalize("eng"), "en")
        TestSupport.expectEqual(CloudSpeech.selected("en,hi,xx"), ["en", "hi"])
        TestSupport.expectEqual(CloudSpeech.selected(""), ["en"])
        TestSupport.expectEqual(CloudSpeech.selected("en,hi,te,fr"), ["en", "hi", "te"])
        if case .cartesia("hi") = CloudSpeech.engine(for: ["hi", "en"], hasElevenLabs: false, hasCartesia: true) {} else {
            TestSupport.expect(false, "Cartesia listens in the active language")
        }
        if case .onDevice = CloudSpeech.engine(for: ["en", "hi"], hasElevenLabs: false, hasCartesia: true) {} else {
            TestSupport.expect(false, "active English stays on the Mac")
        }
        TestSupport.expectEqual(CloudSpeech.activating("te", in: "en,hi,te"), "te,en,hi")
        TestSupport.expectEqual(CloudSpeech.switchRequest(in: "Hey click switch to Hindi", among: ["en", "hi"]), "hi")
        TestSupport.expect(CloudSpeech.switchRequest(in: "open Hindi news", among: ["en", "hi"]) == nil, "not a switch")
        TestSupport.expectEqual(CloudSpeech.voiceLanguage(for: "नोट्स ऐप खोल दिया है।", selected: ["en", "hi"]), "hi")
        TestSupport.expect(CloudSpeech.voiceLanguage(for: "I opened the Notes app for you.", selected: ["en", "hi"]) == nil, "English keeps the usual voice")
    }

    private static func testActivityText() {
        TestSupport.expectEqual(ActivityText.from(log: ["Task: x"]), "Thinking…")
        TestSupport.expectEqual(ActivityText.from(log: ["Step 1: click at (1, 2)"]), "Clicking…")
        TestSupport.expectEqual(ActivityText.from(log: ["Step 2: type \"secret\""]), "Typing…")
        TestSupport.expectEqual(ActivityText.from(log: ["Step 3: open Notes"]), "Opening Notes…")
    }

    private static func testEyeTracking() {
        TestSupport.expect(GazeCommand.parse("Open this.") == .open && GazeCommand.parse("click on that button please") == .click, "looked at")
        TestSupport.expect(GazeCommand.parse("open this in Chrome") == nil && GazeCommand.parse("open Notes") == nil
            && GazeCommand.parse("what is this") == nil, "for the AI, not the eyes")
        // A made-up head whose numbers move with the dot it looks at, plus one that never changes.
        func eyes(_ p: CGPoint, _ jitter: Double) -> [Double] { [p.x / 4000 + jitter, p.y / 3000 - jitter, (p.x - p.y) / 9000, 0.3] }
        var samples: [GazeModel.Sample] = []
        for x in [100.0, 700, 1300] { for y in [80.0, 450, 820] { for j in [-0.002, 0, 0.002] {
            samples.append((eyes(CGPoint(x: x, y: y), j), CGPoint(x: x, y: y))) } } }
        let model = GazeModel.learn(samples)!
        let guess = model.point(eyes(CGPoint(x: 400, y: 600), 0))!
        TestSupport.expect(hypot(guess.x - 400, guess.y - 600) < 60, "close to the spot looked at")
        TestSupport.expect(model.error > 0 && model.error < 120, "its own error is measured")
        TestSupport.expect(GazeModel.learn(Array(samples.prefix(9))) == nil, "too few dots")
        TestSupport.expect(model.point([1]) == nil, "numbers of another kind")
        TestSupport.expectEqual(GazeModel.median([CGPoint(x: 1, y: 1), CGPoint(x: 900, y: 900), CGPoint(x: 2, y: 2)]), CGPoint(x: 2, y: 2))
        let frames = [CGRect(x: 0, y: 0, width: 100, height: 40), CGRect(x: 300, y: 0, width: 100, height: 40), CGRect(x: 280, y: 0, width: 400, height: 400)]
        TestSupport.expectEqual(GazeModel.pick(CGPoint(x: 120, y: 20), from: frames, reach: 80), 0)
        TestSupport.expectEqual(GazeModel.pick(CGPoint(x: 350, y: 20), from: frames, reach: 80), 1)   // the smaller of two
        TestSupport.expect(GazeModel.pick(CGPoint(x: 190, y: 300), from: frames, reach: 60) == nil, "nothing near enough")
    }

    private static func testSpeechPause() {
        TestSupport.expectEqual(SpeechPause.beforeSending("open this"), 0.6)
        TestSupport.expectEqual(SpeechPause.beforeSending("open calculator"), 0.6)
        TestSupport.expectEqual(SpeechPause.beforeSending("Type google.com"), 0.8)
        TestSupport.expectEqual(SpeechPause.beforeSending("open calculator and"), 4.5)
        TestSupport.expectEqual(SpeechPause.beforeSending("multiply 25 by"), 4.5)
        TestSupport.expectEqual(SpeechPause.beforeSending("calculate 25 times 48"), 1.8)
        TestSupport.expectEqual(SpokenText.forUser("The user's words look like a mishearing, so I'll ask.\n\nDo you want the Fire TV remote?"), "Do you want the Fire TV remote?")
        TestSupport.expectEqual(SpokenText.forUser("Opened Notes."), "Opened Notes.")
        TestSupport.expectEqual(SpokenText.forUser("The user asked for Notes."), "The user asked for Notes.")
    }

    private static func testSpokenSum() {
        TestSupport.expectEqual(SpokenSum.steps(from: "Open calculator, then multiply 245 by 38, then add 1,200"),
                                [["245", "*", "38"], ["+", "1200"]])
        TestSupport.expectEqual(SpokenSum.steps(from: "calculate 25 times 4 plus 10 divided by two"),
                                [["25", "*", "4", "+", "10", "/", "2"]])
        TestSupport.expectEqual(SpokenSum.steps(from: "In the calculator app, add 5 and 7 and then subtract 2."),
                                [["5", "+", "7"], ["-", "2"]])
        TestSupport.expect(SpokenSum.steps(from: "open calculator") == nil, "no sum")
        TestSupport.expect(SpokenSum.steps(from: "open calculator and find the square root of 9") == nil, "model handles it")
        TestSupport.expect(SpokenSum.steps(from: "add 5 and 7 to my shopping list") == nil, "not a calculator request")
    }

    private static func testDictation() {
        // "OK type", then a long message with breaths, and words in it that sound like requests.
        for bare in ["OK type", "Type.", "please type", "okay, type this", "type the following"] { TestSupport.expect(DictationCommand.isBare(bare), bare) }
        TestSupport.expect(!DictationCommand.isBare("type that") && !DictationCommand.isBare("OK type dear Sam") && !DictationCommand.isBare("open Notes"), "has its words")
        let long = "the garden is watered every hour and I typed it all up yesterday, so remind me to open the gate and then we can type that list again"
        TestSupport.expectEqual(DictationCommand.text(from: "OK type " + long, previous: "x"), long)
        TestSupport.expectEqual(DictationCommand.text(from: "type this in my view was the best walk we have had all year long"), "this in my view was the best walk we have had all year long")
        TestSupport.expect(DictationCommand.begins("ok type hello") && !DictationCommand.begins("what type is it") && !DictationCommand.begins("open Notes and type hello"), "begins")
        TestSupport.expect(SpeechPause.beforeSending("OK type dear Sam") == 3 && SpeechPause.beforeSending("ok type " + long) == 3, "room for a breath")
        // The recogniser starts afresh after a breath.
        TestSupport.expect(Transcript.startedOver("so", after: "type dear Sam thank you"), "afresh")
        TestSupport.expect(Transcript.startedOver("", after: "type dear Sam thank you"), "ended with nothing")
        TestSupport.expect(Transcript.startedOver("see you", after: "type dear Sam") && Transcript.startedOver("on", after: "see you", typing: true), "even after a few words")
        TestSupport.expect(!Transcript.startedOver("opener", after: "open no") && !Transcript.startedOver("see you on", after: "see you", typing: true), "growing or corrected")
        TestSupport.expect(!Transcript.startedOver("type dear Sam thanks", after: "type dear Sam thank you"), "only rewritten")
        TestSupport.expectEqual(Transcript.joined("type dear Sam", "see you"), "type dear Sam see you")
        TestSupport.expectEqual(Transcript.joined("type dear Sam", ""), "type dear Sam")

        TestSupport.expectEqual(DictationCommand.text(from: "Type, Hello World. How are you?"), "Hello World. How are you?")
        TestSupport.expect(DictationCommand.text(from: "type") == nil, "nothing to type")
        TestSupport.expect(DictationCommand.text(from: "typescript docs") == nil, "whole word only")
        TestSupport.expect(DictationCommand.text(from: "open Notes and type hello") == nil, "multi-step goes to the model")
        TestSupport.expectEqual(DictationCommand.text(from: "Can you type hello there in this text box"), "hello there")
        TestSupport.expectEqual(DictationCommand.text(from: "Is the fan too loud type that message here in this text input button on Claude"), "Is the fan too loud")
        TestSupport.expectEqual(DictationCommand.text(from: "I asked you to type that message which I just dictated inside this chat", previous: "See you at five"), "See you at five")
        TestSupport.expectEqual(DictationCommand.text(from: "Please type it", previous: "See you at five"), "See you at five")
        TestSupport.expectEqual(DictationCommand.text(from: "type this is great"), "this is great")
        TestSupport.expect(DictationCommand.text(from: "What type of fan is it") == nil && DictationCommand.text(from: "what is my blood type") == nil, "a question, not typing")
        TestSupport.expectEqual(DictationCommand.text(from: "What type of fan is it type that here"), "What type of fan is it")
        TestSupport.expectEqual(DictationCommand.text(from: "I like this type of music"), "I like this type of music")
    }

    private static func testPhoneRemote() {
        func parse(_ s: String) -> RemoteRequest.Outcome { RemoteRequest.parse(Data(s.utf8)) }
        TestSupport.expectEqual(parse("POST /command HTTP/1.1\r\nX-Token: abc\r\nContent-Length: 8\r\n\r\nopen tab"),
                                .ready(RemoteRequest(method: "POST", path: "/command", token: "abc", body: "open tab")))
        TestSupport.expectEqual(parse("POST /command HTTP/1.1\r\nContent-Length: 8\r\n\r\nop"), .incomplete)
        TestSupport.expectEqual(parse("GET / HTTP/1.1\r\nContent-Length: 999999\r\n\r\n"), .invalid)
        TestSupport.expectEqual(RemoteRequest.parse(Data([0x16, 0x03, 0x01])), .invalid)   // an HTTPS hello
        TestSupport.expect(RemoteRequest.matches("abc", "abc") && !RemoteRequest.matches("abd", "abc"), "token")
        TestSupport.expect(!RemoteRequest.matches("", ""), "an empty secret never matches")
        for ip in ["192.168.1.5", "10.0.0.2", "172.20.1.1", "fe80::1%en0", "::ffff:192.168.0.9"] {
            TestSupport.expect(RemoteRequest.isLocalAddress(ip), "local: \(ip)")
        }
        for ip in ["8.8.8.8", "172.32.0.1", "2001:db8::1"] {
            TestSupport.expect(!RemoteRequest.isLocalAddress(ip), "not local: \(ip)")
        }
    }

    private static func testRepeat() {
        for yes in ["Can you please repeat again", "Repeat that.", "say that again", "What did you say?"] {
            TestSupport.expect(RepeatRequest.matches(yes), "repeat: \(yes)")
        }
        for no in ["repeat the last step in Notes", "open a new tab again"] {
            TestSupport.expect(!RepeatRequest.matches(no), "not repeat: \(no)")
        }
    }

    private static func testTrending() {
        for yes in ["Immediately switch to the trending topics of the world", "show me trending", "go to trending on Twitter"] {
            TestSupport.expect(TrendingCommand.matches(yes), "trending: \(yes)")
        }
        TestSupport.expect(!TrendingCommand.matches("write a post about trending topics"), "model handles it")
        TestSupport.expect(TrendingCommand.isOnX("Google Chrome: Home / X"), "on X")
        TestSupport.expectEqual(TrendingCommand.destination("go to notifications", onX: true), "https://x.com/notifications")
        TestSupport.expectEqual(TrendingCommand.destination("open Twitter bookmarks", onX: false), "https://x.com/i/bookmarks")
        TestSupport.expect(TrendingCommand.destination("open messages", onX: false) == nil, "could mean the Messages app")
        TestSupport.expect(!TrendingCommand.isOnX("Google Chrome: New Tab"), "not on X")
    }

    private static func testWindowPlan() {
        typealias S = WindowPlan.Step
        TestSupport.expectEqual(
            WindowPlan.parse("Stack a window on top right, open irctc.co.in on bottom left and google.com on bottom right tab."),
            [S(target: .newWindow, slot: .topRight),
             S(target: .url(URL(string: "https://irctc.co.in")!), slot: .bottomLeft),
             S(target: .url(URL(string: "https://google.com")!), slot: .bottomRight)])
        TestSupport.expectEqual(WindowPlan.parse("open this folder on a tab and stack it on right of the screen"),
                                [S(target: .current, slot: .right)])
        TestSupport.expectEqual(WindowPlan.parse("open my downloads folder"), [S(target: .folder("downloads"), slot: nil)])
        TestSupport.expectEqual(WindowPlan.parse("maximize this window"), [S(target: .current, slot: .full)])
        for no in ["open google.com", "delete my account on the right", "move the file to the left",
                   "open notes on the left and delete everything", "scroll to the top"] {
            TestSupport.expect(WindowPlan.parse(no) == nil, "not a window command: \(no)")
        }
        let area = CGRect(x: 0, y: 25, width: 1000, height: 800)
        TestSupport.expectEqual(WindowPlan.Slot.bottomRight.frame(in: area), CGRect(x: 500, y: 425, width: 500, height: 400))
        TestSupport.expectEqual(WindowPlan.Slot.left.frame(in: area), CGRect(x: 0, y: 25, width: 500, height: 800))
    }

    private static func testLocalCommands() {
        TestSupport.expectEqual(LocalCommand.parse("What can you do for me?"), .help)
        TestSupport.expectEqual(LocalCommand.parse("What time is it?"), .time)
        for said in ["Click what's the time now", "What's the time right now?", "tell me the current time"] {
            TestSupport.expect(LocalCommand.parse(said) == .time, "time: \(said)")
        }
        for said in ["What's the day today?", "what's today's date", "what day is it now"] {
            TestSupport.expect(LocalCommand.parse(said) == .date, "date: \(said)")
        }
        for said in ["what's the day or time now", "What is the date and time?", "what day and time is it"] {
            TestSupport.expect(LocalCommand.parse(said) == .dateAndTime, "both: \(said)")
        }
        TestSupport.expect(LocalCommand.parse("what's the time in London") == nil, "another city goes to the model")
        TestSupport.expectEqual(LocalCommand.parse("how much battery is left"), .battery)
        TestSupport.expectEqual(LocalCommand.parse("set volume to 40"), .volume(script: "set volume output volume 40", reply: "Volume 40."))
        TestSupport.expect(LocalCommand.parse("what can you do about this error") == nil, "model handles it")
        TestSupport.expectEqual(FastCommandParser.parse("reopen closed tab"), .keys("cmd+shift+t", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("lock the screen"), .keys("ctrl+cmd+q", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("open incognito window"), .keys("cmd+shift+n", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("scroll to the top"), .keys("cmd+up", times: 1))
    }

    private static func testSpeedUps() {
        TestSupport.expectEqual(FastCommandParser.parseSequence("Hey, I want you to fire up Safari quickly"),
                                FastCommandParser.parseSequence("open Safari"))
        TestSupport.expect(Phrasing.isInterrupt(heard: "okay stop", speaking: "Here is the answer."), "interrupt")
        TestSupport.expect(!Phrasing.isInterrupt(heard: "say stop", speaking: "Say stop listening."), "own words")
        let scaling = ScreenScaling(pointSize: CGSize(width: 2000, height: 1000), imageSize: CGSize(width: 1000, height: 500))
        TestSupport.expectEqual(ControlLine.make(role: "AXButton", name: "Send", center: CGPoint(x: 200, y: 100), scaling: scaling),
                                "button \"Send\" (100,50)")
        TestSupport.expect(ControlLine.make(role: "AXButton", name: "Off", center: CGPoint(x: -5, y: 1), scaling: scaling) == nil, "off screen")
    }

    private static func testClickCommand() {
        TestSupport.expectEqual(ClickCommand.target("Please click on the Reply button"), "reply")
        for no in ["click send", "click delete account", "click OK", "click reply and type hello"] {
            TestSupport.expect(ClickCommand.target(no) == nil, "left to Claude: \(no)")
        }
        TestSupport.expectEqual(ClickCommand.pick("reply", from: ["Reply all", "Reply"]), 1)
        TestSupport.expect(ClickCommand.pick("rep", from: ["Reply all", "Reply"]) == nil, "ambiguous")
        TestSupport.expect(ClickCommand.pick("inbox", from: ["Delete inbox"]) == nil, "risky label")
    }

    private static func testPointer() {
        TestSupport.expectEqual(PointerCommand.parse("m 12 -4"), .move(12, -4))
        TestSupport.expectEqual(PointerCommand.parse("s 999"), .scroll(20))
        TestSupport.expectEqual(PointerCommand.parse("r"), .rightClick)
        for bad in ["", "m 1", "m a 2", "c 3", "rm -rf"] {
            TestSupport.expect(PointerCommand.parse(bad) == nil, "rejected: \(bad)")
        }
    }

    private static func testGaze() {
        TestSupport.expectEqual(MascotGaze.direction(from: .zero, to: CGPoint(x: 1000, y: 0)), CGPoint(x: 1, y: 0))
        TestSupport.expectEqual(MascotGaze.direction(from: .zero, to: CGPoint(x: 0, y: -110)), CGPoint(x: 0, y: -0.5))
    }

    private static func testFastCommands() {
        func web(_ s: String) -> URL { URL(string: s)! }
        TestSupport.expectEqual(FastCommandParser.parse("Open a new tab."), .keys("cmd+t", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("please open new window"), .keys("cmd+n", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("close this tab"), .keys("cmd+w", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("open 3 new tabs"), .keys("cmd+t", times: 3))
        TestSupport.expectEqual(FastCommandParser.parse("Open three new tabs please"), .keys("cmd+t", times: 3))
        TestSupport.expectEqual(FastCommandParser.parse("close 2 tabs"), .keys("cmd+w", times: 2))
        TestSupport.expectEqual(FastCommandParser.parse("Press enter."), .keys("Return", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("open tab"), .keys("cmd+t", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("open a window"), .keys("cmd+n", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("scroll down"), .keys("pagedown", times: 1))
        TestSupport.expectEqual(FastCommandParser.parse("go back"), .keys("cmd+[", times: 1))
        TestSupport.expect(FastCommandParser.parse("scroll down to the pricing table") == nil, "model handles it")
        TestSupport.expectEqual(FastCommandParser.parseSequence("open chrome and open a new tab"),
                                [.system(.openApp("chrome")), .keys("cmd+t", times: 1)])
        TestSupport.expect(FastCommandParser.parseSequence("open notes and write a shopping list") == nil, "mixed goes to the model")
        TestSupport.expectEqual(FastCommandParser.parseSequence("search for salt and pepper")?.count, 1)
        TestSupport.expectEqual(FastCommandParser.parse("Open Notes app"), .system(.openApp("notes")))
        TestSupport.expectEqual(FastCommandParser.parse("can you quit WhatsApp"), .system(.quitApp("whatsapp")))
        TestSupport.expectEqual(FastCommandParser.parse("open irctc.co.in"), .system(.openURL(web("https://irctc.co.in"), app: nil)))
        TestSupport.expectEqual(FastCommandParser.parse("open wp24x7 dot com"), .system(.openURL(web("https://wp24x7.com"), app: nil)))
        TestSupport.expectEqual(FastCommandParser.parse("open google.com in safari"), .system(.openURL(web("https://google.com"), app: "safari")))
        TestSupport.expectEqual(FastCommandParser.parse("search for blue shoes"),
                                .system(.openURL(web("https://www.google.com/search?q=blue%20shoes"), app: nil)))
        TestSupport.expect(FastCommandParser.parse("how are you") == nil, "chat must go to the model")
        TestSupport.expect(FastCommandParser.parse("click the bookmark and copy the hero text") == nil, "complex tasks go to the model")
        TestSupport.expect(FastCommandParser.site(for: "youtube") != nil, "known site shortcut")
        func tabs(_ sites: [String], _ app: String?) -> [FastCommand] { sites.map { .system(.openURL(web("https://" + $0), app: app)) } }
        let three = ["google.com", "facebook.com", "x.com"]
        TestSupport.expectEqual(FastCommandParser.parseSequence("Open Google Chrome with three tabs on one for google.com onewith facebook.com and onewithx.com"), tabs(three, "google chrome"))
        TestSupport.expectEqual(FastCommandParser.parseSequence("Hey Click, open google.com, facebook.com and x.com."), tabs(three, nil))
        TestSupport.expectEqual(FastCommandParser.parseSequence("open youtube and gmail in safari"), tabs(["youtube.com", "mail.google.com"], "safari"))
        TestSupport.expectEqual(FastCommandParser.parseSequence("Add open new three new tabs one with google.com one with facebook.com onewithx.com"), tabs(three, nil))
        TestSupport.expectEqual(FastCommandParser.splitGlued("It was not one withx.com I said another onewithx.com"), "It was not one with x.com I said another one with x.com")
        TestSupport.expectEqual(FastCommandParser.splitGlued("open three tabs, onewithx.com andoneforgoogle.com"), "open three tabs, one with x.com and one for google.com")
        for whole in ["open oneforall.com in a new tab", "Open three tabs, one with forbes.com"] { TestSupport.expectEqual(FastCommandParser.splitGlued(whole), whole) }
        TestSupport.expect(FastCommandParser.severalSites("add google.com and x.com to my list") == nil, "adding is not opening")
        TestSupport.expectEqual(FastCommandParser.url(for: "corner shop dot com"), web("https://cornershop.com"))
        // More than opening them: for the AI, and never one long address.
        for more in ["open google.com and facebook.com and log in to both", "open google.com with my work account", "open the email from facebook.com about x.com"] {
            let made = FastCommandParser.parseSequence(more) ?? []
            TestSupport.expect(!made.contains { if case .system(.openURL) = $0 { return true } else { return false } }, "not a list of sites: \(more)")
        }
        TestSupport.expect(FastCommandParser.url(for: "google.com and facebook.com") == nil, "a sentence is not an address")
    }

    private static func testQuestions() {
        for q in ["How are you?", "What is the capital of France", "who wrote Hamlet", "tell me a joke", "Explain recursion", "Is it going to rain"] {
            TestSupport.expect(QuestionHeuristic.isQuestion(q), "should be a question: \(q)")
        }
        for c in ["open Notes", "click the bookmark and copy the hero text", "what is on my screen", "scroll down", "type hello", ""] {
            TestSupport.expect(!QuestionHeuristic.isQuestion(c), "should NOT be a question: \(c)")
        }
        // Everyday errands need the web, not chat, and no shortcut may claim them.
        for errand in ["What is the best Indian restaurant in Springfield?", "Which is the best biryani place near me", "Give me directions to the railway station",
                       "Recommend a good hotel in Goa under 5000", "Is there a pharmacy open near me", "What are the cheapest flights to Delhi tomorrow", "What about restaurants?",
                       "Find me the best Indian restaurant in Springfield as per the overall rating on Google Map and show me the map directions to it",
                       "Book me a room for 2 adults at a 3 star hotel in Springfield for 29th December, under 3000 rupees per day budget",
                       "Go to a Wikipedia page and click on links until you reach the Elon Musk page"] {
            TestSupport.expect(!QuestionHeuristic.isQuestion(errand), "needs the web: \(errand)")
            TestSupport.expect(Agenda.parse(errand) == nil && LocalCommand.parse(errand) == nil && FastCommandParser.parseSequence(errand) == nil
                && InstantPlan.parse(errand) == nil && WindowPlan.parse(errand) == nil && ClickCommand.target(errand) == nil
                && !Tutorial.matches(errand) && !ScreenTour.matches(errand) && !DiagramRequest.matches(errand) && !MailRequest.matches(errand), "claimed by a shortcut: \(errand)")
        }
        for chat in ["Who invented the train?", "Tell me a joke about food", "Why is the sky blue"] { TestSupport.expect(QuestionHeuristic.isQuestion(chat), "chat: \(chat)") }
        let christmas = Date(timeIntervalSince1970: 1_798_200_000)
        TestSupport.expect(ComputerUseProtocol.systemPrompt(now: christmas).contains(christmas.formatted(date: .complete, time: .omitted)), "knows the date")

        // A hotel in one city, then a restaurant: the same city.
        func talk(_ ask: String, _ reply: String, _ ago: TimeInterval) -> FollowUp.Talk { .init(ask: ask, reply: reply, at: christmas.addingTimeInterval(-ago)) }
        let trip = [talk("too old", "Done.", 4000), talk("hotels in Springfield", "Shall I book it?", 1200), talk("open notes", "Done.", 60)]
        let note = FollowUp.note(trip, now: christmas)
        TestSupport.expect(note.contains("hotels in Springfield") && note.contains("open notes") && !note.contains("too old") && note.contains("leaves out the city"), "keeps the city")
        TestSupport.expectEqual(FollowUp.note([], now: christmas), "")
        TestSupport.expect(!FollowUp.isAsking(trip.last, now: christmas) && !FollowUp.isAsking(trip[1], now: christmas)
            && FollowUp.isAsking(talk("book it", "Shall I go ahead?", 30), now: christmas), "a yes only answers a fresh question")
        TestSupport.expect(QuestionHeuristic.systemPrompt().contains("voice assistant") && QuestionHeuristic.systemPrompt().contains("3D"), "chat prompt")
        for prompt in [QuestionHeuristic.systemPrompt(), ComputerUseProtocol.systemPrompt()] {
            TestSupport.expect(prompt.contains("developed by A. Niraj Kumar"), "identity")
        }
        TestSupport.expect((try? QuestionHeuristic.requestBody(model: "m", messages: [])) != nil, "chat body encodes")
    }

    private static func testStreaming() {
        var reply = StreamAssembler()
        let lines = [
            #"data: {"type":"message_start","message":{"role":"assistant","content":[],"stop_reason":null}}"#,
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}"#,
            "event: content_block_start",
            #"data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t1","name":"left_click","input":{},"toolset_name":"computer"}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"coordinate\":"}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"[3,4]}"}}"#,
        ]
        var events: [StreamAssembler.Event] = []
        for line in lines { if let e = try? reply.feed(line) { events.append(e) } }
        TestSupport.expectEqual(events, [.toolStarted])
        TestSupport.expect(throwsError { _ = try reply.message() }, "an unfinished reply is not used")
        let ready = try? reply.feed(#"data: {"type":"content_block_stop","index":1}"#)
        _ = try? reply.feed(#"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#)
        _ = try? reply.feed(#"data: {"type":"message_stop"}"#)
        guard case .toolReady(let tool)? = ready ?? nil, let data = try? reply.message(),
              let turn = try? ComputerUseProtocol.parseResponse(data) else {
            return TestSupport.expect(false, "stream should assemble")
        }
        TestSupport.expectEqual(turn.toolUses, [tool])
        TestSupport.expectEqual(turn.stopReason, "tool_use")
        TestSupport.expectEqual(turn.assistantContent.first?["signature"] as? String, "sig")

        var cut = StreamAssembler()
        _ = try? cut.feed(#"data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"type","input":{}}}"#)
        _ = try? cut.feed(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"text\":\"ab"}}"#)
        let half = (try? cut.feed(#"data: {"type":"content_block_stop","index":0}"#)) ?? nil
        TestSupport.expect(half == nil, "a cut-off input never becomes an action")
        TestSupport.expect(throwsError { _ = try cut.feed(#"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#) }, "nothing may follow it")
        var broken = cut
        _ = try? broken.feed(#"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#)
        _ = try? broken.feed(#"data: {"type":"message_stop"}"#)
        TestSupport.expect(throwsError { _ = try broken.message() }, "cut-off input is refused")
        // At the length limit the rest of the reply is good, and the model is asked to go on.
        _ = try? cut.feed(#"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#)
        _ = try? cut.feed(#"data: {"type":"message_stop"}"#)
        let limited = (try? cut.message()).flatMap { try? ComputerUseProtocol.parseResponse($0) }
        TestSupport.expect(limited?.toolUses.isEmpty == true && limited?.stopReason == "max_tokens" && limited?.assistantContent.count == 1, "length limit")

        var switched = StreamAssembler()
        for (i, block) in [#"{"type":"thinking","thinking":""}"#, #"{"type":"fallback"}"#, #"{"type":"text","text":"ok"}"#].enumerated() {
            _ = try? switched.feed("data: {\"type\":\"content_block_start\",\"index\":\(i),\"content_block\":\(block)}")
        }
        _ = try? switched.feed(#"data: {"type":"message_stop"}"#)
        let kept = (try? switched.message()).flatMap { try? ComputerUseProtocol.parseResponse($0) }
        TestSupport.expectEqual(kept?.assistantContent.count, 2)
    }

    private static func testRemoteButtons() {
        TestSupport.expectEqual(RemoteReply.stopped(task: true, listening: true), "Stopped the task. Your Mac stopped listening.")
        TestSupport.expectEqual(RemoteReply.stopped(task: false, listening: false), "No task was running.")
        TestSupport.expect(RemoteReply.started(listening: false).contains("Hands-free is off"), "start without hands-free")
        for (words, combo) in [("zoom in", "cmd+="), ("zoom out", "cmd+-"), ("actual size", "cmd+0")] {
            TestSupport.expectEqual(FastCommandParser.parse(words), .keys(combo, times: 1))
        }
    }

    private static func testRemoteScreen() {
        TestSupport.expect(RemoteScreen.refusal(enabled: false, secure: true) != nil, "off by default stays off")
        TestSupport.expect(RemoteScreen.refusal(enabled: true, secure: false) != nil, "never over plain HTTP")
        TestSupport.expect(RemoteScreen.refusal(enabled: true, secure: true) == nil, "allowed")
    }

    private static func testProviders() {
        TestSupport.expectEqual(Set(AIProvider.allCases.map(\.keyAccount)).count, AIProvider.allCases.count)
        TestSupport.expect(AIProvider.allCases.allSatisfy { $0.endpoint.scheme == "https" || $0.endpoint.host == "127.0.0.1" }, "no plain HTTP off this Mac")

        TestSupport.expectEqual(AIProvider.customEndpoint("https://api.example.com/v1/")?.absoluteString, "https://api.example.com/v1/chat/completions")
        TestSupport.expect(AIProvider.customEndpoint("http://localhost:1234/v1") != nil, "a server on this Mac")
        for bad in ["http://api.example.com/v1", "ftp://x", "not a url", "https://key@host.example/v1"] {
            TestSupport.expect(AIProvider.customEndpoint(bad) == nil, "refused: \(bad)")
        }

        let shot = ComputerUseProtocol.userTextMessage("open it", imageBase64: "AAA")
        let asked: [String: Any] = ["role": "assistant", "content": [["type": "tool_use", "id": "t1", "name": "left_click", "input": ["coordinate": [1, 2]]]]]
        let result: [String: Any] = ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1",
            "content": [["type": "text", "text": "clicked"], ["type": "image", "source": ["type": "base64", "data": "BBB"]]]]]]
        guard let body = try? ComputerUseProtocol.requestBody(model: "m", messages: [shot, asked, result]),
              let sent = try? ChatCompletions.request(from: body, provider: .openai, model: "x"),
              let object = try? JSONSerialization.jsonObject(with: sent) as? [String: Any],
              let messages = object["messages"] as? [[String: Any]], let tools = object["tools"] as? [[String: Any]] else {
            return TestSupport.expect(false, "request should translate")
        }
        TestSupport.expectEqual(messages.compactMap { $0["role"] as? String }, ["system", "user", "assistant", "tool", "user"])
        let names = tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        TestSupport.expect(names.contains("left_click") && names.contains("open_app"), "computer and system tools")
        TestSupport.expect(object["stream"] == nil && object["thinking"] == nil, "no Claude-only fields")

        let reply = #"{"choices":[{"finish_reason":"tool_calls","message":{"tool_calls":[{"id":"c1","function":{"name":"type","arguments":"{\"text\":\"hi\"}"}}]}}]}"#
        let turn = (try? ChatCompletions.response(from: Data(reply.utf8))).flatMap { try? ComputerUseProtocol.parseResponse($0) }
        TestSupport.expectEqual(turn?.toolUses.first?.name, "type")
        TestSupport.expectEqual(turn?.toolUses.first?.isComputer, true)
        let cut = reply.replacingOccurrences(of: #"\"}"}"#, with: #""}"#)
        TestSupport.expect(throwsError { _ = try ChatCompletions.response(from: Data(cut.utf8)) }, "cut-off arguments are refused")
        let long = (try? ChatCompletions.response(from: Data(cut.replacingOccurrences(of: "tool_calls\",\"message", with: "length\",\"message").utf8)))
            .flatMap { try? ComputerUseProtocol.parseResponse($0) }
        TestSupport.expect(long?.toolUses.isEmpty == true && long?.stopReason == "max_tokens" && long?.assistantContent.count == 1, "length limit, other providers")
        let failed = try? ChatCompletions.response(from: Data(#"[{"error":{"message":"bad key"}}]"#.utf8))
        TestSupport.expect(failed.map { data in throwsError { _ = try ComputerUseProtocol.parseResponse(data) } } == true, "errors surface")
    }

    private static func testMemory() {
        TestSupport.expectEqual(MemoryCommand.parse("Remember that my editor is Zed."), .remember("my editor is Zed"))
        TestSupport.expectEqual(MemoryCommand.parse("forget that"), .forgetLast)
        TestSupport.expectEqual(MemoryCommand.parse("forget about Zed"), .forget("Zed"))
        TestSupport.expect(MemoryCommand.parse("open Notes") == nil && MemoryCommand.parse("remember") == nil, "not memory")

        var memory = Memory()
        _ = MemoryCommand.remember("my editor is Zed").apply(to: &memory)
        _ = MemoryCommand.remember("My editor is Zed").apply(to: &memory)
        TestSupport.expectEqual(memory.facts.count, 1)
        for i in 0...Memory.maxRecent { memory.record(task: "task \(i)", result: "ok") }
        TestSupport.expectEqual(memory.recent.count, Memory.maxRecent)
        TestSupport.expect(!memory.context(includeRecent: false).contains("task \(Memory.maxRecent)"), "recent stays out unless on")
        TestSupport.expect(memory.context(includeRecent: true).contains("task \(Memory.maxRecent)"), "recent when on")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/memory.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        memory.save(to: file)
        TestSupport.expectEqual(Memory.load(from: file), memory)
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int
        TestSupport.expectEqual(mode, 0o600)
        _ = MemoryCommand.forgetAll.apply(to: &memory)
        TestSupport.expectEqual(memory.context(includeRecent: true), "")
    }

    private static func testDiagram() {
        for yes in ["Explain a jet engine", "open the jet 3D model", "I want to see the jet 3D model", "Can you try to draw a T-Rex in 3-D?", "draw a 3D T rex", "show me a car in three D", "show me the human heart in 3D.", "explain this"] {
            TestSupport.expect(DiagramRequest.matches(yes), "should draw: \(yes)")
        }
        for no in ["open Notes", "open the 3D model viewer", "what is the capital of France", "draw a circle in Paint"] {
            TestSupport.expect(!DiagramRequest.matches(no), "should not draw: \(no)")
        }
        TestSupport.expect(DiagramRequest.needsScreen("explain this") && !DiagramRequest.needsScreen("explain a heart"), "screen only when pointed at")

        let shape = ##"{"shape":"box","size":[1,999],"position":[0,-999,0],"color":"#ff0000"}"##
        let parts = Array(repeating: "{\"name\":\"Wing\",\"details\":\"Lifts.\",\"shapes\":[\(shape),{\"shape\":\"script\"}]}", count: 30).joined(separator: ",")
        let diagram = Diagram.parse("Here you go: {\"title\":\"Jet\",\"parts\":[\(parts)]} enjoy")
        TestSupport.expectEqual(diagram?.parts.count, Diagram.maxParts)
        TestSupport.expectEqual(diagram?.parts.first?.details, "Lifts.")
        TestSupport.expectEqual(diagram?.parts.first?.shapes.count, 1)
        TestSupport.expectEqual(diagram?.parts.first?.shapes.first?.size, [1, 20, 1])
        TestSupport.expectEqual(diagram?.parts.first?.shapes.first?.position, [0, -20, 0])
        TestSupport.expect(Diagram.parse("no json") == nil && Diagram.parse(#"{"parts":[]}"#) == nil, "nothing to draw")
    }

    private static func testSystemCommands() {
        for (said, command) in [("Shut down", SystemCommand.power(.shutDown)), ("restart my Mac please", .power(.restart)),
                                ("Hey Click, log out", .power(.logOut)), ("put the computer to sleep", .power(.sleep)),
                                ("switch off Wi-Fi", .wifi(false)), ("turn wifi on", .wifi(true)), ("enable AirDrop", .airDrop),
                                ("turn on bluetooth", .bluetooth), ("confirm", .confirm), ("confirm shut down", .confirm),
                                ("Yes confirm", .confirm), ("Yes, confirm it.", .confirm), ("yeah do it", .confirm),
                                ("I confirm", .confirm), ("yes please shut down", .confirm), ("Confirmed", .confirm)] {
            TestSupport.expect(LocalCommand.parse(said) == .system(command), "system command: \(said)")
        }
        for said in ["yes", "shut down the server", "restart the video", "how do I turn off wifi on my phone", "confirm my booking"] {
            TestSupport.expect(LocalCommand.parse(said) == nil, "not a system command: \(said)")
        }
        for said in ["Yes", "yes.", "Confirm", "go ahead", "Yeah, go ahead", "do it", "okay shut down", "yes please", "Hey Click, proceed"] {
            TestSupport.expect(SystemCommand.answer(said) == true, "means yes: \(said)")
        }
        for said in ["no", "cancel", "No, don't", "never mind", "please don't", "wait"] {
            TestSupport.expect(SystemCommand.answer(said) == false, "means no: \(said)")
        }
        for said in ["open Notes", "what time is it", "yesterday's news"] {
            TestSupport.expect(SystemCommand.answer(said) == nil, "not an answer: \(said)")
        }
        TestSupport.expect(SystemCommand.Power.shutDown.needsConfirmation && !SystemCommand.Power.sleep.needsConfirmation, "confirm")
    }

    private static func testModeWordings() {
        for said in ["Switch to Normal Mode.", "switch the mode to normal", "can you switch back to normal mode for me",
                     "switch your mode to normal", "I want you to go to normal mode now", "set OpenClick to normal mode"] {
            TestSupport.expect(LocalCommand.parse(said) == .talk(.normal), "mode: \(said)")
        }
        for said in ["do you mean you can't switch the modes on open click app", "what is normal mode", "open the normal folder"] {
            TestSupport.expect(LocalCommand.parse(said) == nil, "not a switch: \(said)")
        }
    }

    private static func testMessageRequest() {
        for (said, to, app) in [("Send a message to Priya on WhatsApp.", "Priya", "WhatsApp"),
                                ("message the person on the screen on whatsapp", "the person on the screen", "whatsapp"),
                                ("can you send Sam a whatsapp message", "Sam", "WhatsApp"),
                                ("reply to him", "him", nil)] as [(String, String, String?)] {
            TestSupport.expect(MessageRequest.parse(said) == MessageRequest(to: to, app: app),
                               "message: \(said) \(String(describing: MessageRequest.parse(said)))")
        }
        for said in ["message Sam saying I'm late", "text Sam how is the app doing", "how is the app doing",
                     "send a message to Sam that I'm late", "open messages"] {
            TestSupport.expect(MessageRequest.parse(said) == nil, "has words or not a message: \(said)")
        }
        TestSupport.expect(!QuestionHeuristic.isQuestion("Can you message Sam how are you?"), "messaging isn't chat")
        let full = MessageRequest(to: "him", app: "WhatsApp").task(saying: "How is the app doing")
        TestSupport.expect(full.contains("on the screen") && full.hasSuffix("How is the app doing")
            && MessageRequest.parse(full) == nil && !QuestionHeuristic.isQuestion(full), "completed task")
    }

    private static func testMailAndMessages() {
        for said in ["search my mail for the invoice", "write an email to Sam about Friday", "type or prepare an email",
                     "email Sam that I'm late", "show me emails from Sam", "find the budget in my drive"] {
            TestSupport.expect(MailRequest.matches(said) && !QuestionHeuristic.isQuestion(said), "mail: \(said)")
        }
        TestSupport.expect(!MailRequest.matches("what is an email") && !MailRequest.matches("text Sam"), "not mail")
        TestSupport.expect(DirectMessage.parse("Text Sam saying I'm late") == DirectMessage(to: "Sam", words: "I'm late"), "text")
        TestSupport.expect(DirectMessage.parse("send a message to Sam Rao on iMessage saying hi") == DirectMessage(to: "Sam Rao", words: "hi"), "imessage")
        TestSupport.expect(DirectMessage.parse("message Sam saying hi") == nil && DirectMessage.parse("text him saying hi") == nil, "left to the screen")
        TestSupport.expect(MessageRequest.parse("text Sam")?.isDirect == true && MessageRequest.parse("send an iMessage to Sam")?.isDirect == true
            && MessageRequest.parse("message Sam on WhatsApp")?.isDirect == true && MessageRequest.parse("message Sam")?.isDirect == false, "route")
        let sam = ContactChoice(name: "Sam Rao", nickname: "", address: "1"), samantha = ContactChoice(name: "Samantha Lee", nickname: "", address: "2")
        TestSupport.expect(ContactChoice.matching("sam", in: [sam, samantha]) == [sam] && ContactChoice.matching("lee", in: [samantha]) == [samantha], "contact")
        TestSupport.expect(ContactChoice.draftURL(address: "+1 (555) 0100", words: "a&b c")?.absoluteString == "sms:+15550100&body=a%26b%20c", "draft link")
        TestSupport.expect(SafetyRules.isConsequential(key: "cmd+shift+d", app: "Mail") && !SafetyRules.isConsequential(key: "cmd+shift+d", app: "Safari"), "mail send")
        let mail = try? SystemActionParser.parse(name: "open_url", input: ["url": "mailto:a@example.com?subject=Hi&body=Yo"])
        TestSupport.expect(mail != nil && (try? SystemActionParser.parse(name: "open_url", input: ["url": "mailto:a@example.com?attach=/etc/passwd"])) == nil, "mailto")
    }

    private static func testWhatsAppAndEmail() {
        let expected = DirectMessage(to: "Murali", words: "i m coming soon. on the way", isWhatsApp: true)
        for said in ["Send Murali on whatsapp a message saying i m coming soon. on the way",
                     "send a message to Murali on WhatsApp saying i m coming soon. on the way",
                     "send a whatsapp message to Murali saying i m coming soon. on the way",
                     "WhatsApp Murali saying i m coming soon. on the way",
                     "send a message on what's app to Murali saying i m coming soon. on the way"] {
            TestSupport.expect(DirectMessage.parse(said) == expected, "whatsapp: \(said) \(String(describing: DirectMessage.parse(said)))")
        }
        for said in ["Message Murali on WhatsApp, i m coming soon. on the way", "message Murali on what's up and say i m coming soon. on the way",
                     "Message Murali on Whats app, and the message i m coming soon. on the way",
                     "send a message to Murali on WhatsApp. i m coming soon. on the way",
                     "send Murali a message on WhatsApp i m coming soon. on the way",
                     "I want you to message Murali on WhatsApp saying i m coming soon. on the way"] {
            TestSupport.expect(DirectMessage.parse(said) == expected, "loose: \(said) \(String(describing: DirectMessage.parse(said)))")
        }
        TestSupport.expect(DirectMessage.parse("message Murali on WhatsApp") == nil && DirectMessage.parse("message Murali on WhatsApp please") == nil, "no words")
        TestSupport.expect(DirectMessage.heard("what's up with you") == "what's up with you", "greeting kept")
        TestSupport.expect(DirectMessage.parse("send Sam a text saying hi") == DirectMessage(to: "Sam", words: "hi"), "send a text")
        TestSupport.expect(ContactChoice.whatsAppURL(address: "+91 98 0000", words: "on my way")?.absoluteString
            == "whatsapp://send?phone=91980000&text=on%20my%20way" && ContactChoice.whatsAppURL(address: "98000", words: "x") == nil, "link")
        let a = ContactChoice(name: "Murali Rao", nickname: "", address: "1111"), b = ContactChoice(name: "Murali Das", nickname: "", address: "2222")
        TestSupport.expect(ContactChoice.pick("the second one", from: [a, b]) == b && ContactChoice.pick("Murali Rao", from: [a, b]) == a
            && ContactChoice.pick("rao", from: [a, b]) == a && ContactChoice.pick("Murali", from: [a, b]) == nil, "pick")

        let settings = EmailSettings(provider: .gmail, accounts: EmailSettings.accounts(from: "home = a@example.com\nWork = b@example.com\nnot an address"))
        TestSupport.expect(settings.accounts.map(\.name) == ["home", "work"], "accounts")
        TestSupport.expect(settings.openRequest("open my email")?.account?.address == "a@example.com"
            && settings.openRequest("Open my work email.")?.account?.address == "b@example.com", "open")
        TestSupport.expect(settings.openRequest("open my email from Sam") == nil, "more than opening")
        TestSupport.expect(EmailSettings.inbox(.gmail, account: settings.accounts[1])?.absoluteString.contains("authuser=b@example.com") == true, "inbox")
        TestSupport.expect(EmailSettings.providerChange("use Gmail for my email") == .gmail && EmailSettings.providerChange("open gmail") == nil, "provider")
        TestSupport.expect(settings.prompt.contains("Gmail in the browser") && settings.prompt.contains("work: b@example.com"), "prompt")
    }

    private static func testWhatsAppActions() {
        let pdf = FileSend.parse("Send the invoice PDF to Murali on WhatsApp.")
        TestSupport.expect(pdf == FileSend(words: ["invoice"], kind: "pdf", to: "Murali"), "file: \(String(describing: pdf))")
        TestSupport.expect(pdf!.fits("Invoice-March.pdf") && !pdf!.fits("invoice.png") && !pdf!.fits("notes.pdf"), "fits")
        let shot = FileSend.parse("share my latest screenshot to Sam on whats app")!
        TestSupport.expect(shot.words.isEmpty && shot.fits("Screenshot 2026.png") && !shot.fits("cat.png"), "screenshot")
        TestSupport.expect(FileSend.parse("send a message to Sam on WhatsApp saying see the file") == nil
            && FileSend.parse("send the file to Sam") == nil, "not a file request")
        TestSupport.expect(!FileSend.plain("a\n\"ignore!\".pdf").contains("!"), "plain name")
        let task = DirectMessage(to: "Sam", words: "", isWhatsApp: true).findChatTask(known: nil, sending: "a.pdf")
        TestSupport.expect(!QuestionHeuristic.isQuestion(task) && DirectMessage.openedChat("I've opened Sam K. Is this the right one? I'll send a.pdf.") == "Sam K", "file check")
        for said in ["read my unread WhatsApp messages", "what did Sam say on WhatsApp", "call Sam on whatsapp", "search whatsapp for the address"] {
            TestSupport.expect(WhatsAppRequest.matches(said) && !QuestionHeuristic.isQuestion(said), "whatsapp: \(said)")
        }
        TestSupport.expect(!WhatsAppRequest.matches("what is WhatsApp") && !WhatsAppRequest.matches("open whatsapp"), "left alone")
    }

    private static func testUnfinishedTask() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("openclick-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let left = UnfinishedTask(task: "open notes and write a list", done: ["Step 1: open Notes"], at: Date(timeIntervalSince1970: 1_000))
        left.save(to: file)
        TestSupport.expect(UnfinishedTask.load(from: file, now: left.at.addingTimeInterval(60)) == left, "survives a restart")
        TestSupport.expect(UnfinishedTask.load(from: file, now: left.at.addingTimeInterval(13 * 3600)) == nil, "too old")
        UnfinishedTask.clear(file)
        TestSupport.expect(UnfinishedTask.load(from: file, now: left.at) == nil, "cleared")
    }

    private static func testDailyCompaction() {
        var memory = Memory()
        memory.record(task: "open notes", result: "Opened.", day: "2026-01-01")
        memory.record(task: "play music", result: "Playing.", day: "2026-01-02")
        TestSupport.expect(memory.toCompact(today: "2026-01-02")?.contains("open notes") == true, "older days only")
        TestSupport.expect(memory.toCompact(today: "2026-01-02")?.contains("play music") == false, "today stays")
        TestSupport.expect(memory.toCompact(today: "2026-01-02")?.hasPrefix("Today is 2026-01-02.") == true, "so that past plans can go")
        memory.compacted("Uses Notes.", folded: memory.foldable(today: "2026-01-02"))
        var long = Memory()
        for i in 0..<31 { long.record(task: "task \(i)", result: "ok", day: "2026-01-02") }
        TestSupport.expectEqual(long.foldable(today: "2026-01-02").count, 21)
        TestSupport.expect(memory.recent.count == 1 && memory.context(includeRecent: true).contains("Uses Notes.")
            && !memory.context(includeRecent: false).contains("Uses Notes."), "summarised")
        TestSupport.expect(memory.toCompact(today: "2026-01-02") == nil, "once a day")
    }

    private static func testFromTheLog() {
        TestSupport.expect(WakeWord.strip("Click resume") == "resume" && WakeWord.strip("Click can you guide me") == "can you guide me", "wake word")
        TestSupport.expect(WakeWord.strip("click Send") == "click Send" && WakeWord.strip("click the OK button") == "click the OK button", "real clicks")
        TestSupport.expect(ScreenTour.matches("Can you mark and show me") && ScreenTour.matches("show me by circling it")
            && !ScreenTour.matches("mark this email as read"), "mark and show")
        TestSupport.expect(Tutorial.matches("If I have to switch sessions how do I do that can you guide me"), "guide asked last")
    }

    private static func testTimer() {
        for (said, seconds) in [("Set a timer for 2 mins", 120), ("OK start a two minute timer", 120), ("set a timer for 1 minute 30 seconds", 90),
                                ("timer for half an hour", 1800), ("5 second timer", 5), ("set a timer", 0)] {
            TestSupport.expect(Agenda.parse(said) == .timer(seconds: TimeInterval(seconds)), "timer: \(said)")
        }
        TestSupport.expect(Agenda.parse("cancel the timer") == .cancelTimer && Agenda.parse("how do I set a timer in Clock") == nil, "timer control")
        TestSupport.expect(Agenda.clock(120) == "02:00.000" && Agenda.clock(3_661.5) == "1:01:01.500" && Agenda.clock(-1) == "00:00.000", "clock")
    }

    private static func testLocalVoice() {
        // Telugu and other languages it doesn't have go to the Mac's own voice.
        TestSupport.expectEqual(LocalVoice.language(for: "Your timer is done.", chosen: nil), "en")
        TestSupport.expectEqual(LocalVoice.language(for: "Café “Zoë” is open.", chosen: nil), "en")
        TestSupport.expectEqual(LocalVoice.language(for: "नमस्ते, आपकी बैठक पाँच बजे है।", chosen: nil), "hi")
        TestSupport.expectEqual(LocalVoice.language(for: "Hola", chosen: "es"), "es")
        TestSupport.expect(LocalVoice.language(for: "నమస్తే, మీ సమావేశం ఐదు గంటలకు ఉంది.", chosen: nil) == nil, "Telugu, not picked")
        TestSupport.expect(LocalVoice.language(for: "నమస్తే", chosen: "te") == nil, "Telugu, picked")

        TestSupport.expectEqual(LocalVoice.pieces("It is 3.5 km away. Shall I open Maps? Say yes."),
                                ["It is 3.5 km away.", "Shall I open Maps?", "Say yes."])
        TestSupport.expectEqual(LocalVoice.pieces("Hi. Your list is ready."), ["Hi. Your list is ready."])
        TestSupport.expectEqual(LocalVoice.pieces("आपकी बैठक पाँच बजे है। क्या मैं याद दिलाऊँ?").count, 2)
        TestSupport.expectEqual(LocalVoice.pieces("Done"), ["Done"])
        TestSupport.expectEqual(LocalVoice.pieces(" … !"), [])
        // Nothing is lost when a long sentence is cut, with or without spaces.
        for long in [String(repeating: "one two three, four ", count: 40), String(repeating: "あ", count: 500)] {
            let parts = LocalVoice.pieces(long)
            TestSupport.expect(parts.count > 1 && parts.allSatisfy { $0.count <= 200 }, "cut")
            TestSupport.expectEqual(parts.joined().filter { !$0.isWhitespace }, long.filter { !$0.isWhitespace })
        }

        for said in ["Take 200 mg twice a day.", "Those symptoms could be an infection.", "See a doctor about it."] {
            TestSupport.expect(LocalVoice.looksMedical(said), "medical: \(said)")
        }
        for said in ["Your timer is done.", "I opened the tablet settings.", "The meeting is at five."] {
            TestSupport.expect(!LocalVoice.looksMedical(said), "not medical: \(said)")
        }
    }

    /// What a full review before launch turned up.
    private static func testLaunchFixes() {
        // No app is named, so nothing is quit; least of all OpenClick, or WhatsApp for "app".
        for said in ["close this", "close this app", "close the app", "close it", "stop it", "stop this", "quit everything"] {
            TestSupport.expect(FastCommandParser.parseSequence(said) == nil, "for the model: \(said)")
        }
        TestSupport.expect(!SelfName.matches("this"), "this isn't me")
        let running = ["\u{200E}WhatsApp", "iTerm2", "Google Chrome", "Visual Studio Code", "Notes"]
        for (said, index) in [("whatsapp", 0), ("chrome", 2), ("visual studio", 3), ("Notes", 4)] {
            TestSupport.expectEqual(EarlyStart.pickToQuit(said, from: running), index)
        }
        for said in ["app", "it", "popup", "note"] { TestSupport.expect(EarlyStart.pickToQuit(said, from: running) == nil, "no guess: \(said)") }

        var memory = Memory()
        for fact in ["Lives in the city centre", "Meets Anita on Fridays", "Works with Ann"] { memory.remember(fact) }
        TestSupport.expectEqual(MemoryCommand.parse("Forget it."), .neverMind)
        _ = MemoryCommand.neverMind.apply(to: &memory)
        TestSupport.expectEqual(memory.facts.count, 3)
        _ = MemoryCommand.forget("ann").apply(to: &memory)
        TestSupport.expectEqual(memory.facts, ["Lives in the city centre", "Meets Anita on Fridays"])

        for task in ["Write a shopping list in Notes", "Convert this file to PDF", "Summarize this article", "Translate this paragraph", "What does this error mean?"] {
            TestSupport.expect(!QuestionHeuristic.isQuestion(task), "needs the screen: \(task)")
        }
        for chat in ["Write a poem about rain", "Translate good morning to French", "What does this mean: carpe diem", "Explain article 21"] {
            TestSupport.expect(QuestionHeuristic.isQuestion(chat), "still chat: \(chat)")
        }
        TestSupport.expect(QuestionHeuristic.systemPrompt().contains(QuestionHeuristic.handOver), "chat can hand over")

        for more in ["search for flights to Delhi and pick the cheapest", "search for shoes on Amazon", "search for budget in Finder", "google pasta recipes and then open the first one"] {
            TestSupport.expect(FastCommandParser.parseSequence(more) == nil, "more than a search: \(more)")
        }
        for search in ["search for salt and pepper", "search for trains to Pune", "google rock and roll", "search for cats on the moon"] {
            TestSupport.expectEqual(FastCommandParser.parseSequence(search)?.count, 1)
        }

        for (said, minutes) in [("set a timer for an hour and a half", 90.0), ("set a timer for 2 and a half minutes", 2.5), ("set a timer for one and a half hours", 90),
                                ("timer for a quarter of an hour", 15), ("set a timer for 1 hour and 15 minutes", 75)] {
            TestSupport.expect(Agenda.parse(said) == .timer(seconds: minutes * 60), "timer: \(said) \(String(describing: Agenda.parse(said)))")
        }
        let now = Date()
        for (said, title, minutes) in [("remind me in an hour and a half to call Sam", "call Sam", 90.0), ("remind me to call Sam in 2 hours 30 minutes", "call Sam", 150),
                                       ("remind me in half an hour to stretch", "stretch", 30), ("remind me to rest in twenty minutes", "rest", 20),
                                       ("remind me in 2 days to pay rent", "pay rent", 2880), ("remember to call Sam in 10 minutes", "call Sam", 10)] {
            TestSupport.expect(Agenda.parse(said, now: now) == .remind(title: title, when: now.addingTimeInterval(minutes * 60)),
                               "in: \(said) \(String(describing: Agenda.parse(said, now: now)))")
        }
        TestSupport.expect(Agenda.parse("remember to use dark mode") == nil, "something to know, not a reminder")
        for (said, title, hour) in [("remind me to take my pill every night at 9 pm", "take my pill", 21), ("remind me to take my pill every evening at 8", "take my pill", 20),
                                    ("remind me to take my pill every day at 8 in the evening", "take my pill", 20), ("remind me every morning at 7 to stretch", "stretch", 7),
                                    ("remind me to lock up every night", "lock up", 21), ("remind me to read daily at 6pm", "read", 18), ("remember to stretch every day at 7 am", "stretch", 7),
                                    ("remind me to check the oven every night at 12", "check the oven", 0)] {
            TestSupport.expect(Wellbeing.parse(said) == .weekly(title: title, schedule: .init(days: Set(1...7), hour: hour, minute: 0)),
                               "every: \(said) \(String(describing: Wellbeing.parse(said)))")
        }
        TestSupport.expect(Wellbeing.parse("remind me every Monday evening at 7 to call Sam") == .weekly(title: "call sam", schedule: .init(days: [2], hour: 19, minute: 0)), "one evening")

        func shown(_ message: String) -> String { ComputerUseProtocolError.api(message: message).localizedDescription }
        TestSupport.expectEqual(shown("The model example-1 was not found"), "The model example-1 was not found")
        TestSupport.expect(shown("Your credit balance is too low").contains("out of credit"), "no credit")
        TestSupport.expect(shown("invalid x-api-key").contains("Settings") && !shown("Incorrect API key provided: abc123").contains("abc123"), "bad key, never repeated")
        TestSupport.expect(ComputerActionParseError.missingArgument("coordinate").localizedDescription.contains("coordinate"), "the model can correct itself")

        func wakes(_ said: String) -> Bool { WakeWord.last(in: said) != nil }
        TestSupport.expect(wakes("hey click") && wakes("so hey click open notes") && wakes("they click hey click"), "called")
        TestSupport.expect(!wakes("when they click the checkout button") && !wakes("they click clicky"), "not called")
        let twice = "hey click hey click open notes"
        TestSupport.expectEqual(WakeWord.last(in: twice).map { String(twice[$0.upperBound...]) }, " open notes")

        let wait = [ToolUseRequest(id: "a", name: "wait", inputJSON: Data("{\"duration\":5}".utf8))]
        var patient = RepeatGuard()
        TestSupport.expect(!(0..<12).contains { _ in patient.isStuck(wait, screen: "same") } && patient.isStuck(wait, screen: "same"), "waits longer, not forever")

        let price = (role: "AXStaticText", names: ["₹2,999"])
        TestSupport.expectEqual(SafetyRules.clickLabel([price, ("AXGroup", []), ("AXButton", ["Pay ₹2,999"])]), "Pay ₹2,999")
        TestSupport.expectEqual(SafetyRules.clickLabel([price, ("AXGroup", ["Post"])]), "₹2,999")
        TestSupport.expectEqual(SafetyRules.clickLabel([("AXImage", []), ("AXButton", ["Next"])]), "Next")
        TestSupport.expectEqual(SafetyRules.clickLabel([]), "")
    }

    private static func testQuitMyself() {
        for said in ["yourself", "Open Click app", "the OpenClick application", "open click."] {
            TestSupport.expect(SelfName.matches(said), "me: \(said)")
        }
        TestSupport.expect(!SelfName.matches("WhatsApp") && !SelfName.matches("Click Up"), "other apps")
    }

    private static func testCameraFlow() {
        TestSupport.expect(CameraRequest.matches("Can you see me?") && CameraRequest.isOpeningOnly("Can you see me?"), "open and wait")
        TestSupport.expect(!CameraRequest.isOpeningOnly("what am I holding") && CameraRequest.isAboutView("what is this"), "asking takes a photo")
        TestSupport.expect(CameraRequest.wantsVideo("watch me and tell me what am I doing") && !CameraRequest.wantsVideo("what am I holding"), "video only for movement")
        TestSupport.expect(CameraRequest.isClose("close the camera") && CameraRequest.isClose("Stop watching me.") && !CameraRequest.isClose("close safari"), "close")
        TestSupport.expect(!CameraRequest.isAboutView("open notes") && !CameraRequest.isAboutView("remind me to stretch") && !CameraRequest.isAboutView("tell me a joke"), "other commands pass")
    }

    private static func testHistory() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: file) }
        AppLog.write("heard", "open notes", to: file, enabled: true)
        AppLog.write("said", "Done.", to: file, enabled: true)
        let dictated = file.appendingPathExtension("typed")
        AppLog.write("heard", "see you at five type that here", to: dictated, enabled: true)
        TestSupport.expect((try? String(contentsOf: dictated, encoding: .utf8))?.contains("see you") == false, "dictation not logged")
        try? FileManager.default.removeItem(at: dictated)
        AppLog.write("heard", "find a hotel", to: file, enabled: true)
        let talks = History.talks(from: file)
        TestSupport.expectEqual(talks.map(\.ask), ["open notes", "find a hotel"])
        TestSupport.expectEqual(talks[0].replies, ["Done."])
        History.delete([talks[0]], from: file)
        TestSupport.expectEqual(History.talks(from: file).map(\.ask), ["find a hotel"])
    }

    private static func testLogAndChat() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("openclick-test-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: file) }
        AppLog.write("heard", "off", to: file, enabled: false)
        TestSupport.expect(!FileManager.default.fileExists(atPath: file.path), "off means nothing written")
        AppLog.write("heard", "open notes", to: file, enabled: true)
        AppLog.write("heard", "my password is abc", to: file, enabled: true)
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        TestSupport.expect(text.contains("heard: open notes") && !text.contains("abc") && text.split(separator: "\n").count == 2, "log")
        TestSupport.expect(AppLog.clean("Step 2: type see you\nsoon") == "Step 2: type [typed words, not kept]", "typed step")
        TestSupport.expect(AppLog.clean("Opened mailto:a@example.com?body=secret%20words in Mail.") == "Opened mailto:a@example.com?… in Mail.", "draft link")
        TestSupport.expect(AppLog.clean("Type hello there").contains("not kept") && AppLog.clean("key sk-ant-abcdefghijklmnop").hasSuffix("[key]"), "redacted")

        let said = DirectMessage.parse("Send a Message to Murali on Whatsapp.. I have reached offline! Where are you?")
        TestSupport.expect(said == DirectMessage(to: "Murali", words: "I have reached offline! Where are you?", isWhatsApp: true), "as said: \(String(describing: said))")
        let task = said!.findChatTask(known: nil)
        TestSupport.expect(!QuestionHeuristic.isQuestion(task) && !task.contains("reached") && FastCommandParser.parseSequence(task) == nil
            && !ScreenTour.matches(task) && !DiagramRequest.matches(task) && !Tutorial.matches(task) && !CameraRequest.matches(task)
            && !MailRequest.matches(task), "goes to the agent, without the words")
        TestSupport.expect(DirectMessage.openedChat("I've opened Murali K. Is this the right one?") == "Murali K"
            && DirectMessage.openedChat("I couldn't find anyone.") == nil, "chat name")
        TestSupport.expect(DirectMessage.isYes("Yes, that's him.") && !DirectMessage.isYes("no") && !DirectMessage.isYes("yes but change it"), "yes")
    }

    private static func testOfflineVoice() {
        TestSupport.expect(OfflineVoice.fileName(provider: "cartesia", voice: "a/../b", line: "We're offline.") == "cartesia-ab-0.audio", "clip name")
        TestSupport.expect(OfflineVoice.fileName(provider: "cartesia", voice: "a", line: "Your message is ready.") == nil, "replies are never saved")
        TestSupport.expect(OfflineVoice.failure("The Internet connection appears to be offline.") == "Sorry, we're offline.", "offline failure")
    }

    private static func testMisfires() {
        TestSupport.expect(Wellbeing.parse("how long does it take to download an app") == nil, "not screen time")
        for said in ["show me my meeting notes", "read the events page", "what is a calendar"] {
            TestSupport.expect(Agenda.parse(said) == nil, "not my calendar: \(said)")
        }
        for said in ["show my meetings", "what meetings do I have", "do I have any appointments today"] {
            TestSupport.expect(Agenda.parse(said) != nil, "my calendar: \(said)")
        }
        TestSupport.expect(!Tutorial.matches("How do I cook rice?") && Tutorial.matches("guide me to cook rice"), "guides")
        TestSupport.expect(!Tutorial.isStalled(sinceStep: 30, misses: 1) && Tutorial.isStalled(sinceStep: 200, misses: 0)
            && Tutorial.isStalled(sinceStep: 5, misses: 3), "stalled")
        TestSupport.expect(SafetyRules.isConsequential(typing: "hi\n", app: "Slack"), "chat line break")
        TestSupport.expect(!SafetyRules.isConsequential(typing: "hi", app: "Slack")
            && !SafetyRules.isConsequential(typing: "a\nb", app: "TextEdit"), "harmless typing")
    }

    private static func testConnectionNotice() {
        var notice = ConnectionNotice()
        TestSupport.expect(!notice.isNews(online: true), "nothing to say at launch")
        TestSupport.expect(notice.isNews(online: false) && !notice.isNews(online: false), "offline once")
        TestSupport.expect(notice.isNews(online: true) && !notice.isNews(online: true) && !notice.isNews(online: true), "back once")
    }

    private static func testHUD() {
        // Its own window, never the one you are working in.
        for said in ["Click minimize yourself", "Hey Click, minimise yourself.", "can you hide your window please", "minimize OpenClick", "tuck yourself away", "minimize yourself to the menu bar"] {
            TestSupport.expectEqual(OwnWindowOrder.parse(said), .tuck)
        }
        for said in ["show yourself", "bring back your window", "restore Open Click"] { TestSupport.expectEqual(OwnWindowOrder.parse(said), .show) }
        for said in ["minimize", "minimize this window", "minimize Safari", "hide the bar", "minimize yourself and open Notes", "show me how to do it yourself"] {
            TestSupport.expect(OwnWindowOrder.parse(said) == nil, said)
        }

        // A thin line while it waits, so the tabs under it can be pressed.
        func fold(_ folded: Bool, _ waiting: Bool = true, on: Double? = nil, off: Double? = nil, shown: Double = 60) -> Bool {
            HUDFold.next(folded: folded, waiting: waiting, on: on, off: off, shown: shown)
        }
        TestSupport.expect(fold(false, off: 1) && fold(true, off: 9) && fold(true, on: 0.1), "stays folded when the pointer only passes")
        TestSupport.expect(!fold(true, on: 0.3) && !fold(false, on: 5) && !fold(false, off: 0.3), "open while you are on it")
        TestSupport.expect(!fold(false, off: 3, shown: 3), "readable when it first shows")
        TestSupport.expect(!fold(true, false, off: 9), "opens to listen, work or answer")

        // Below the menu bar, even while its icons are still sliding in from above.
        let room = CGRect(x: 0, y: 77, width: 1680, height: 943), card = CGSize(width: 478, height: 68)
        for icon in [1020.0, 1042, 1060] {
            TestSupport.expectEqual(HUDStyle.frame(card, under: CGPoint(x: 829, y: icon), in: room), CGRect(x: 590, y: 952, width: 478, height: 68))
        }
        TestSupport.expect(HUDStyle.frame(card, under: CGPoint(x: 1670, y: 1020), in: room).maxX == 1680, "kept on the screen")

        // Out of the way of a full-screen film, but not of a large window.
        let screen = CGRect(x: 0, y: 0, width: 1680, height: 1050)
        func fills(_ windows: [(CGRect, Int)]) -> Bool { FullScreen.fills(screen, windows.map { .init(rect: $0.0, layer: $0.1) }) }
        let menuBar = (CGRect(x: 0, y: 0, width: 1680, height: 30), 24), large = CGRect(x: 0, y: 30, width: 1680, height: 1020)
        TestSupport.expect(fills([(screen, 0)]) && fills([menuBar, (screen, 0)]), "full screen, and a player drawn over the menu bar")
        TestSupport.expect(fills([(large, 0)]), "below a camera notch")
        TestSupport.expect(!fills([menuBar, (large, 0)]), "as large as it goes, but not full screen")
        TestSupport.expect(!fills([menuBar, (screen, 20)]) && !fills([]), "the Dock's own layer")
        TestSupport.expect(!fills([(screen.offsetBy(dx: 1680, dy: 0), 0)]), "on the other screen")

        TestSupport.expectEqual(HUDStyle.from(nil), .aura)
        TestSupport.expectEqual(HUDStyle.from("orbit"), .orbit)
        // Hiding a part and bringing it back.
        let one = HUDPart.toggled(.next, in: ""), two = HUDPart.toggled(.hint, in: one)
        TestSupport.expectEqual(HUDPart.hidden(two), [.next, .hint])
        TestSupport.expectEqual(HUDPart.toggled(.next, in: two), "hint")
        TestSupport.expectEqual(HUDPart.hidden("nonsense,hint"), [.hint])

        // Told to stop listening: it says goodbye, and never flashes "Say Hey Click" on its way out.
        TestSupport.expectEqual(HUDContent(HUDContent.Input(quiet: true, micOpen: true)).line, HUDContent.goodbye)
        TestSupport.expectEqual(HUDContent(HUDContent.Input(quiet: true, micOpen: true, awake: true)).state, .listening)

        // The small one shows your words as they are heard.
        var now = HUDContent.Input()
        now.micOpen = true
        TestSupport.expectEqual(HUDContent(now).state, .idle)
        now.awake = true
        TestSupport.expectEqual(HUDContent(now).line, "Listening…")
        now.heard = "open my notes"
        TestSupport.expect(HUDContent(now).line == "“open my notes”" && HUDContent(now).showsEnd, "live words")
        // Working always offers Stop first, and Pause only when it can.
        now = HUDContent.Input(running: true, step: 3, activity: "Clicking…", ask: "open my notes")
        TestSupport.expect(HUDContent(now).stage == 2 && HUDContent(now).detail == "Step 3" && HUDContent(now).said == "open my notes", "working")
        TestSupport.expect(HUDContent(now).buttons.map(\.action) == [.stop, .window], "no pause")
        now.canPause = true
        TestSupport.expect(HUDContent(now).buttons.map(\.action) == [.stop, .pause], "pause")
        now.paused = true
        TestSupport.expect(HUDContent(now).state == .paused && HUDContent(now).buttons.map(\.action) == [.stop, .carryOn], "continue")
        now = HUDContent.Input(micOpen: true, reply: "Opened Notes.", result: .done)
        TestSupport.expect(HUDContent(now).line == "Opened Notes." && HUDContent(now).stage == 3, "done")
        now.result = .failed("No connection.")
        TestSupport.expectEqual(HUDContent(now).line, "No connection.")
        TestSupport.expect(HUDContent(HUDContent.Input()).buttons.first?.action == .start, "mic off")

        // The menu-bar icon: a click always ends with what you wanted to see.
        TestSupport.expectEqual(IconClick.move(visible: true, here: true, shrinking: false), .tuck)
        TestSupport.expectEqual(IconClick.move(visible: true, here: false, shrinking: false), .show)
        TestSupport.expectEqual(IconClick.move(visible: true, here: true, shrinking: true), .show)
        TestSupport.expectEqual(IconClick.move(visible: false, here: false, shrinking: false), .show)
    }

    private static func testDayAhead() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        func at(_ hour: Double) -> Date { midnight.addingTimeInterval(hour * 3600) }
        func clock(_ date: Date) -> String { "\(calendar.component(.hour, from: date)):00" }

        let day = DayAhead(items: [.init(title: "pay rent", time: at(17), kind: .reminder), .init(title: "Call with Sam", time: at(11), kind: .event),
                                   .init(title: "Holiday", time: nil, kind: .event), .init(title: "send invoice", time: at(-20), kind: .overdue)],
                           habits: ["rest your eyes", "drink water"])
        TestSupport.expectEqual(day.items.map(\.title), ["send invoice", "Holiday", "Call with Sam", "pay rent"])
        let script = day.script(greeting: DayAhead.greeting(at: at(9), name: "Alex", calendar: calendar), clock: clock)
        TestSupport.expectEqual(script.map(\.text), ["Good morning, Alex! There are 4 things for today.", "Still waiting from before: send invoice.",
            "All day: Holiday.", "At 11:00, Call with Sam.", "Remember, at 17:00: pay rent.",
            "I'll also nudge you to drink water and rest your eyes. Have a good day!"])
        TestSupport.expectEqual(script.map(\.row), [nil, 0, 1, 2, 3, nil])
        TestSupport.expectEqual(DayAhead(items: []).script(greeting: "Good evening", clock: clock).map(\.text),
                                ["Good evening! Nothing is planned for today.", "Have a good day!"])
        TestSupport.expect(DayAhead(items: []).script(greeting: "Hi", canRead: false, clock: clock)[0].text.contains("Let me see your calendar"), "doesn't claim an empty day")

        // Old things never push today's off the card.
        let full = DayAhead(items: (1...30).map { .init(title: "old \($0)", time: at(-Double($0)), kind: .overdue) }
            + (9...13).map { .init(title: "today \($0)", time: at(Double($0)), kind: .event) })
        TestSupport.expect(full.items.count == DayAhead.most && full.hidden == 27 && full.items.filter { $0.kind == .event }.count == 5, "room for today")

        let shown = DayAhead.day(at(9), calendar: calendar)
        TestSupport.expect(DayAhead.isTime(at(9), shown: nil, idle: 2, visible: true, calendar: calendar), "first use")
        TestSupport.expect(!DayAhead.isTime(at(9), shown: nil, idle: 2, visible: false, calendar: calendar), "locked or asleep")
        TestSupport.expect(!DayAhead.isTime(at(9), shown: nil, idle: 60, visible: true, calendar: calendar), "nobody there")
        TestSupport.expect(!DayAhead.isTime(at(14), shown: shown, idle: 2, visible: true, calendar: calendar), "once a day")
        TestSupport.expect(!DayAhead.isTime(at(25), shown: shown, idle: 2, visible: true, calendar: calendar), "past midnight is still today")
        TestSupport.expect(DayAhead.isTime(at(30), shown: shown, idle: 2, visible: true, calendar: calendar), "next morning")

        for said in ["What's my day like?", "show me my day ahead", "how does my day look today", "brief me", "tell me about my day"] {
            TestSupport.expect(DayAhead.isRequest(said), "day ahead: \(said)")
        }
        for said in ["show my calendar", "what day is it", "what's the day today", "play day by day", "show my reminders"] {
            TestSupport.expect(!DayAhead.isRequest(said), "not day ahead: \(said)")
        }
    }

    private static func testWellbeing() {
        TestSupport.expect(Wellbeing.parse("Remind me to drink water every 30 minutes.") == .every(title: "drink water", minutes: 30), "every")
        TestSupport.expect(Wellbeing.parse("remind me to stand up every hour") == .every(title: "stand up", minutes: 60), "hourly")
        TestSupport.expect(Wellbeing.parse("stop reminding me to drink water") == .stop(title: "drink water"), "stop one")
        TestSupport.expect(Wellbeing.parse("how long have I been on the computer today") == .screenTime, "time")
        TestSupport.expect(Wellbeing.parse("how many videos did I watch today") == .videos, "videos")
        TestSupport.expect(Wellbeing.parse("how much screen time today") == .screenTime, "screen time")
        for (said, title, days, hour, minute) in [
            ("remind me to call mom every Monday at 6 pm", "call mom", Set([2]), 18, 0),
            ("remind me every weekday at 9:30 to stand up", "stand up", Set([2, 3, 4, 5, 6]), 9, 30),
            ("remind me to water plants every Monday and Thursday at 7 a.m.", "water plants", Set([2, 5]), 7, 0),
            ("remind me on Saturdays at 10am to clean the desk", "clean the desk", Set([7]), 10, 0),
            ("remind me to sleep every day at 22:30", "sleep", Set(1...7), 22, 30)] {
            TestSupport.expect(Wellbeing.parse(said) == .weekly(title: title, schedule: .init(days: days, hour: hour, minute: minute)),
                               "weekly: \(said) \(String(describing: Wellbeing.parse(said)))")
        }
        TestSupport.expect(Wellbeing.parse("remind me to pay rent on Friday at 5pm") == nil, "one-off stays in reminders")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let monday = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86_400))
        let weekday = calendar.component(.weekday, from: monday)
        let six = Wellbeing.Schedule(days: [weekday], hour: 6, minute: 0)
        TestSupport.expect(six.isDue(monday.addingTimeInterval(6 * 3600 + 60), calendar: calendar), "due")
        TestSupport.expect(!six.isDue(monday.addingTimeInterval(7 * 3600), calendar: calendar), "too late")
        TestSupport.expect(Wellbeing.Schedule(stored: six.stored) == six, "stored")
        for said in ["remind me to call Sam at 5pm", "open the computer settings", "how do I check screen time"] {
            TestSupport.expect(Wellbeing.parse(said) == nil, "not wellbeing: \(said)")
        }
        for video in ["https://www.youtube.com/watch?v=abc", "https://youtube.com/shorts/xyz", "https://www.instagram.com/reels/C1/",
                      "https://www.tiktok.com/@a/video/123", "https://www.netflix.com/watch/8"] {
            TestSupport.expect(Wellbeing.videoID(URL(string: video)!) != nil, "video: \(video)")
        }
        for page in ["https://www.youtube.com/", "https://www.youtube.com/results?search_query=a", "https://www.instagram.com/",
                     "https://evil-youtube.com/watch?v=abc"] {
            TestSupport.expect(Wellbeing.videoID(URL(string: page)!) == nil, "not a video: \(page)")
        }
        // Nudges count working time, from when the laptop was opened.
        let nudges = ["rest your eyes": 20, "drink water": 45]
        var waited: [String: Int] = [:]
        func work(_ minutes: Int) -> [String] {
            (0..<minutes * 6).flatMap { _ in Wellbeing.due(nudges, waited: &waited, tick: 10, idle: 5, gap: 10) }
        }
        TestSupport.expectEqual(work(19), [])
        TestSupport.expectEqual(Wellbeing.due(nudges, waited: &waited, tick: 10, idle: 5, gap: 8 * 3600), [])   // slept
        TestSupport.expectEqual(work(19), [])
        TestSupport.expectEqual(work(1), ["rest your eyes"])
        TestSupport.expectEqual(work(19), [])
        TestSupport.expectEqual(Wellbeing.due(nudges, waited: &waited, tick: 10, idle: 301, gap: 10), [])   // a short break
        TestSupport.expectEqual(work(5), [])
        TestSupport.expectEqual(work(1), ["drink water"])   // 45 minutes, breaks left out
        TestSupport.expectEqual(work(14), ["rest your eyes"])
        TestSupport.expectEqual(Wellbeing.due(nudges, waited: &waited, tick: 10, idle: 1800, gap: 10), [])   // a long one
        TestSupport.expect(waited["drink water"] == nil, "starts again")
        _ = Wellbeing.due([:], waited: &waited, tick: 10, idle: 5, gap: 10)
        TestSupport.expect(waited.isEmpty, "switched off")

        var day = Wellbeing.Day()
        TestSupport.expect(day.watched("a") && !day.watched("a") && day.videos.count == 1, "counted once")
        TestSupport.expect(!Wellbeing.warns(count: 5, limit: 5) && Wellbeing.warns(count: 6, limit: 5)
            && !Wellbeing.warns(count: 7, limit: 5) && Wellbeing.warns(count: 11, limit: 5), "warnings")
    }

    /// "Hey Click" was turned away on 0.4 s of the owner's own voice (score 0.21, 0.30 needed).
    private static func testKnownBugs() {
        // Guard: cancelling Touch ID yourself is not an intruder, but it can't be used to stay quiet.
        TestSupport.expect(!UnlockFailure.isAlarming(cancelled: true, ownerInView: false, sinceLastCancel: .infinity), "first cancel")
        TestSupport.expect(UnlockFailure.isAlarming(cancelled: true, ownerInView: false, sinceLastCancel: 60), "a stranger cancelling again")
        TestSupport.expect(!UnlockFailure.isAlarming(cancelled: true, ownerInView: true, sinceLastCancel: 60), "you cancelling again")
        TestSupport.expect(UnlockFailure.isAlarming(cancelled: false, ownerInView: true, sinceLastCancel: .infinity), "wrong password")

        // Visitor photos go after three days; nothing else in the folder is touched.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, days) in [("guard-old.jpg", 4.0), ("guard-new.jpg", 1), ("holiday.jpg", 40)] {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data(),
                                           attributes: [.creationDate: Date().addingTimeInterval(-days * 86_400)])
        }
        GuardPhotos.clearOld(in: folder)
        TestSupport.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted(), ["guard-new.jpg", "holiday.jpg"])

        // A timer goes by the clock, and says so when it ended during sleep.
        let now = Date(), timer = CountdownTimer(end: now, length: "10 minutes")
        TestSupport.expect(timer.message(now: now.addingTimeInterval(-1)) == nil, "still running")
        TestSupport.expectEqual(timer.message(now: now.addingTimeInterval(1)), "Time's up! Your 10 minutes timer is done.")
        TestSupport.expect(timer.message(now: now.addingTimeInterval(3600))?.hasPrefix("Your 10 minutes timer ended at ") == true, "ended while asleep")
        TestSupport.expectEqual(timer.message(now: now.addingTimeInterval(100_000)), "")

        // Right-hand keys, also with the left one held.
        TestSupport.expectEqual(HoldKey.isDown(key: HoldKey.option, flags: 0x08_0040), true)
        TestSupport.expectEqual(HoldKey.isDown(key: HoldKey.option, flags: 0x08_0020), false)
        TestSupport.expectEqual(HoldKey.isDown(key: HoldKey.option, flags: 0), false)
        TestSupport.expectEqual(HoldKey.isDown(key: HoldKey.command, flags: 0x10_0000), true)
        TestSupport.expect(HoldKey.isDown(key: 58, flags: 0x08_0020) == nil, "left Option is not for talking")

        // Shift-click and Cmd-click.
        func held(_ action: String, _ text: String?) -> [String]? {
            try? ComputerActionParser.modifiers(["action": action].merging(text.map { ["text": $0] } ?? [:]) { a, _ in a })
        }
        TestSupport.expectEqual(held("left_click", "Shift"), ["shift"])
        TestSupport.expectEqual(held("scroll", "ctrl+super"), ["ctrl", "super"])
        TestSupport.expectEqual(held("left_click", nil), [])
        TestSupport.expectEqual(held("type", "shift"), [])
        TestSupport.expect(held("left_click", "banana") == nil, "an unknown key is refused, not dropped")

        // "Okay" answers a question.
        TestSupport.expect(FollowUp.agrees("Okay.") && FollowUp.agrees("Alright") && !FollowUp.agrees("hmm") && !FollowUp.agrees("no"), "agreeing")

        // "Open Music" is the app; the folder has to be named.
        TestSupport.expect(WindowPlan.parse("open music") == nil, "the Music app")
        TestSupport.expectEqual(WindowPlan.parse("open my music folder"), [.init(target: .folder("music"), slot: nil)])
        TestSupport.expectEqual(WindowPlan.parse("open downloads"), [.init(target: .folder("downloads"), slot: nil)])
        TestSupport.expectEqual(FastCommandParser.parseSequence("open music"), [.system(.openApp("music"))])

        // Your clipboard comes back after two quick pastes, but never over something copied since.
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("mine", forType: .string)
        var seen: [String?] = []
        for text in ["first", "second"] { try? ClipboardPaste.with(text: text, on: board) { ClipboardPaste.restore(); seen.append(board.string(forType: .string)) } }
        TestSupport.expectEqual(seen, ["first", "second"])
        TestSupport.expectEqual(board.string(forType: .string), "second")   // still there for a slow app
        ClipboardPaste.restore()
        TestSupport.expectEqual(board.string(forType: .string), "mine")
        try? ClipboardPaste.with(text: "third", on: board) {}
        board.clearContents()
        board.setString("copied since", forType: .string)
        ClipboardPaste.restore()
        TestSupport.expectEqual(board.string(forType: .string), "copied since")
    }

    private static func testBargeIn() {
        let reply = "You have two meetings today. The first is with Priyanka Raghunathan at 3:30 PM, and then a call about the garden budget."
        func cut(_ heard: String, talking: Bool = true) -> BargeIn.Cut? { BargeIn.cut(heard: heard, over: reply, talking: talking) }
        // Its own voice, whole, partial, misheard, or with the numbers written out.
        for echo in ["you have", "You have two meetings today the first is with", "you have two meetings today the first is with Prianca Ragu Nathan at 330 PM",
                     "first is with pre anchor at three thirty pm and then a call about the garden budget", "the garden budge it", ""] {
            TestSupport.expect(cut(echo) == nil, "own voice: \(echo)")
        }
        TestSupport.expect(cut("you have two meetings today move the dentist to Friday") == .listen, "over the reply")
        TestSupport.expect(cut("what is the weather like") == .listen, "over headphones, or before it starts")
        TestSupport.expect(cut("what is the weather like", talking: false) == nil, "a film, when you aren't talking to it")
        TestSupport.expect(cut("you have two yes") == nil, "one word is too little")
        TestSupport.expect(cut("you have two meetings hey click", talking: false) == .listen, "Hey Click always")
        TestSupport.expect(BargeIn.cut(heard: "say hey click to begin", over: "Say Hey Click to begin.", talking: true) == nil, "said by itself")
        TestSupport.expect(cut("you have two meetings stop", talking: false) == .stop && cut("two meetings today hold on") == .stop, "just be quiet")

        TestSupport.expectEqual(BargeIn.yours("You have two meetings today move the dentist to Friday", over: reply), "move the dentist to Friday")
        TestSupport.expectEqual(BargeIn.yours("you have two hey click open the calendar", over: reply), "open the calendar")
        TestSupport.expectEqual(BargeIn.yours("you have hey click two meetings today", over: reply), "")
        TestSupport.expect(BargeIn.yours("you have two meetings", over: reply) == nil, "nothing of yours")
    }

    private static func testAppNames() {
        let question = AppMatch.question("garden punch", closest: "GardenBench")
        TestSupport.expect(question.hasSuffix("Did you mean Garden Bench?"), "asked as it is said")
        TestSupport.expectEqual(AppMatch.accepted("Yes.", after: question), "open Garden Bench")
        TestSupport.expect(AppMatch.accepted("no", after: question) == nil && AppMatch.accepted("yes", after: "Shall I send it?") == nil, "only a yes, only to that question")
        let apps = ["Phone", "Notes", "LampPost", "Google Chrome", "GardenBench", "Motion"]
        func find(_ said: String) -> AppMatch.Found? { AppMatch.find(said, in: apps) }
        for said in ["lamp post", "Lamppost", "lamp-post", "LampPost.app", "my recently developed lamp post app", "the lamp post application"] {
            TestSupport.expectEqual(find(said), .sure(2))
        }
        TestSupport.expectEqual(find("garden bunch"), .sure(4))
        TestSupport.expectEqual(find("garden bunches BNCH"), .sure(4))   // misheard, then spelled out
        TestSupport.expectEqual(find("garden branch"), .maybe(4))
        TestSupport.expectEqual(find("chrome"), .sure(3))
        for said in ["notion", "google chrome canary", "phone garden", "last pdf file", "my app"] { TestSupport.expect(find(said) == nil, "no guess: \(said)") }
        TestSupport.expectEqual(AppMatch.find("tree purchase prch", in: ["Tree", "TreePerch"]), .sure(1))
        TestSupport.expectEqual(AppMatch.find("tree purchase", in: ["Tree", "TreePerch"]), .maybe(1))
        TestSupport.expect(AppMatch.find("tree purchase prch", in: ["Tree", "Notes"]) == nil, "never plain Tree")
        TestSupport.expectEqual(EarlyStart.pickToQuit("lamp post", from: apps), 2)
        TestSupport.expectEqual(FastCommandParser.parseSequence("open my recently developed Lamp Post app"), [.system(.openApp("lamp post"))])
        TestSupport.expectEqual(AppMatch.spoken("LampPost"), "Lamp Post")

        for path in ["/Users/sam/Projects/lamp/build/LampPost.app", "/Users/sam/Applications/LampPost.app"] { TestSupport.expect(AppMatch.isSensible(path), path) }
        for path in ["/Users/sam/.Trash/LampPost.app", "/Users/sam/Library/Developer/Xcode/DerivedData/x/LampPost.app", "/Applications/LampPost.app/Contents/Helper.app",
                     "/Users/sam/Downloads/LampPost.app", "/Users/sam/p/build/Debug-iphonesimulator/LampPost.app", "/Volumes/Backup/LampPost.app"] {
            TestSupport.expect(!AppMatch.isSensible(path), path)
        }
    }

    private static func testListeningWake() {
        let heyClick = VoiceMatch.rate * 4 / 10
        TestSupport.expect(VoiceMatch.wakeVerdict(score: 0.21, limit: 0.42, speechCount: heyClick) == .you, "a brief Hey Click wakes it")
        TestSupport.expect(VoiceMatch.wakeVerdict(score: 0.21, limit: 0.42, speechCount: VoiceMatch.brief) == .someoneElse, "another voice in longer speech doesn't")
        TestSupport.expect(VoiceMatch.wakeVerdict(score: 0.31, limit: 0.42, speechCount: VoiceMatch.rate * 3) == .you, "the owner in longer speech does")
        // Waking does nothing by itself: the command after it is still held to the full line.
        TestSupport.expect(VoiceMatch.verdict(score: 0.21, limit: 0.42) == .someoneElse, "a stranger's command is still refused")
        for said in ["hey click", "ok so hey click open notes", "hey clique", "hi click"] { TestSupport.expect(WakeWord.last(in: said) != nil, said) }
        TestSupport.expect(WakeWord.last(in: "when they click") == nil, "not a call")
    }

    private static func testVoice() {
        TestSupport.expectEqual(Correction.task(from: "No, I meant Priya", previous: "message Sam"), "message Sam\nCorrection, I meant: Priya")
        TestSupport.expect(Correction.task(from: "no I mean it", previous: nil) == nil && Correction.task(from: "what I meant was fine", previous: "x") == nil, "not a correction")
        TestSupport.expect(VoiceMatch.verdict(score: 0.7, limit: 0.6) == .you && VoiceMatch.verdict(score: 0.56, limit: 0.6) == .unsure
            && VoiceMatch.verdict(score: 0.49, limit: 0.6) == .someoneElse, "a relative's voice is not yours")
        let loud = (0..<16_000).map { Float(sin(Double($0) * 0.2)) * 0.3 }, quiet = [Float](repeating: 0, count: 32_000)
        let last = VoiceMatch.utterance(loud + loud + quiet + loud + quiet)
        TestSupport.expect(abs(last.count - 16_000) < 1_000, "only the last thing said")
        TestSupport.expect(VoiceMatch.utterance(quiet).isEmpty, "silence")
        // The command is judged together with the "Hey Click" before it, even after a two-second think.
        let thought = [Float](repeating: 0, count: 32_000)
        TestSupport.expect(abs(VoiceMatch.utterance(loud + thought + loud, pause: 4).count - 32_000) < 2_000, "wake phrase and command together")
        TestSupport.expect(abs(VoiceMatch.utterance(loud + thought + loud).count - 16_000) < 1_000, "the command alone by default")
        // A cough well before your words doesn't turn them into silence.
        let cough = [Float](repeating: 0.9, count: 1_600), gentle = (0..<16_000).map { Float(sin(Double($0) * 0.2)) * 0.05 }
        TestSupport.expect(abs(VoiceMatch.utterance(cough + [Float](repeating: 0, count: 96_000) + gentle).count - 16_000) < 1_000, "quiet voice after a cough")
        TestSupport.expect(VoiceMatch.wakes(score: 0.31, limit: 0.42) && !VoiceMatch.wakes(score: 0.2, limit: 0.42), "waking is lenient, not open")
        // "Hey Click": two bursts of 0.09 s with a soft 0.15 s between them count as one phrase.
        let burst = [Float](repeating: 0.3, count: 1440), soft = [Float](repeating: 0.01, count: 2400)
        TestSupport.expect(abs(VoiceMatch.utterance(quiet + burst + soft + burst + quiet).count - (1440 * 2 + 2400)) <= 960, "one phrase, gap included")
        TestSupport.expect(VoiceMatch.resample([Float](repeating: 0.5, count: 48_000), from: 48_000).count == 16_000, "resample")
        TestSupport.expect(VoiceMatch.similarity([1, 0], [1, 0]) > 0.99 && VoiceMatch.similarity([1, 0], [0, 1]) < 0.01, "similarity")
        // Unit vectors at chosen angles stand in for voiceprints.
        func at(_ degrees: Float) -> [Float] { [cos(degrees * .pi / 180), sin(degrees * .pi / 180)] }
        let profile = VoiceMatch.Profile([at(0), at(20), at(40), at(90), at(100), at(110)])
        let long = profile.judge(at(20), speechCount: 64_000)
        TestSupport.expect(long.score > long.limit && long.limit == 0.42, "a sentence against your sentences")
        // Real scores of the owner on a bad morning: every one must get through, and a stranger's usual score must not.
        for score in [0.60, 0.52, 0.46] as [Float] { TestSupport.expect(VoiceMatch.verdict(score: score, limit: long.limit) == .you, "the owner gets in") }
        TestSupport.expect(VoiceMatch.verdict(score: 0.2, limit: long.limit) == .someoneElse, "a stranger doesn't")
        let short = profile.judge(at(105), speechCount: 12_000)
        TestSupport.expect(short.score > 0.99 && short.limit == 0.42, "a short phrase against your short readings")
        TestSupport.expect(profile.judge(at(200), speechCount: 12_000).score < 0.3, "someone else's short phrase")
        TestSupport.expect(VoiceMatch.Profile([at(0), at(20), at(40)]).judge(at(20), speechCount: 12_000).limit <= long.limit, "an older recording still works")
        var listen = VoiceMatch.Listen(least: 2, pause: 1)
        var states: [VoiceMatch.Listen.State] = []
        for tick in 0..<200 where states.last != .done {
            // 3 s of waiting, 6 s of reading with a short breath in it, then quiet.
            states.append(listen.tick(loud: (30..<60).contains(tick) || (65..<95).contains(tick)))
        }
        TestSupport.expect((104...106).contains(states.count), "waits for you to start, and for the whole sentence")
        var silent = VoiceMatch.Listen(least: 2, pause: 1)
        TestSupport.expect((0..<105).map { _ in silent.tick(loud: false) }.contains(.nothing), "nothing said")
        TestSupport.expect(MicUse.counts("com.anthropic.claudefordesktop.helper") && MicUse.counts("net.whatsapp.WhatsApp")
            && !MicUse.counts("com.apple.CoreSpeech") && !MicUse.counts("com.openclick.app"), "who is a call")
    }

    private static func testAgenda() {
        let pinnedAt = Date(timeIntervalSince1970: 1_800_000_000)
        TestSupport.expect(Agenda.parse("sticky reminder to pay rent") == .sticky(title: "pay rent", when: nil), "sticky")
        TestSupport.expect(Agenda.parse("Set a sticky reminder: call Sam in 10 minutes", now: pinnedAt)
            == .sticky(title: "call Sam", when: pinnedAt.addingTimeInterval(600)), "sticky later")
        TestSupport.expect(Agenda.parse("remind me to lock the door until I close it") == .sticky(title: "lock the door", when: nil), "until closed")
        TestSupport.expect(Agenda.parse("add a sticky note") == .askSticky(when: nil), "asks what to pin")
        TestSupport.expect(Agenda.parse("open sticky notes") == nil, "not a reminder")
        TestSupport.expect(Agenda.acknowledgement("Got it.") == false && Agenda.acknowledgement("close all reminders") == true
            && Agenda.acknowledgement("got my laptop") == nil && Agenda.acknowledgement("close the window") == nil, "acknowledge")
        TestSupport.expect(GuardCommand.parse("got it") == nil, "got it isn't guard")
        let now = Date()
        if case .remind(let title, let when) = Agenda.parse("Remind me to call Sam in 10 minutes.", now: now) {
            TestSupport.expect(title == "call Sam" && when == now.addingTimeInterval(600), "relative: \(title)")
        } else { TestSupport.expect(false, "remind") }
        if case .remind(let title, let when) = Agenda.parse("remind me to buy milk tomorrow at 5pm", now: now) {
            TestSupport.expect(title == "buy milk" && (when ?? now) > now, "dated: \(title)")
        } else { TestSupport.expect(false, "remind tomorrow") }
        if case .event(let title, let when) = Agenda.parse("add lunch with Priya tomorrow at 1pm to my calendar", now: now) {
            TestSupport.expect(title == "Lunch with Priya" && when != nil, "event: \(title)")
        } else { TestSupport.expect(false, "event") }
        TestSupport.expect(Agenda.parse("what's on my calendar tomorrow") == .events(days: 1...1), "list")
        TestSupport.expect(Agenda.parse("show my reminders") == .reminders(day: nil), "reminders")
        TestSupport.expect(Agenda.parse("What are my reminders for today") == .reminders(day: 0), "today's")
        for said in ["What's my upcoming reminder", "when is my next reminder", "do I have any reminder"] {
            TestSupport.expect(Agenda.parse(said) == .reminders(day: nil), "one reminder: \(said)")
        }
        TestSupport.expect(Agenda.parse("what's my next meeting") == .events(days: 0...6), "next meeting")
        TestSupport.expect(Agenda.parse("Add another reminder about work on Sanjeev project in one minute", now: now)
            == .remind(title: "work on Sanjeev project", when: now.addingTimeInterval(60)), "no app needed")
        TestSupport.expect(Agenda.parse("add one more reminder to call Sam", now: now) == .remind(title: "call Sam", when: nil), "one more")
        for said in ["Set a reminder", "Can you add a reminder", "OK add a new reminder of", "okay, create another reminder"] {
            TestSupport.expect(Agenda.parse(said) == .askWhat(when: nil), "asks what: \(said)")
        }
        TestSupport.expect(Agenda.parse("set a reminder in 10 minutes", now: now) == .askWhat(when: now.addingTimeInterval(600)), "keeps the time")
        TestSupport.expect(Agenda.answer("call Sam.", when: now, now: now) == .remind(title: "call Sam", when: now), "answer")
        for said in ["open Calendar", "how do I add an event to my calendar", "add this to my notes", "remember that I like tea"] {
            TestSupport.expect(Agenda.parse(said) == nil, "not agenda: \(said)")
        }
    }

    private static func testTutorial() {
        for said in ["How to login to GoDaddy account?", "How to send an email from my Gmail.", "how to edit the signature on my gmail",
                     "How to increase volume on my Mac?", "How to change my display resolution on Mac?", "how do I take a screenshot"] {
            TestSupport.expect(Tutorial.matches(said) && LocalCommand.parse(said) == nil, "tutorial: \(said)")
        }
        for said in ["open Gmail", "how are you", "how much have i spent today", "how do you say hello in French", "increase the volume"] {
            TestSupport.expect(!Tutorial.matches(said), "not a tutorial: \(said)")
        }
        for said in ["Show me how to check my Claude usage", "teach me to change my wallpaper"] {
            TestSupport.expect(Tutorial.isDemo(said) && !Tutorial.matches(said) && LocalCommand.parse(said) == nil, "demo: \(said)")
        }
        for said in ["Guide me: check my Claude usage", "Show me, where to check usage of my Claude desktop", "where do I find my downloads"] {
            TestSupport.expect(Tutorial.matches(said) && !Tutorial.isDemo(said) && LocalCommand.parse(said) == nil, "guide: \(said)")
        }
        TestSupport.expect(!Tutorial.isDemo("show me how a jet engine works") && !Tutorial.matches("where is Paris"), "plain questions")
        let scaling = ScreenScaling(pointSize: CGSize(width: 1000, height: 800), imageSize: CGSize(width: 1000, height: 800))
        TestSupport.expect(Tutorial.progress(#"{"done":true}"#, scaling: scaling) == .done, "done")
        if case .step(let next, let circle) = Tutorial.progress(#"{"title":"Open","detail":"Click it.","box":[10,10,60,40]}"#, scaling: scaling) {
            TestSupport.expect(next.title == "Open" && circle?.marks.count == 1, "circled step")
        } else { TestSupport.expect(false, "step") }
        if case .step(_, let circle) = Tutorial.progress(#"{"title":"Scroll","detail":"Scroll down.","box":null}"#, scaling: scaling) {
            TestSupport.expect(circle == nil, "not visible, no circle")
        } else { TestSupport.expect(false, "step without box") }
        TestSupport.expect(Tutorial.progress("sorry", scaling: scaling) == nil, "junk")
        TestSupport.expect(Tutorial.isResume("Resume.") && Tutorial.isResume("hey click, carry on"), "resume")
        TestSupport.expect(!Tutorial.isResume("resume my download"), "a request, not resume")
        TestSupport.expect(Tutorial.command("you do it") == .youDoIt, "take over")
        TestSupport.expect(Tutorial.command("Next step.") == .next && Tutorial.command("show me") == .show, "commands")
        TestSupport.expect(Tutorial.command("open the next email") == nil, "a request, not a command")
        let guide = Tutorial.parse(#"ok {"title":"T","steps":[{"title":"One","detail":"Click it."},{"title":""}]}"#)
        TestSupport.expect(guide?.steps.count == 1 && Tutorial.parse("no") == nil, "parse")
    }

    /// Encrypted settings, in a temporary folder with a made-up key: the Keychain isn't touched.
    private static func testSettingsFile() {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let plain = folder.appendingPathComponent(".settings"), sealed = folder.appendingPathComponent(".settings.enc")
        let key = SymmetricKey(size: .bits256)
        func open(_ answer: SettingsFile.Key) -> SettingsFile { SettingsFile(folder: folder) { _ in answer } }

        try? JSONEncoder().encode(["claude": "made-up-key"]).write(to: plain)
        var refused = open(.refused)
        TestSupport.expect(refused.values()["claude"] == "made-up-key" && files.fileExists(atPath: plain.path), "no Keychain: the old file stays")

        var file = open(.found(key))
        TestSupport.expect(file.values()["claude"] == "made-up-key" && !files.fileExists(atPath: plain.path), "moved over")
        let raw = (try? Data(contentsOf: sealed)) ?? Data()
        TestSupport.expect(!raw.isEmpty && raw.range(of: Data("made-up-key".utf8)) == nil, "not readable on disk")
        TestSupport.expect(file.set("second", for: "other") && file.set("second", for: "other"), "stored, and says so")
        var shut = open(.refused)
        TestSupport.expect(!shut.set("voice key", for: "voice") && shut.isLocked, "a key that can't be kept is not reported as kept")
        var again = open(.found(key))
        TestSupport.expect(again.values() == ["claude": "made-up-key", "other": "second"], "kept")

        var locked = open(.refused)
        locked.set("new", for: "claude")
        var after = open(.found(key))
        TestSupport.expect(locked.isLocked && after.values()["claude"] == "made-up-key", "a refused Keychain never overwrites your keys")

        try? Data("damaged".utf8).write(to: sealed)
        var damaged = open(.found(key))
        TestSupport.expect(damaged.values().isEmpty && files.fileExists(atPath: folder.appendingPathComponent(".settings.damaged").path), "a damaged file is kept aside")
    }

    /// The real watchdog script with stand-ins for the commands that would sleep the display and send a message.
    private static func testGuardWatchdog() {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let notes = folder.appendingPathComponent("notes")
        for name in ["pmset", "osascript"] {
            files.createFile(atPath: folder.appendingPathComponent(name).path,
                             contents: Data("#!/bin/sh\nfor a in \(name) \"$@\"; do echo \"$a\" >> '\(notes.path)'; done\n".utf8), attributes: [.posixPermissions: 0o700])
        }
        files.createFile(atPath: folder.appendingPathComponent("guard-1.jpg").path, contents: Data())
        func run(_ program: String, _ arguments: [String]) -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: program)
            process.arguments = arguments
            process.environment = ["PATH": folder.path + ":/usr/bin:/bin"]
            try? process.run()
            return process
        }
        let app = run("/bin/sleep", ["30"])
        let dog = run("/bin/sh", ["-c", GuardWatchdog.script, "sh", "\(app.processIdentifier)", "a$(b)", folder.path, "script", "closed"])
        Thread.sleep(forTimeInterval: 0.5)
        TestSupport.expect(!files.fileExists(atPath: notes.path), "quiet while the app runs")
        kill(app.processIdentifier, SIGKILL)
        app.waitUntilExit()
        dog.waitUntilExit()
        let said = (try? String(contentsOf: notes, encoding: .utf8)) ?? ""
        TestSupport.expectEqual(said.split(separator: "\n").map(String.init),
                                ["pmset", "displaysleepnow", "osascript", "-e", "script", "a$(b)", "closed", folder.path + "/guard-1.jpg"])
    }

    private static func testReviewFixes() {
        var runs = RunTicket()
        let old = runs.next(), new = runs.next()
        TestSupport.expect(!runs.accepts(old) && runs.accepts(new) && runs.accepts(nil), "a stopped run can't end the next one")

        var door = RemoteDoor()
        let now = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<10 { door.refused("10.0.0.9", now: now) }
        TestSupport.expect(door.isLocked("10.0.0.9", now: now) && !door.isLocked("10.0.0.2", now: now), "only the one guessing is locked out")
        TestSupport.expect(!door.isLocked("10.0.0.9", now: now.addingTimeInterval(61)), "for a minute")
        TestSupport.expect((0..<RemoteDoor.maxOpen).allSatisfy { _ in door.enter("a") } && !door.enter("a") && door.enter("b"), "connection limit")
        door.leave("a")
        TestSupport.expect(door.enter("a"), "room again")

        for said in ["stop listening", "okay that s all", "go to sleep now"] { TestSupport.expect(ListenOrder.parse(said) == .quiet, said) }
        for said in ["mic off", "turn off the microphone please", "turn my mic off"] { TestSupport.expect(ListenOrder.parse(said) == .micOff, said) }
        for said in ["the comic office is closed today", "that s all i know about it", "the kids should go to sleep", "turn off the mic in zoom", ""] {
            TestSupport.expect(ListenOrder.parse(said) == nil, "ignored: \(said)")
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        UnfinishedTask(task: "log in", done: ["Step 1: open Notes", "Step 2: type \"hunter2\""], at: now).save(to: file)
        let kept = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        TestSupport.expect(kept.contains("open Notes") && !kept.contains("hunter2"), "typed words stay off the disk")
        TestSupport.expect(UnfinishedTask.load(from: file, now: now.addingTimeInterval(13 * 3600)) == nil
            && !FileManager.default.fileExists(atPath: file.path), "an old task is deleted")
    }

    private static func testSafetyRules() {
        for label in ["Send", "Delete Account", "Pay now", "Place your order", "Empty Trash", "Confirm", "Book now", "Allow", "Install",
                      "Subscribe", "Place bid", "Sign out", "Reset", "Move to Trash", "Accept"] {
            TestSupport.expect(SafetyRules.isConsequential(label: label), "asks: \(label)")
        }
        for label in ["Reply", "Search", "Sender", "OK", "Save", "Trash", "Continue", "Booking.com", "Installed apps"] {
            TestSupport.expect(!SafetyRules.isConsequential(label: label), "runs: \(label)")
        }
        TestSupport.expect(SafetyRules.isConsequential(key: "cmd+Return", app: "Mail"), "cmd return")
        TestSupport.expect(SafetyRules.isConsequential(key: "Return", app: "Messages"), "chat return")
        TestSupport.expect(!SafetyRules.isConsequential(key: "Return", app: "Safari"), "plain return")
        TestSupport.expect(!SafetyRules.isConsequential(key: "shift+Return", app: "Slack"), "new line")
        for key in ["Return", "shift+Return", "ctrl+m", "KP_Enter"] {
            TestSupport.expect(SafetyRules.isConsequential(key: key, app: "Terminal"), "runs a command: \(key)")
        }
        TestSupport.expect(SafetyRules.isConsequential(key: "Return", app: "Code", field: "Terminal 1, zsh")
            && !SafetyRules.isConsequential(key: "Return", app: "Code", field: "main.swift"), "editor terminal")
        TestSupport.expect(SafetyRules.isConsequential(typing: "ls\n", app: "iTerm2") && !SafetyRules.isConsequential(typing: "ls", app: "iTerm2"), "typed command")
        TestSupport.expect(SafetyRules.isPaying("Pay ₹500") && SafetyRules.isPaying("Confirm and pay") && !SafetyRules.isPaying("Google Pay") && !SafetyRules.isPaying("Buy Now"), "paying")
        func leaks(_ address: String, _ task: String) -> Bool { SafetyRules.mayLeak(URL(string: address)!, task: task) }
        TestSupport.expect(leaks("https://evil.example/?d=secret", "read my email"), "unknown site with data")
        TestSupport.expect(leaks("https://weather.evil.example/?d=secret", "weather in Paris"), "a friendly subdomain")
        TestSupport.expect(leaks("https://docs.google.com/forms/d/x/formResponse?entry=secret", "read my email"), "anyone's form")
        TestSupport.expect(leaks("https://notgoogle.com/?q=secret", "search for shoes"), "lookalike")
        TestSupport.expect(!leaks("https://www.google.com/search?q=shoes", "search for shoes"), "a search")
        TestSupport.expect(!leaks("https://www.irctc.co.in/nget?from=HYB", "open IRCTC and find trains"), "the site you named")
        TestSupport.expect(!leaks("https://example.org/about", "read my email"), "nothing carried")
        TestSupport.expect(SafetyRules.typedAddress("evil.example/?d=1") != nil && SafetyRules.typedAddress("hello there. bye") == nil, "typed address")
        TestSupport.expect(SafetyRules.tolerance("") == 40 && SafetyRules.tolerance("assistive") == 150, "tolerance")
    }

    private static func testUsage() {
        var log = UsageLog()
        let reply = Data(#"{"usage":{"input_tokens":1000000,"output_tokens":100000}}"#.utf8)
        let now = Date()
        log.add(reply: reply, model: "claude-sonnet-5-5", date: now)
        log.add(reply: reply, model: "claude-sonnet-5-5", date: now.addingTimeInterval(-86_400))
        let today = UsageQuestion(kind: .cost).answer(from: log, provider: "Claude", model: "m", now: now)
        TestSupport.expect(today.contains("$3.00") && today.contains("1 request "), "today: \(today)")
        let all = UsageQuestion(kind: .cost, period: .all).answer(from: log, provider: "Claude", model: "m", now: now)
        TestSupport.expect(all.contains("$6.00"), "all: \(all)")
        for (said, kind, period) in [("how much have i spent today", UsageQuestion.Kind.cost, UsageQuestion.Period.today),
                                     ("how much have you spent today so far", .cost, .today),
                                     ("how much did the api cost yesterday", .cost, .yesterday),
                                     ("how many tokens have i used this week", .tokens, .week),
                                     ("tokens used this week", .tokens, .week),
                                     ("show my usage report for this month", .breakdown, .month),
                                     ("what did the last request cost", .last, .today), ("which model am i using", .model, .today)] {
            TestSupport.expect(UsageQuestion.parse(said) == UsageQuestion(kind: kind, period: period), "usage: \(said)")
        }
        for said in ["how much does a tesla cost", "open the api docs", "show me the api documentation", "how does the api work", "what is a token", "how much battery is left"] {
            TestSupport.expect(UsageQuestion.parse(said) == nil, "not usage: \(said)")
        }
    }

    private static func testDialogChoice() {
        let buttons = ["Cancel", "Wait for Claude", "Quit anyway"]
        TestSupport.expect(DialogChoice.pick("Cancel.", from: buttons) == 0, "cancel")
        TestSupport.expect(DialogChoice.pick("wait", from: buttons) == 1, "first word")
        TestSupport.expect(DialogChoice.pick("click quit anyway", from: buttons) == 2, "full name")
        for said in ["yes", "go ahead", "open Notes", "qui"] {
            TestSupport.expect(DialogChoice.pick(said, from: buttons) == nil, "presses nothing: \(said)")
        }
        TestSupport.expect(DialogChoice.pick("save", from: ["Save as", "Save all"]) == nil, "ambiguous")
        TestSupport.expect(DialogChoice.isAsking("What does this dialog say?") && DialogChoice.isAsking("read the popup"), "asking")
        TestSupport.expect(!DialogChoice.isAsking("what does this page say"), "not a dialog")
    }

    private static func testCameraRequest() {
        for yes in ["What am I holding?", "what's in my hand", "How do I look", "use the camera and read this", "explain what I'm holding in 3D"] {
            TestSupport.expect(CameraRequest.matches(yes), "should use the camera: \(yes)")
        }
        for no in ["open the camera app", "explain this", "what is on my screen", "look at this page", "I am holding a meeting on screen", "open Notes"] {
            TestSupport.expect(!CameraRequest.matches(no), "must not use the camera: \(no)")
        }
    }

    private static func testTalkModes() {
        TestSupport.expect(TalkMode.isAcknowledgment("OK.") && TalkMode.isAcknowledgment("Click") && !TalkMode.isAcknowledgment("ok open Notes"), "bare OK only")
        TestSupport.expect(LocalCommand.parse("silent mode") == .talk(.silent), "silent")
        TestSupport.expect(LocalCommand.parse("switch to talkative mode") == .talk(.talkative), "talkative")
        TestSupport.expect(LocalCommand.parse("Hey Click, normal mode") == .talk(.normal), "normal")
        for (said, mode) in [("Switch to Talkative Mode.", TalkMode.talkative), ("Normal Mode", .normal), ("Silent Mode...", .silent),
                             ("change to silence mode", .silent), ("enable talk active mode", .talkative), ("go back to normal mode", .normal)] {
            TestSupport.expect(LocalCommand.parse(said) == .talk(mode), "should switch: \(said)")
        }
        TestSupport.expect(LocalCommand.parse("open silent hill") == nil, "not a mode switch")
        TestSupport.expectEqual(SpokenText.shorten("A. B. C.", limit: 900, sentences: 8), "A. B. C.")
    }

    private static func testDiagramLibrary() {
        let drawn = Diagram.parse(#"{"parts":[{"name":"Aorta","shapes":[{"shape":"pipe","size":[1,1,1],"points":[[0,0,0],[0,2,0]]},{"shape":"lathe","points":[[1,0]]}]}]}"#)
        TestSupport.expectEqual(drawn?.parts.first?.shapes.map(\.kind), ["pipe"])
        TestSupport.expectEqual(drawn?.parts.first?.shapes.first?.centre, [0, 1, 0])
        let files = ["heart.usdz", "iphone.obj", "iPhone 13 Pro Max.usdz", "heart.txt"].map { URL(fileURLWithPath: "/m/" + $0) }
        TestSupport.expectEqual(DiagramLibrary.model(for: "Show me a human heart in 3-D", among: files)?.lastPathComponent, "heart.usdz")
        TestSupport.expectEqual(DiagramLibrary.model(for: "show me an iPhone 13 Pro Max in 3D", among: files)?.lastPathComponent, "iPhone 13 Pro Max.usdz")
        TestSupport.expect(DiagramLibrary.model(for: "open the heart app", among: files) == nil, "not a drawing request")
        var written = DiagramLibrary.load(from: URL(fileURLWithPath: "/nonexistent"))
        TestSupport.expect(written.explanation(for: files[0]) == nil, "nothing written yet")
        written.add(Diagram(title: "The Human Heart", summary: "s", parts: []), question: "q")
        TestSupport.expectEqual(written.explanation(for: files[0])?.title, "The Human Heart")
        let rex = Diagram.parse(#"{"title":"Tyrannosaurus Rex","parts":[{"name":"Skull","shapes":[{"shape":"box"}]}]}"#)!
        var library = DiagramLibrary.load(from: URL(fileURLWithPath: "/nonexistent"))
        library.add(rex, question: "draw a T-Rex in 3D")
        library.add(rex, question: "draw a T-Rex in 3D")
        TestSupport.expectEqual(library.items.count, 1)
        for yes in ["Draw a T-Rex in 3D", "can you draw the T rex in three D", "show the T-Rex again", "show me the last model",
                    "explain a tyrannosaurus rex"] {
            TestSupport.expect(library.find(yes) == rex, "should reopen: \(yes)")
        }
        TestSupport.expect(library.find("open the rex 3D model") == rex, "part of the name, asked as a model")
        TestSupport.expect(FastCommandParser.parseSequence("open the jet 3D model") == nil, "not an app to open")
        for no in ["draw a new T-Rex in 3D", "draw a T-Rex skull in 3D", "explain this", "show it again", "open Notes", "what is a T-Rex"] {
            TestSupport.expect(library.find(no) == nil, "should not reopen: \(no)")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("models-\(UUID().uuidString).json")
        library.save(to: file)
        TestSupport.expect(DiagramLibrary.load(from: file).items == library.items, "saved and read back")
        try? FileManager.default.removeItem(at: file)
    }

    private static func testScreenTour() {
        for yes in ["Explain this", "explain everything on my screen", "walk me through this page", "show me where the save button is"] {
            TestSupport.expect(ScreenTour.matches(yes), "should mark: \(yes)")
        }
        for no in ["explain a jet engine", "draw a T-Rex in 3D", "highlight this in yellow", "mark this email as read", "open Notes"] {
            TestSupport.expect(!ScreenTour.matches(no), "should not mark: \(no)")
        }
        let scaling = ScreenScaling(pointSize: CGSize(width: 2000, height: 1000), imageSize: CGSize(width: 1000, height: 500))
        let tour = ScreenTour.parse(#"{"marks":[{"box":[200,100,100,50],"label":"A"},{"box":[0,0,9999,9999]},{"box":[1,2]}]}"#, scaling: scaling)
        TestSupport.expectEqual(tour?.marks.count, 2)
        TestSupport.expectEqual(tour?.marks.first?.rect, CGRect(x: 200, y: 100, width: 200, height: 100))
        TestSupport.expect(tour?.marks.last?.rect.maxX ?? 9999 < 2000, "clamped to the screen")
        TestSupport.expect(ScreenTour.parse("sorry", scaling: scaling) == nil, "nothing to mark")
    }

    private static func testRepeatGuard() {
        let click = [ToolUseRequest(id: "a", name: "left_click", inputJSON: Data("{\"coordinate\":[1,2]}".utf8))]
        var stuck = RepeatGuard()
        TestSupport.expect(!stuck.isStuck(click, screen: "same"), "first")
        TestSupport.expect(!stuck.isStuck(click, screen: "same"), "one retry is fine")
        TestSupport.expect(stuck.isStuck(click, screen: "same"), "third identical turn stops")
        var scrolling = RepeatGuard()
        for screen in ["a", "b", "c", "d"] {
            TestSupport.expect(!scrolling.isStuck(click, screen: screen), "a changing screen is progress")
        }
        TestSupport.expect(FastCommandParser.needsBrowser("cmd+r") && !FastCommandParser.needsBrowser("cmd+c"), "browser only")
        TestSupport.expect(FastCommandParser.isBrowser(bundleID: "com.google.Chrome"), "chrome")
        TestSupport.expect(!FastCommandParser.isBrowser(bundleID: "com.apple.mail"), "mail")
    }

    private static func testGuard() {
        TestSupport.expectEqual(GuardCommand.parse("Guard my laptop."), .start(silent: false))
        TestSupport.expectEqual(GuardCommand.parse("Hey Click, keep an eye on my Laptop"), .start(silent: false))
        for said in ["I'm stepping out for a while just keep an eye on my laptop", "Click keep an eye on my laptop while I am stepping away for a while",
                     "I am going for lunch, so please watch my laptop until I get back",
                     "What's my laptop while I'm going away now",
                     "Watch my laptop I'm I'm going away", "Guide my laptop", "Got my laptop", "Watch my laptop I will be back"] {
            TestSupport.expectEqual(GuardCommand.parse(said), .start(silent: false))
        }
        TestSupport.expect(GuardCommand.parse("I need to protect my laptop") == nil, "not stepping away")
        TestSupport.expect(GuardCommand.parse("what's my laptop model") == nil, "a real question")
        TestSupport.expect(GuardCommand.parse("guide me through my laptop settings") == nil, "a tutorial")
        TestSupport.expect(GuardCommand.parse("got my laptop back from repair") == nil, "just news")
        TestSupport.expect(GuardCommand.parse("how do I protect my laptop when I'm away") == nil, "asking how")
        TestSupport.expect(GuardCommand.parse("don't watch my laptop when I step out") == nil, "told not to")
        TestSupport.expect(GuardCommand.parse("So while I was away you were keeping an eye on my laptop") == nil, "a question about it")
        TestSupport.expectEqual(GuardCommand.parse("silently guard my Mac"), .start(silent: true))
        TestSupport.expectEqual(GuardCommand.parse("start spy mode"), .start(silent: true))
        TestSupport.expectEqual(GuardCommand.parse("stop guarding"), .stop)
        for said in ["I'm back", "Hey Click, I am back..", "I’m back now", "stop the watchman role"] {
            TestSupport.expectEqual(GuardCommand.parse(said), .stop)
        }
        TestSupport.expect(GuardCommand.parse("watch my computer usage") == nil, "usage tracking is not guarding")
        TestSupport.expect(GuardCommand.parse("how do I guard my laptop from viruses") == nil, "a question")
        var presence = Presence()
        let start = Date(timeIntervalSince1970: 1_000)
        TestSupport.expect(!presence.look(face: true, now: start), "one look is not enough")
        TestSupport.expect(presence.look(face: true, now: start + 1), "arrived")
        TestSupport.expect(!presence.look(face: true, now: start + 2), "same visitor")
        TestSupport.expect(!presence.look(face: false, now: start + 3), "looked away")
        TestSupport.expect(!presence.look(face: true, now: start + 4), "first look back")
        TestSupport.expect(!presence.look(face: true, now: start + 5), "still the same visitor")
        TestSupport.expect(!presence.look(face: true, now: start + 100), "first look")
        TestSupport.expect(presence.look(face: true, now: start + 101), "a new visitor")
        TestSupport.expectEqual(GuardText.address("+91 98765-43210"), "+919876543210")
        TestSupport.expectEqual(GuardText.address("a@example.com"), "a@example.com")
        TestSupport.expect(GuardText.address("Ravi") == nil, "not an address")
        TestSupport.expect(GuardText.sendProblem("execution error: Not authorized (-1743)").hasPrefix("Allow OpenClick"), "permission")
        TestSupport.expect(GuardText.sendProblem("execution error: Access not allowed. (-10003)").contains("(-10003)"), "code shown")
        TestSupport.expectEqual(GuardText.firstName("A Niraj Kumar"), "Niraj")
        TestSupport.expectEqual(GuardText.summary(visitors: 1, touches: 0, messages: 0, failed: 1), "Welcome back. 1 visitor. 1 alert could not be sent.")
        for said in ["it's me I'm back", "Fake click I'm back", "hey quick I am back", "Hey click I back", "he click am back"] {
            TestSupport.expect(GuardCommand.isReturn(said), said)
        }
        TestSupport.expect(!GuardCommand.isReturn("please tell him the parcel is here and I am back on Monday morning"), "a message")
        TestSupport.expect(!GuardCommand.isReturn("ask him to call me back"), "a call-back request")
        TestSupport.expect(!GuardCommand.isReturn("I will be back at five"), "a visitor leaving")
        let key = SymmetricKey(size: .bits256)
        let sealed = FaceVault.seal([[1, 2]], key: key)!
        TestSupport.expectEqual(FaceVault.open(sealed, key: key), [[1, 2]])
        TestSupport.expect(FaceVault.open(sealed, key: SymmetricKey(size: .bits256)) == nil, "another key")
        TestSupport.expect(UnfinishedReply.matches("The results are still blank. I'll wait a few more seconds for them."), "only announced")
        TestSupport.expect(!UnfinishedReply.matches("The top three are A, B and C. Shall I open one, or let me check prices?"), "asks you")
        TestSupport.expect(!UnfinishedReply.matches("Done, your note is saved."), "finished")
        for said in ["They have loaded now I think", "They have I think", "ok it is showing now", "what about the second one"] {
            TestSupport.expect(FollowUp.matches(said), said)
        }
        TestSupport.expect(!FollowUp.matches("open notes"), "a new request")
        let line = "one two three four five six seven eight nine ten"
        TestSupport.expectEqual(SpokenText.soFar(line, progress: 0), "one two three four")
        TestSupport.expectEqual(SpokenText.soFar(line, progress: 0.6), "one two three four five six")
        TestSupport.expectEqual(SpokenText.soFar(line, progress: 1), line)
        TestSupport.expectEqual(BarMode.parse("Hide the bar."), .hidden)
        TestSupport.expectEqual(BarMode.parse("auto hide the bar"), .auto)
        TestSupport.expectEqual(BarMode.parse("show the floating bar"), .always)
        TestSupport.expect(BarMode.parse("show the bar chart") == nil, "something else")
        TestSupport.expectEqual(FaceMatch.distance([0, 0], [3, 4]), 5)
        // A face twice the size, turned a quarter and moved: it is laid back over the template.
        let moved = FaceMatch.template.map { CGPoint(x: -2 * $0.y + 300, y: 2 * $0.x + 50) }
        let back = FaceMatch.alignment(moved)!
        for (point, target) in zip(moved, FaceMatch.template) {
            let landed = point.applying(back)
            TestSupport.expect(abs(landed.x - target.x) < 0.01 && abs(landed.y - target.y) < 0.01, "aligned")
        }
        TestSupport.expect(FaceMatch.alignment([.zero, .zero, .zero, .zero, .zero]) == nil, "no face to align")
        TestSupport.expect(FaceMatch.cap(for: [Float](repeating: 0, count: 512)) > FaceMatch.cap(for: [0]), "model numbers spread wider")
        TestSupport.expectEqual(FaceMatch.limit(views: [[0], [0], [1], [1], [2], [2]], perPose: 2), 1.25)
        TestSupport.expectEqual(FaceMatch.limit([1, 1, 2, 2, 4]), 2.5)
        TestSupport.expect(FaceMatch.limit([1]) == nil, "too few views")
        TestSupport.expect(FaceMatch.isOwner([9, 2, 3], limit: 2.5), "two close views")
        TestSupport.expect(!FaceMatch.isOwner([9, 1, 8], limit: 2.5), "one lucky view is not enough")
        TestSupport.expect(!GuardText.isMessage("No thanks."), "declined")
        TestSupport.expectEqual(GuardText.summary(visitors: 2, touches: 0, messages: 1), "Welcome back. 2 visitors, 1 message.")
    }

    private static func testSteering() {
        for said in ["Stop.", "Hey Click, stop it", "cancel that", "never mind"] { TestSupport.expect(TaskControl.parse(said) == .stop, said) }
        for said in ["wait", "Hold on please", "pause the task"] { TestSupport.expect(TaskControl.parse(said) == .pause, said) }
        for said in ["continue", "ok go ahead", "Carry on."] { TestSupport.expect(TaskControl.parse(said) == .resume, said) }
        for said in ["stop at the third one", "wait for the page to load", "cancel the second order", "continue with the blue one"] {
            TestSupport.expect(TaskControl.parse(said) == nil, said)
        }
        let note = Steering.note(changes: ["legend on the right"], tookOver: true)
        TestSupport.expect(note.contains("legend on the right") && note.contains("paused"), "both are passed on")

        TestSupport.expectEqual(EarlyStart.app(in: "open Notes and"), "notes")
        TestSupport.expectEqual(EarlyStart.app(in: "open google chrome then search"), "google chrome")
        for said in ["open Notes", "quit Notes and", "send Notes and", "delete the file and open Notes and"] {
            TestSupport.expect(EarlyStart.app(in: said) == nil, said)
        }
        TestSupport.expectEqual(EarlyStart.pick("chrome", from: ["Chrome Remote Desktop", "Google Chrome"]), 1)
        TestSupport.expect(EarlyStart.pick("code", from: ["Visual Studio Code", "QR Code"]) == nil, "two fit, so neither")

        TestSupport.expectEqual(InstantPlan.parse("open Notes and click New Note")?.count, 2)
        TestSupport.expect(InstantPlan.parse("open Notes and write a poem") == nil, "needs the model")
        TestSupport.expect(InstantPlan.parse("click New Note") == nil, "one step has its own way")

        let second = ScreenScaling(pointSize: CGSize(width: 1000, height: 500), imageSize: CGSize(width: 500, height: 250), origin: CGPoint(x: -1000, y: 100))
        TestSupport.expectEqual(second.screenPoint(fromImage: CGPoint(x: 50, y: 25)), CGPoint(x: -900, y: 150))
        TestSupport.expectEqual(second.imagePoint(fromScreen: CGPoint(x: -900, y: 150)), CGPoint(x: 50, y: 25))
        TestSupport.expectEqual(second.screenPoint(fromImage: CGPoint(x: 9999, y: 0)).x, -1)

        var settle = ScreenSettle(before: [10, 10])
        TestSupport.expect(!settle.isReady([10, 10], elapsed: 0.05, least: 0.15), "first look")
        TestSupport.expect(!settle.isReady([90, 10], elapsed: 0.1, least: 0.15), "still changing")
        TestSupport.expect(settle.isReady([90, 10], elapsed: 0.12, least: 0.15), "changed, then still")
        TestSupport.expect(settle.isReady([1, 1], elapsed: 0.7, least: 0.15), "a video never settles")

        let shapes: [String: Any] = ["shapes": [["kind": "circle", "x": 50, "y": 25, "width": 10, "height": 10],
                                                ["kind": "virus", "x": 1, "y": 1], ["kind": "note", "x": 1, "y": 1]]]
        let drawn = ScreenDrawing.parse(shapes, scaling: second)
        TestSupport.expectEqual(drawn?.count, 1)
        TestSupport.expectEqual(drawn?.first?.rect, CGRect(x: -900, y: 150, width: 20, height: 20))
        TestSupport.expect(ScreenDrawing.parse([:], scaling: second) == nil, "no shapes")
        TestSupport.expect(ScreenDrawing.isClear("Clear the drawings.") && !ScreenDrawing.isClear("delete all notes"), "only drawings")
    }

    private static func testPrivacyMask() {
        TestSupport.expect(PrivacyRules.pictured([9, 4, 7, 2], without: [4, 2, 30]) == [9, 7], "own windows left out, order kept")
        // Any other way of capturing would show OpenClick's own windows to the AI.
        for file in (try? FileManager.default.contentsOfDirectory(atPath: "Sources/Agent")) ?? [] where file.hasSuffix(".swift") {
            let code = (try? String(contentsOfFile: "Sources/Agent/" + file, encoding: .utf8)) ?? ""
            for call in ["CGDisplayCreateImage", "CGWindowListCreateImage", "SCScreenshotManager", "SCStream("] {
                TestSupport.expect(!code.contains(call), "\(file) must capture through OwnWindows.picture")
            }
            if file != "Displays.swift" { TestSupport.expect(!code.contains(".sharingType"), "\(file) must hide with OwnWindows.hideFromAI") }
        }
        let apps = PrivacyRules.list(PrivacyRules.usual)
        TestSupport.expect(PrivacyRules.isPrivate(app: "1Password 7", title: "", apps: apps, titles: []), "a version of it")
        TestSupport.expect(!PrivacyRules.isPrivate(app: "Notes", title: "Passwords", apps: apps, titles: []), "only the app's name")
        TestSupport.expect(PrivacyRules.isPrivate(app: "Safari", title: "Example Bank – Sign in", apps: [], titles: ["example bank"]), "by title")

        let hidden = PrivacyRules.Window(rect: CGRect(x: 0, y: 0, width: 50, height: 50), isPrivate: true, isSolid: true)
        let front = PrivacyRules.Window(rect: CGRect(x: 0, y: 0, width: 100, height: 100), isPrivate: false, isSolid: true)
        TestSupport.expect(PrivacyRules.covers(CGPoint(x: 10, y: 10), [hidden, front]), "on top")
        TestSupport.expect(!PrivacyRules.covers(CGPoint(x: 10, y: 10), [front, hidden]), "behind another window")

        // White picture, private window top left: black there, untouched elsewhere and under a window in front.
        let scaling = ScreenScaling(pointSize: CGSize(width: 100, height: 100), imageSize: CGSize(width: 100, height: 100))
        func pixel(_ windows: [PrivacyRules.Window], _ x: Int, _ y: Int) -> UInt8 {
            var pixels = [UInt8](repeating: 255, count: 100 * 100 * 4)
            pixels.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                PrivacyRules.mask(windows, in: context, scaling: scaling)
            }
            return pixels[(y * 100 + x) * 4]
        }
        TestSupport.expectEqual(pixel([hidden, front], 25, 25), 0)
        TestSupport.expectEqual(pixel([hidden, front], 25, 75), 255)
        TestSupport.expectEqual(pixel([front, hidden], 25, 25), 255)
    }

    private static func testWindowRestore() {
        let full = CGRect(x: 100, y: 100, width: 440, height: 640)
        let growing = CGRect(x: 500, y: 800, width: 280, height: 50)
        TestSupport.expectEqual(WindowRestore.frame(current: growing, saved: full, presenting: true), full)
        let moved = full.offsetBy(dx: 40, dy: 0)
        TestSupport.expectEqual(WindowRestore.frame(current: moved, saved: full, presenting: false), moved)
    }

    private static func throwsError(_ block: () throws -> Void) -> Bool {
        do { try block(); return false } catch { return true }
    }
}
