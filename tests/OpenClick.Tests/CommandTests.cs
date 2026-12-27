using System.Runtime.InteropServices;
using System.Linq;
using System.Net;
using System.Text;
using OpenClick.Core;
using Xunit;

public class CommandTests
{
    [Fact]
    public void InstantCommandsParse()
    {
        Assert.Equal(new FastCommand(FastKind.Keys, "ctrl+t", 3), FastCommand.Parse("Open three new tabs, please"));
        Assert.Equal(new FastCommand(FastKind.OpenUrl, "https://youtube.com", App: "chrome"), FastCommand.Parse("open youtube in chrome"));
        Assert.Equal(new FastCommand(FastKind.OpenApp, "notepad"), FastCommand.Parse("can you open the notepad app"));
        Assert.Equal(new FastCommand(FastKind.QuitApp, "chrome"), FastCommand.Parse("quit chrome"));
        Assert.Equal("https://www.google.com/search?q=trains%20to%20pune", FastCommand.Parse("search for trains to Pune")!.Value);
        Assert.Equal(2, FastCommand.Sequence("open a new tab and then zoom in")!.Count);
        Assert.Null(FastCommand.Parse("open the file I was editing yesterday evening"));
        Assert.Null(FastCommand.Parse("stop listening"));
        Assert.Null(FastCommand.Parse("what is the capital of India"));
    }

    [Fact]
    public void WindowPlansParse()
    {
        Assert.Equal(new WindowStep(PlaceKind.Current, "", Slot.Left), WindowStep.Parse("put this on the left")!.Single());
        Assert.Equal(Slot.Full, WindowStep.Parse("maximize this window")!.Single().Slot);
        var both = WindowStep.Parse("open irctc.co.in on bottom left and google.com on bottom right")!;
        Assert.Equal([Slot.BottomLeft, Slot.BottomRight], both.Select(s => s.Slot!.Value));
        Assert.Equal(new WindowStep(PlaceKind.Folder, "downloads", null), WindowStep.Parse("open my downloads folder")!.Single());
        Assert.Null(WindowStep.Parse("move this file to the left"));
        Assert.Null(WindowStep.Parse("open notepad"));
        Assert.Equal((960, 540, 960, 540), WindowStep.Frame(Slot.BottomRight, 0, 0, 1920, 1080));
    }

    [Fact]
    public void OkTypeKeepsTheWholeMessage()
    {
        foreach (var bare in new[] { "OK type", "Type.", "please type", "okay, type this", "type the following" }) Assert.True(Dictation.IsBare(bare), bare);
        Assert.False(Dictation.IsBare("type that") || Dictation.IsBare("OK type dear Sam") || Dictation.IsBare("open Notes"));
        var long_ = "the garden is watered every hour and I typed it all up yesterday, so remind me to open the gate and then we can type that list again";
        Assert.Equal(long_, Dictation.Text("OK type " + long_, "x"));
        Assert.Equal("this in my view was the best walk we have had all year long", Dictation.Text("type this in my view was the best walk we have had all year long"));
        Assert.Equal("every hour stop listening", Dictation.Text("OK type every hour stop listening"));
        Assert.Equal("See you at five", Dictation.Text("ok type that", "See you at five"));   // still the previous words
        Assert.True(Dictation.Begins("ok type hello") && !Dictation.Begins("what type is it") && !Dictation.Begins("open Notes and type hello"));
        Assert.Equal(3, SpeechPause.BeforeSending("OK type dear Sam"));
        Assert.Equal(3, SpeechPause.BeforeSending("ok type " + long_));
        Assert.Equal(0.8, SpeechPause.BeforeSending("ok type example.com"));
    }

    [Fact]
    public void MinimizeYourselfIsOpenClicksOwnWindow()
    {
        foreach (var said in new[] { "Click minimize yourself", "Hey Click, minimise yourself.", "can you hide your window please", "minimize OpenClick", "tuck yourself away", "minimize yourself to the menu bar" })
            Assert.Equal(OwnWindow.Tuck, OwnWindowOrder.Parse(said));
        foreach (var said in new[] { "show yourself", "bring back your window", "restore Open Click" }) Assert.Equal(OwnWindow.Show, OwnWindowOrder.Parse(said));
        foreach (var said in new[] { "minimize", "minimize this window", "minimize Safari", "hide the bar", "minimize yourself and open Notes", "show me how to do it yourself" })
            Assert.Null(OwnWindowOrder.Parse(said));
        Assert.Equal(0.6, SpeechPause.BeforeSending("minimize yourself"));
        Assert.Contains("minimize yourself", Protocol.SystemPrompt);
    }

    [Fact]
    public void DictationKeepsTheWords()
    {
        Assert.Equal("Hello, World", Dictation.Text("Please type: Hello, World"));
        Assert.Null(Dictation.Text("typewriter"));
        foreach (var said in new[] { "Click what's the time now", "What’s the time right now?", "tell me the current time" })
            Assert.Equal(ClockAsk.Time, ClockQuestion.Parse(said));
        foreach (var said in new[] { "What's the day today?", "what's today's date", "what day is it now" })
            Assert.Equal(ClockAsk.Date, ClockQuestion.Parse(said));
        foreach (var said in new[] { "what's the day or time now", "What is the date and time?", "what day and time is it" })
            Assert.Equal(ClockAsk.Both, ClockQuestion.Parse(said));
        Assert.Null(ClockQuestion.Parse("what's the time in London"));
        Assert.Equal("call Sam\nCorrection, I meant: Priya", Correction.Task("No, I meant Priya", "call Sam"));
        Assert.Null(Correction.Task("no, don't", "call Sam"));
        Assert.Null(Correction.Task("I meant Priya", null));
        var log = Path.Combine(Path.GetTempPath(), $"openclick-{Guid.NewGuid():N}.log");
        AppLog.Write(log, "heard", "meet at noon type that here");
        Assert.DoesNotContain("noon", File.ReadAllText(log));
        File.Delete(log);
        Assert.Null(Dictation.Text("open Notes and type hello"));
        Assert.Equal("hello there", Dictation.Text("Can you type hello there in this text box"));
        Assert.Equal("Is the fan too loud", Dictation.Text("Is the fan too loud type that message here in this text input button on Claude"));
        Assert.Equal("See you at five", Dictation.Text("I asked you to type that message which I just dictated inside this chat", "See you at five"));
        Assert.Equal("See you at five", Dictation.Text("Please type it", "See you at five"));
        Assert.Equal("this is great", Dictation.Text("type this is great"));
        Assert.Null(Dictation.Text("What type of fan is it"));
    }

    [Fact]
    public void CloudSpeechRequestsAreSafe()
    {
        Assert.Null(CloudSpeech.Speak(CloudVoiceProvider.ElevenLabs, "hi", "../x", "k"));
        Assert.Null(CloudSpeech.Speak(CloudVoiceProvider.Cartesia, "hi", "v", " "));
        Assert.Equal("api.cartesia.ai", CloudSpeech.Speak(CloudVoiceProvider.Cartesia, "hi", "v", "k")!.RequestUri!.Host);
        Assert.Equal("https://api.elevenlabs.io/v1/speech-to-text", CloudSpeech.Transcribe(CloudVoiceProvider.ElevenLabs, [], "hi", "k")!.RequestUri!.ToString());
        Assert.Equal("Bearer", CloudSpeech.Transcribe(CloudVoiceProvider.OpenAI, [], "en", "k")!.Headers.Authorization!.Scheme);
        Assert.Equal("api.openai.com", CloudSpeech.Speak(CloudVoiceProvider.OpenAI, "hi", "alloy", "k")!.RequestUri!.Host);
        Assert.Equal("hello", CloudSpeech.Transcript("""{"text":" hello "}"""));
        Assert.Equal("", CloudSpeech.Transcript("not json"));
        Assert.Equal("te", CloudSpeech.Language("నమస్తే"));
        Assert.Equal("hi", CloudSpeech.Language("नमस्ते"));
        Assert.Equal(48, CloudSpeech.Wav([1, 0, 2, 0], 16000).Length);
        Assert.Equal(0, CloudSpeech.Loudness(new byte[8]));
    }

    [Fact]
    public void RemoteRequestsAreChecked()
    {
        var bytes = Encoding.UTF8.GetBytes("POST /command HTTP/1.1\r\nX-Token: abc\r\nContent-Length: 5\r\n\r\nhello");
        Assert.Equal(RemoteParse.Ready, RemoteRequest.Parse(bytes, out var request));
        Assert.Equal(("abc", "hello"), (request!.Token, Encoding.UTF8.GetString(request.Body)));
        Assert.Equal(RemoteParse.Incomplete, RemoteRequest.Parse(bytes[..^2], out _));
        Assert.Equal(RemoteParse.Invalid, RemoteRequest.Parse(Encoding.UTF8.GetBytes("POST /command HTTP/1.1\r\nContent-Length: 999999\r\n\r\n"), out _));
        Assert.True(RemoteRequest.Matches("abc", "abc"));
        Assert.False(RemoteRequest.Matches("", ""));
        Assert.True(RemoteRequest.IsLocal(IPAddress.Parse("::ffff:192.168.1.4")));
        Assert.False(RemoteRequest.IsLocal(IPAddress.Parse("8.8.8.8")));
        Assert.Equal(new PointerCommand('m', 500, -3), PointerCommand.Parse("m 9999 -3"));
        Assert.Null(PointerCommand.Parse("m x 1"));
    }
}

public class QuitAndTickerTests
{
    [Fact]
    public void OnlyOpenClickItself()
    {
        foreach (var said in new[] { "Quit yourself", "quit Open Click app", "please close OpenClick", "exit Clicky." }) Assert.True(SelfQuit.Matches(said), said);
        foreach (var said in new[] { "quit chrome", "close this", "how do I quit OpenClick", "close clicky's window" }) Assert.False(SelfQuit.Matches(said), said);
    }

    [Fact]
    public void TickerScrollsOnceAfterAPause()
    {
        Assert.Equal(0, Ticker.Offset(1, 100));
        Assert.Equal(60, Ticker.Offset(Ticker.Wait + 1, 100), 3);
        Assert.Equal(100, Ticker.Offset(99, 100));
        Assert.Equal(0, Ticker.Offset(99, -5));
    }

    private static List<FastCommand> Tabs(string? app, params string[] sites) => sites.Select(s => new FastCommand(FastKind.OpenUrl, "https://" + s, App: app)).ToList();

    [Fact]
    public void SeveralSitesInOneRequest()
    {
        string[] three = ["google.com", "facebook.com", "x.com"];
        Assert.Equal(Tabs("google chrome", three), FastCommand.Sequence("Open Google Chrome with three tabs on one for google.com onewith facebook.com and onewithx.com"));
        Assert.Equal(Tabs(null, three), FastCommand.Sequence("Hey Click, open google.com, facebook.com and x.com."));
        Assert.Equal(Tabs("microsoft edge", "youtube.com", "mail.google.com"), FastCommand.Sequence("open youtube and gmail in edge"));
        Assert.Equal(Tabs(null, three), FastCommand.Sequence("Add open new three new tabs one with google.com one with facebook.com onewithx.com"));
        Assert.Equal("It was not one with x.com I said another one with x.com", FastCommand.SplitGlued("It was not one withx.com I said another onewithx.com"));
        Assert.Equal("open three tabs, one with x.com and one for google.com", FastCommand.SplitGlued("open three tabs, onewithx.com andoneforgoogle.com"));
        foreach (var whole in new[] { "open oneforall.com in a new tab", "Open three tabs, one with forbes.com" }) Assert.Equal(whole, FastCommand.SplitGlued(whole));
        Assert.Null(FastCommand.SeveralSites("add google.com and x.com to my list"));
        Assert.Equal("https://cornershop.com", FastCommand.Url("corner shop dot com"));
        // More than opening them: for the AI, and never one long address.
        foreach (var more in new[] { "open google.com and facebook.com and log in to both", "open google.com with my work account", "open the email from facebook.com about x.com" })
            Assert.DoesNotContain(FastCommand.Sequence(more) ?? [], c => c.Kind == FastKind.OpenUrl);
    }

    [Fact]
    public void EverydayErrandsAndContext()
    {
        foreach (var errand in new[] { "What is the best Indian restaurant in Springfield?", "Give me directions to the railway station", "Recommend a good hotel in Goa under 5000",
            "Find me the best Indian restaurant in Springfield as per the overall rating on Google Map and show me the map directions to it",
            "Book me a room for 2 adults at a 3 star hotel in Springfield for 29th December, under 3000 rupees per day budget",
            "Go to a Wikipedia page and click on links until you reach the Elon Musk page" })
            Assert.Null(FastCommand.Sequence(errand));
        var christmas = new DateTime(2026, 12, 25, 9, 0, 0);
        Assert.Contains("Friday, December 25, 2026", Protocol.For(christmas));
        Assert.Contains("maps/dir/?api=1&destination=", Protocol.SystemPrompt);
        Assert.Contains("booking.com/searchresults.html", Protocol.SystemPrompt);

        FollowUp.Talk Talk(string ask, string reply, int secondsAgo) => new(ask, reply, christmas.AddSeconds(-secondsAgo));
        var trip = new[] { Talk("too old", "Done.", 4000), Talk("hotels in Springfield", "Shall I book it?", 1200), Talk("open notes", "Done.", 60) };
        var note = FollowUp.Note(trip, christmas);
        Assert.True(note.Contains("hotels in Springfield") && note.Contains("open notes") && !note.Contains("too old") && note.Contains("leaves out the city"));
        Assert.Equal("", FollowUp.Note([], christmas));
        Assert.False(FollowUp.IsAsking(trip[2], christmas));
        Assert.False(FollowUp.IsAsking(trip[1], christmas));
        Assert.True(FollowUp.IsAsking(Talk("book it", "Shall I go ahead?", 30), christmas));
        var memory = new Memory { Recent = [new("old plan", "ok", "2026-01-01")] };
        Assert.StartsWith("Today is 2026-01-02.", memory.ToCompact("2026-01-02"));
    }

    [Fact]
    public void LaunchFixes()
    {
        foreach (var said in new[] { "close this", "close this app", "close the app", "close it", "stop it", "stop this", "quit everything", "close the popup" })
            Assert.Null(FastCommand.Sequence(said));
        Assert.Equal("chrome", FastCommand.Sequence("close chrome")![0].Value);
        foreach (var more in new[] { "search for flights to Delhi and pick the cheapest", "search for shoes on Amazon", "search for budget in Finder", "google pasta recipes and then open the first one" })
            Assert.Null(FastCommand.Sequence(more));
        foreach (var search in new[] { "search for salt and pepper", "search for trains to Pune", "google rock and roll", "search for cats on the moon" })
            Assert.Single(FastCommand.Sequence(search)!);
        Assert.Equal(1.3, SpeechPause.BeforeSending("search for trains to Pune"));

        var memory = new Memory { Facts = ["Lives in the city centre", "Meets Anita on Fridays", "Works with Ann"] };
        memory.Command("Forget it.");
        Assert.Equal(3, memory.Facts.Count);
        memory.Command("forget ann");
        Assert.Equal(["Lives in the city centre", "Meets Anita on Fridays"], memory.Facts);

        foreach (var (said, seconds) in new[] { ("set a timer for an hour and a half", 5400), ("set a timer for 2 and a half minutes", 150), ("set a timer for one and a half hours", 5400), ("timer for a quarter of an hour", 900), ("set a timer for 1 hour and 15 minutes", 4500) })
            Assert.Equal(seconds, Agenda.Parse(said, DateTime.Now)!.From);
        var now = new DateTime(2026, 12, 23, 10, 0, 0);
        foreach (var (said, title, minutes) in new[] { ("remind me in an hour and a half to call Sam", "call Sam", 90), ("remind me to call Sam in 2 hours 30 minutes", "call Sam", 150),
            ("remind me in half an hour to stretch", "stretch", 30), ("remind me to rest in twenty minutes", "rest", 20), ("remind me in 2 days to pay rent", "pay rent", 2880), ("remember to call Sam in 10 minutes", "call Sam", 10) })
        {
            var a = Agenda.Parse(said, now)!;
            Assert.Equal((AgendaKind.Remind, title, now.AddMinutes(minutes)), (a.Kind, a.Title, a.When!.Value));
        }
        Assert.Null(Agenda.Parse("remember to use dark mode", now));
        foreach (var (said, title, hour) in new[] { ("remind me to take my pill every night at 9 pm", "take my pill", 21), ("remind me to take my pill every evening at 8", "take my pill", 20),
            ("remind me to take my pill every day at 8 in the evening", "take my pill", 20), ("remind me every morning at 7 to stretch", "stretch", 7), ("remind me to lock up every night", "lock up", 21),
            ("remind me to read daily at 6pm", "read", 18), ("remember to stretch every day at 7 am", "stretch", 7), ("remind me to check the oven every night at 12", "check the oven", 0),
            ("remind me every Monday evening at 7 to call Sam", "call sam", 19) })
        {
            var w = Wellbeing.Parse(said)!;
            Assert.Equal((title, hour), (w.Title, w.Schedule!.Hour));
        }

        var wait = new List<ToolUse> { new("a", "wait", new System.Text.Json.Nodes.JsonObject { ["duration"] = 5 }, false) };
        var patient = new RepeatGuard();
        for (var i = 0; i < 12; i++) Assert.False(patient.IsStuck(wait, "same"));
        Assert.True(patient.IsStuck(wait, "same"));

        Assert.Equal("The model example-1 was not found", ApiException.InPlainWords("The model example-1 was not found"));
        Assert.Contains("out of credit", ApiException.InPlainWords("Your credit balance is too low"));
        Assert.DoesNotContain("abc123", ApiException.InPlainWords("Incorrect API key provided: abc123"));
        Assert.Contains("Settings", ApiException.InPlainWords("invalid x-api-key"));

        string[] price = ["₹2,999"];
        Assert.Equal("Pay ₹2,999", SafetyRules.ClickLabel([("Text", price), ("Group", []), ("Button", ["Pay ₹2,999"])]));
        Assert.Equal("₹2,999", SafetyRules.ClickLabel([("Text", price), ("Group", ["Post"])]));
        Assert.Equal("Next", SafetyRules.ClickLabel([("Image", []), ("Button", ["Next"])]));
        Assert.Equal("", SafetyRules.ClickLabel([]));
    }

    [Fact]
    public void OpenAtLogin()
    {
        Assert.Equal("\"C:\\Apps\\OpenClick.exe\" --login", Login.Command(@"C:\Apps\OpenClick.exe"));
        Assert.False(Login.Blocked(null));
        Assert.False(Login.Blocked([0x02, 0, 0, 0]));   // enabled
        Assert.False(Login.Blocked([0x06, 0, 0, 0]));
        Assert.True(Login.Blocked([0x03, 0, 0, 0]));    // turned off by the user
        Assert.True(Login.StaysInTray(["--login"], true));
        Assert.False(Login.StaysInTray(["--login"], false));   // setup first
        Assert.False(Login.StaysInTray([], true));              // opened by hand
    }

    [Fact]
    public void OfflineVoiceRules()
    {
        Assert.Equal(("Female", 0, "Male", 5), (LocalVoiceRules.Title(LocalVoice.Female), LocalVoiceRules.Number(LocalVoice.Female), LocalVoiceRules.Title(LocalVoice.Male), LocalVoiceRules.Number(LocalVoice.Male)));
        Assert.Equal("en", LocalVoiceRules.Language("Your timer is done.", null));
        Assert.Equal("en", LocalVoiceRules.Language("Café “Zoë” is open.", null));
        Assert.Equal("hi", LocalVoiceRules.Language("नमस्ते, आपकी बैठक पाँच बजे है।", null));
        Assert.Equal("es", LocalVoiceRules.Language("Hola", "es"));
        Assert.Null(LocalVoiceRules.Language("నమస్తే, మీ సమావేశం ఐదు గంటలకు ఉంది.", null));   // Telugu, not picked
        Assert.Null(LocalVoiceRules.Language("నమస్తే", "te"));                                     // Telugu, picked
        Assert.Equal(["It is 3.5 km away.", "Shall I open Maps?", "Say yes."], LocalVoiceRules.Pieces("It is 3.5 km away. Shall I open Maps? Say yes."));
        Assert.Equal(["Hi. Your list is ready."], LocalVoiceRules.Pieces("Hi. Your list is ready."));
        Assert.Equal(2, LocalVoiceRules.Pieces("आपकी बैठक पाँच बजे है। क्या मैं याद दिलाऊँ?").Count);
        Assert.Equal(["Done"], LocalVoiceRules.Pieces("Done"));
        Assert.Empty(LocalVoiceRules.Pieces(" … !"));
        foreach (var long_ in new[] { string.Concat(Enumerable.Repeat("one two three, four ", 40)), new string('あ', 500) })
        {
            var parts = LocalVoiceRules.Pieces(long_);
            Assert.True(parts.Count > 1 && parts.All(p => p.Length <= 200));
            Assert.Equal(string.Concat(long_.Where(c => !char.IsWhiteSpace(c))), string.Concat(parts.SelectMany(p => p.Where(c => !char.IsWhiteSpace(c)))));
        }
        foreach (var said in new[] { "Take 200 mg twice a day.", "Those symptoms could be an infection.", "See a doctor about it." }) Assert.True(LocalVoiceRules.LooksMedical(said));
        foreach (var said in new[] { "Your timer is done.", "I opened the tablet settings.", "The meeting is at five." }) Assert.False(LocalVoiceRules.LooksMedical(said));
    }

    [Fact]
    public void OfflineVoiceNativeAndFiles()
    {
        // The sizes and offsets of sherpa-onnx 2.0.4's c-api.h structs on a 64-bit machine, from the header compiled with clang.
        Assert.Equal([56, 56, 64, 48, 64, 64, 56, 424, 456, 104, 16], new[]
        {
            Marshal.SizeOf<SherpaVits>(), Marshal.SizeOf<SherpaMatcha>(), Marshal.SizeOf<SherpaKokoro>(), Marshal.SizeOf<SherpaKitten>(), Marshal.SizeOf<SherpaZipvoice>(),
            Marshal.SizeOf<SherpaPocket>(), Marshal.SizeOf<SherpaSupertonic>(), Marshal.SizeOf<SherpaModel>(), Marshal.SizeOf<SherpaTtsConfig>(), Marshal.SizeOf<SherpaGenerationConfig>(), Marshal.SizeOf<SherpaAudio>(),
        });
        Assert.Equal([368, 432, 8, 48, 12], new[]
        {
            (int)Marshal.OffsetOf<SherpaModel>(nameof(SherpaModel.Supertonic)), (int)Marshal.OffsetOf<SherpaTtsConfig>(nameof(SherpaTtsConfig.MaxNumSentences)),
            (int)Marshal.OffsetOf<SherpaGenerationConfig>(nameof(SherpaGenerationConfig.Sid)), (int)Marshal.OffsetOf<SherpaGenerationConfig>(nameof(SherpaGenerationConfig.Extra)),
            (int)Marshal.OffsetOf<SherpaAudio>(nameof(SherpaAudio.SampleRate)),
        });
        Assert.True(LocalVoiceRules.Complete(LocalVoiceRules.ModelFiles));
        Assert.False(LocalVoiceRules.Complete(LocalVoiceRules.ModelFiles.Skip(1)));
        Assert.True(LocalVoiceRules.Matches(LocalVoiceRules.ModelFingerprint.ToUpperInvariant()));
        Assert.False(LocalVoiceRules.Matches("00"));
        Assert.Equal("{\"text\":\"Hi\",\"language\":\"en\",\"voice\":5}", LocalVoiceRules.Request("Hi", "en", 5));

        // 1 s at 1000 Hz with a sound from 400 to 500: kept from 350 (50 ms before) to 750 (250 ms after).
        var clip = new float[1000]; for (var i = 400; i <= 500; i++) clip[i] = 0.5f;
        var wav = LocalVoiceRules.Wav(clip, 1000)!;
        Assert.Equal("RIFF", System.Text.Encoding.ASCII.GetString(wav, 0, 4));
        Assert.Equal(44 + (750 - 350) * 2, wav.Length);
        Assert.Equal(1000, BitConverter.ToInt32(wav, 24));
        Assert.Null(LocalVoiceRules.Wav(new float[500], 1000));
        Assert.NotNull(LocalVoiceRules.Wav([float.NaN, 0.5f], 1000));
    }

    [Fact]
    public void NudgesCountWorkingTimeFromWhenThePcWasOpened()
    {
        var nudges = new Dictionary<string, int> { ["rest your eyes"] = 20, ["drink water"] = 45 };
        var waited = new Dictionary<string, int>();
        List<string> Work(int minutes) { var due = new List<string>(); for (var i = 0; i < minutes * 6; i++) due.AddRange(Wellbeing.Due(nudges, waited, 10, 5, 10)); return due; }
        Assert.Empty(Work(19));
        Assert.Empty(Wellbeing.Due(nudges, waited, 10, 5, 8 * 3600));   // slept: every count starts again
        Assert.Empty(Work(19));
        Assert.Equal(["rest your eyes"], Work(1));
        Assert.Empty(Work(19));
        Assert.Empty(Wellbeing.Due(nudges, waited, 10, 301, 10));       // a short break: eyes start again, water only pauses
        Assert.Empty(Work(5));
        Assert.Equal(["drink water"], Work(1));                          // 45 minutes of work, the break left out
        Assert.Equal(["rest your eyes"], Work(14));
        Assert.Empty(Wellbeing.Due(nudges, waited, 10, 1800, 10));      // a long one
        Assert.False(waited.ContainsKey("drink water"));
        Wellbeing.Due(new Dictionary<string, int>(), waited, 10, 5, 10);
        Assert.Empty(waited);                                            // switched off
        // watching a video counts as being there
        var video = new Dictionary<string, int> { ["rest your eyes"] = 1 };
        var seen = new Dictionary<string, int>();
        var all = new List<string>(); for (var i = 0; i < 6; i++) all.AddRange(Wellbeing.Due(video, seen, 10, 900, 10, watching: true));
        Assert.Equal(["rest your eyes"], all);
    }

    [Fact]
    public void AppNamesAreMatchedByEarAndAsked()
    {
        var question = AppMatch.Question("garden punch", "GardenBench");
        Assert.EndsWith("Did you mean Garden Bench?", question);
        Assert.Equal("open Garden Bench", AppMatch.Accepted("Yes.", question));
        Assert.Null(AppMatch.Accepted("no", question));
        Assert.Null(AppMatch.Accepted("yes", "Shall I send it?"));
        string[] apps = ["Phone", "Notes", "LampPost", "Google Chrome", "GardenBench", "Motion"];
        foreach (var said in new[] { "lamp post", "Lamppost", "lamp-post", "LampPost.exe", "my recently developed lamp post app", "the lamp post application" })
            Assert.Equal(new AppFound(2, true), AppMatch.Find(said, apps));
        Assert.Equal(new AppFound(4, true), AppMatch.Find("garden bunch", apps));
        Assert.Equal(new AppFound(4, true), AppMatch.Find("garden bunches BNCH", apps));
        Assert.Equal(new AppFound(4, false), AppMatch.Find("garden branch", apps));
        Assert.Equal(new AppFound(3, true), AppMatch.Find("chrome", apps));
        foreach (var said in new[] { "notion", "google chrome canary", "phone garden", "last pdf file", "my app" }) Assert.Null(AppMatch.Find(said, apps));
        Assert.Equal(new AppFound(1, true), AppMatch.Find("tree purchase prch", ["Tree", "TreePerch"]));
        Assert.Equal(new AppFound(1, false), AppMatch.Find("tree purchase", ["Tree", "TreePerch"]));
        Assert.Null(AppMatch.Find("tree purchase prch", ["Tree", "Notes"]));
        Assert.Equal("Lamp Post", AppMatch.Spoken("LampPost"));
    }

    [Fact]
    public void TalkingOverAReply()
    {
        const string reply = "You have two meetings today. The first is with Priyanka Raghunathan at 3:30 PM, and then a call about the garden budget.";
        BargeIn.Cut? Cut(string heard, bool talking = true) => BargeIn.Decide(heard, reply, talking);
        foreach (var echo in new[] { "you have", "You have two meetings today the first is with", "you have two meetings today the first is with Prianca Ragu Nathan at 330 PM",
            "first is with pre anchor at three thirty pm and then a call about the garden budget", "the garden budge it", "" })
            Assert.Null(Cut(echo));
        Assert.Equal(BargeIn.Cut.Listen, Cut("you have two meetings today move the dentist to Friday"));
        Assert.Equal(BargeIn.Cut.Listen, Cut("what is the weather like"));
        Assert.Null(Cut("what is the weather like", false));
        Assert.Null(Cut("you have two yes"));
        Assert.Equal(BargeIn.Cut.Listen, Cut("you have two meetings hey click", false));
        Assert.Null(BargeIn.Decide("say hey click to begin", "Say Hey Click to begin.", true));
        Assert.Equal(BargeIn.Cut.Stop, Cut("you have two meetings stop", false));
        Assert.Equal(BargeIn.Cut.Stop, Cut("two meetings today hold on"));
        Assert.Equal("move the dentist to Friday", BargeIn.Yours("You have two meetings today move the dentist to Friday", reply));
        Assert.Equal("open the calendar", BargeIn.Yours("you have two hey click open the calendar", reply));
        Assert.Equal("", BargeIn.Yours("you have hey click two meetings today", reply));
        Assert.Null(BargeIn.Yours("you have two meetings", reply));
        Assert.NotNull(WakeWord.Last("ok so hey click open notes"));
        Assert.Null(WakeWord.Last("when they click"));
    }

    [Fact]
    public void TheDayAhead()
    {
        var midnight = new DateTime(2027, 1, 15);
        DateTime At(double h) => midnight.AddHours(h);
        string Clock(DateTime d) => $"{d.Hour}:00";
        var day = new DayAhead([new("pay rent", At(17), DayAhead.Kind.Reminder), new("Call with Sam", At(11), DayAhead.Kind.Event), new("Holiday", null, DayAhead.Kind.Event), new("send invoice", At(-20), DayAhead.Kind.Overdue)],
            ["rest your eyes", "drink water"]);
        Assert.Equal(["send invoice", "Holiday", "Call with Sam", "pay rent"], day.Items.Select(i => i.Title));
        var script = day.Script(DayAhead.Greeting(At(9), "Alex"), Clock);
        Assert.Equal(["Good morning, Alex! There are 4 things for today.", "Still waiting from before: send invoice.", "All day: Holiday.", "At 11:00, Call with Sam.",
            "Remember, at 17:00: pay rent.", "I'll also nudge you to drink water and rest your eyes. Have a good day!"], script.Select(l => l.Text));
        Assert.Equal([null, 0, 1, 2, 3, null], script.Select(l => l.Row));
        Assert.Equal(["Good evening! Nothing is planned for today.", "Have a good day!"], new DayAhead([]).Script("Good evening", Clock).Select(l => l.Text));
        Assert.Contains("Let me see your calendar", new DayAhead([]).Script("Hi", Clock, canRead: false)[0].Text);
        var full = new DayAhead(Enumerable.Range(1, 30).Select(n => new DayAhead.Item($"old {n}", At(-n), DayAhead.Kind.Overdue)).Concat(Enumerable.Range(9, 5).Select(n => new DayAhead.Item($"today {n}", At(n), DayAhead.Kind.Event))));
        Assert.Equal(DayAhead.Most, full.Items.Count);
        Assert.Equal(27, full.Hidden);
        Assert.Equal(5, full.Items.Count(i => i.Kind == DayAhead.Kind.Event));
        var shown = DayAhead.Day(At(9));
        Assert.True(DayAhead.IsTime(At(9), null, 2, true));
        Assert.False(DayAhead.IsTime(At(9), null, 2, false));
        Assert.False(DayAhead.IsTime(At(9), null, 60, true));
        Assert.False(DayAhead.IsTime(At(14), shown, 2, true));
        Assert.False(DayAhead.IsTime(At(25), shown, 2, true));
        Assert.True(DayAhead.IsTime(At(30), shown, 2, true));
        foreach (var said in new[] { "What's my day like?", "show me my day ahead", "how does my day look today", "brief me", "tell me about my day" }) Assert.True(DayAhead.IsRequest(said), said);
        foreach (var said in new[] { "show my calendar", "what day is it", "what's the day today", "play day by day", "show my reminders" }) Assert.False(DayAhead.IsRequest(said), said);
    }

    [Fact]
    public void TheHudRules()
    {
        bool Fold(bool folded, bool waiting = true, double? on = null, double? off = null, double shown = 60) => HudFold.Next(folded, waiting, on, off, shown);
        Assert.True(Fold(false, off: 1) && Fold(true, off: 9) && Fold(true, on: 0.1));
        Assert.True(!Fold(true, on: 0.3) && !Fold(false, on: 5) && !Fold(false, off: 0.3));
        Assert.False(Fold(false, off: 3, shown: 3));
        Assert.False(Fold(true, false, off: 9));
        var room = new HudRect(0, 0, 1680, 1000);
        Assert.Equal(new HudRect(590, 0, 478, 68), HudStyles.Frame(478, 68, 829, 68, room));
        Assert.Equal(1680, HudStyles.Frame(478, 68, 1670, 68, room).Right);
        Assert.Equal(HudStyle.Aura, HudStyles.From(null));
        Assert.Equal(HudStyle.Orbit, HudStyles.From("orbit"));
        Assert.True(HudStyle.Buddy.Movable() && HudStyle.Island.Folds() && !HudStyle.Orbit.Folds());
        var two = HudParts.Toggled(HudPart.Hint, HudParts.Toggled(HudPart.Next, ""));
        Assert.Equal([HudPart.Next, HudPart.Hint], HudParts.Hidden(two).Order());
        Assert.Equal("hint", HudParts.Toggled(HudPart.Next, two));
        Assert.Equal([HudPart.Hint], HudParts.Hidden("nonsense,hint"));

        var screen = new HudRect(0, 0, 1920, 1080);
        bool Fills(params (HudRect, bool)[] w) => FullScreen.Fills(screen, w.Select(x => new FullScreen.Window(x.Item1, x.Item2)));
        Assert.True(Fills((screen, false)));
        Assert.False(Fills((new HudRect(0, 0, 1920, 1040), false)));          // maximised: the taskbar still shows
        Assert.False(Fills((screen, true)) || Fills());                         // the desktop or our own
        Assert.False(Fills((new HudRect(1920, 0, 1920, 1080), false)));        // on the other screen

        var now = new HudContent.Input { MicOpen = true };
        Assert.Equal(HudContent.State.Idle, new HudContent(now).Now);
        now.Awake = true;
        Assert.Equal("Listening…", new HudContent(now).Line);
        now.Heard = "open my notes";
        Assert.True(new HudContent(now).Line == "“open my notes”" && new HudContent(now).ShowsEnd);
        now = new HudContent.Input { Running = true, Step = 3, Activity = "Clicking…", Ask = "open my notes" };
        var work = new HudContent(now);
        Assert.True(work.Stage == 2 && work.Detail == "Step 3" && work.Said == "open my notes");
        Assert.Equal([HudContent.Action.Stop, HudContent.Action.Window], work.Buttons.Select(b => b.Action));
        now.CanPause = true;
        Assert.Equal([HudContent.Action.Stop, HudContent.Action.Pause], new HudContent(now).Buttons.Select(b => b.Action));
        now.Paused = true;
        Assert.Equal([HudContent.Action.Stop, HudContent.Action.CarryOn], new HudContent(now).Buttons.Select(b => b.Action));
        var done = new HudContent(new HudContent.Input { MicOpen = true, Reply = "Opened Notes.", Result = "done" });
        Assert.True(done.Line == "Opened Notes." && done.Stage == 3);
        Assert.Equal("No connection.", new HudContent(new HudContent.Input { Result = "failed:No connection." }).Line);
        Assert.Equal(HudContent.Action.Start, new HudContent(new HudContent.Input()).Buttons[0].Action);

        Assert.Equal(IconClick.Move.Tuck, IconClick.Decide(true, true, false));
        Assert.Equal(IconClick.Move.Show, IconClick.Decide(true, false, false));
        Assert.Equal(IconClick.Move.Show, IconClick.Decide(true, true, true));
        Assert.Equal(IconClick.Move.Show, IconClick.Decide(false, false, false));
    }
}
