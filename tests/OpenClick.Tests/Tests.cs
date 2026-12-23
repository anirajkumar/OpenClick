using System.Net;
using System.Text.Json.Nodes;
using OpenClick.Core;
using Xunit;

public class Tests
{
    private static JsonObject Json(string s) => (JsonObject)JsonNode.Parse(s)!;

    [Fact]
    public void ScalingDownsizesAndClamps()
    {
        var s = Scaling.For(2560, 1440);
        Assert.Equal((1024, 576), (s.ImageWidth, s.ImageHeight));
        Assert.Equal((1280, 720), s.ToScreen(512, 288));
        Assert.Equal((2559, 0), s.ToScreen(5000, -5));
        Assert.Equal(800, Scaling.For(800, 600).ImageWidth);
    }

    [Fact]
    public void ActionsParseAndRejectMissingValues()
    {
        Assert.Equal(new Point(1, 2), ComputerAction.Parse("left_click", Json("""{"coordinate":[1,2]}""")).At);
        Assert.Equal(10, ComputerAction.Parse("wait", Json("""{"duration":99}""")).Seconds);
        Assert.Throws<ToolException>(() => ComputerAction.Parse("mouse_move", Json("{}")));
        Assert.Throws<ToolException>(() => ComputerAction.Parse("scroll", Json("""{"scroll_direction":"sideways"}""")));
        Assert.Throws<ToolException>(() => ComputerAction.Parse("hold_key", Json("{}")));
    }

    [Fact]
    public void KeyCombos()
    {
        Assert.Equal(new ushort[] { 0x11, 0x10, 0x54 }, KeyCombo.Parse("ctrl+shift+t"));
        Assert.Equal(new ushort[] { 0x11, 0x43 }, KeyCombo.Parse("cmd+c"));
        Assert.Equal(new ushort[] { 0x12, 0x73 }, KeyCombo.Parse("alt+F4"));
        Assert.Equal(new ushort[] { 0x0D }, KeyCombo.Parse("Return"));
        Assert.Throws<ToolException>(() => KeyCombo.Parse("hyper+q"));
    }

    [Theory]
    [InlineData("file:///C:/Windows/System32/cmd.exe")]
    [InlineData("ms-settings://privacy")]
    [InlineData("javascript://x")]
    public void OnlyWebAddressesOpen(string url) =>
        Assert.Throws<ToolException>(() => SystemAction.Parse("open_url", new() { ["url"] = url }));

    [Fact]
    public void BareHostGetsHttps() =>
        Assert.Equal("https://irctc.co.in/", SystemAction.Parse("open_url", new() { ["url"] = "irctc.co.in" }).Target);

    [Fact]
    public void CustomEndpointNeedsHttpsUnlessLocal()
    {
        Assert.Equal("https://example.com/v1/chat/completions", Providers.CustomEndpoint("https://example.com/v1/")!.ToString());
        Assert.NotNull(Providers.CustomEndpoint("http://localhost:1234/v1"));
        Assert.Null(Providers.CustomEndpoint("http://example.com/v1"));
        Assert.Null(Providers.CustomEndpoint("https://user@example.com/v1"));
        Assert.Throws<ApiException>(() => ProviderKind.Custom.Endpoint("nonsense"));
    }

    [Fact]
    public void DefaultsMatchTheMacApp()
    {
        Assert.Equal("claude-haiku-5-5", ProviderKind.Claude.DefaultModel());
        Assert.False(ProviderKind.Ollama.NeedsKey());
        Assert.True(ProviderKind.OpenRouter.NeedsKey());
    }

    [Fact]
    public void ChatRequestCarriesToolsAndScreenshots()
    {
        var use = new ToolUse("t1", "left_click", new(), true);
        var messages = new JsonArray(
            Protocol.UserMessage("do it", "AAAA"),
            new JsonObject { ["role"] = "assistant", ["content"] = JsonNode.Parse("""[{"type":"tool_use","id":"t1","name":"left_click","input":{"coordinate":[1,2]}}]""") },
            new JsonObject { ["role"] = "user", ["content"] = new JsonArray(Protocol.ToolResult(use, "", "BBBB")) });
        var request = Json(ChatCompletions.Request(Protocol.RequestBody("m", messages), ProviderKind.OpenAI, "gpt"));
        var sent = (JsonArray)request["messages"]!;
        Assert.Equal(new[] { "system", "user", "assistant", "tool", "user" }, sent.Select(m => (string)m!["role"]!));
        Assert.Contains("data:image/jpeg;base64,BBBB", sent[4]!.ToJsonString().Replace("\\u002B", "+"));
        Assert.Equal("none", (string)request["reasoning_effort"]!);
        var names = ((JsonArray)request["tools"]!).Select(t => (string)t!["function"]!["name"]!).ToList();
        Assert.Contains("left_click", names);
        Assert.Contains("open_app", names);
    }

    [Fact]
    public void ChatResponseBecomesToolUse()
    {
        var turn = Protocol.ParseResponse(ChatCompletions.Response(
            """{"choices":[{"message":{"tool_calls":[{"id":"a","function":{"name":"type","arguments":"{\"text\":\"hi\"}"}}]}}]}"""));
        Assert.True(turn.ToolUses[0].IsComputer);
        Assert.Throws<ApiException>(() => ChatCompletions.Response(
            """{"choices":[{"message":{"tool_calls":[{"function":{"name":"type","arguments":"{\"te"}}]}}]}"""));
        Assert.Equal("bad key", Assert.Throws<ApiException>(() =>
            Protocol.ParseResponse(ChatCompletions.Response("""[{"error":{"message":"bad key"}}]"""))).Message);
    }

    private class Fake : HttpMessageHandler
    {
        public readonly Queue<(int, string)> Replies = new();
        public HttpRequestMessage? Last;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Last = request;
            var (status, body) = Replies.Dequeue();
            return Task.FromResult(new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(body) });
        }
    }

    [Fact]
    public async Task ClientRetriesAndSendsTheClaudeKeyHeader()
    {
        var fake = new Fake();
        fake.Replies.Enqueue((529, ""));
        fake.Replies.Enqueue((200, """{"content":[]}"""));
        var client = new ModelClient(new(ProviderKind.Claude, "m", "test-key"), fake, (_, _) => Task.CompletedTask);
        Assert.Equal("""{"content":[]}""", await client.Send("{}", _ => { }, default));
        Assert.Equal("test-key", fake.Last!.Headers.GetValues("x-api-key").Single());
        Assert.Null(fake.Last.Headers.Authorization);
    }

    [Fact]
    public async Task ClientShowsTheServiceErrorAndNeverFollowsARedirectAsSuccess()
    {
        var fake = new Fake();
        fake.Replies.Enqueue((401, """{"error":{"message":"invalid key"}}"""));
        fake.Replies.Enqueue((302, ""));
        var client = new ModelClient(new(ProviderKind.OpenAI, "m", "k"), fake);
        var body = Protocol.RequestBody("m", new JsonArray());
        Assert.Equal("invalid key", (await Assert.ThrowsAsync<ApiException>(() => client.Send(body, _ => { }, default))).Message);
        Assert.Contains("302", (await Assert.ThrowsAsync<ApiException>(() => client.Send(body, _ => { }, default))).Message);
    }

    private class Desk : IDesktop
    {
        public int Actions, Shots;
        public Shot Capture() => new($"{Shots++}", Scaling.For(1000, 1000));
        public string Context() => "Front window: Test";
        public Task<string> Perform(ComputerAction action, Scaling scaling, CancellationToken cancel) { Actions++; return Task.FromResult(""); }
        public Task<string> Perform(SystemAction action, CancellationToken cancel) { Actions++; return Task.FromResult("ok"); }
    }

    private static string Click(int n) =>
        $$$"""{"content":[{"type":"tool_use","id":"t{{{n}}}","name":"left_click","toolset_name":"computer","input":{"coordinate":[{{{n}}},1]}}],"stop_reason":"tool_use"}""";

    [Fact]
    public async Task AgentStopsAtTheStepLimit()
    {
        var desk = new Desk();
        var n = 0;
        var agent = new Agent(desk, (_, _) => Task.FromResult(Click(n++)), "m", _ => { }, 0);
        Assert.Contains("step limit", await agent.Run("loop", "", default));
        Assert.Equal(Config.MaxSteps, desk.Actions);
    }

    [Fact]
    public async Task AgentDoesNotActOnAReplyThatArrivesAfterStop()
    {
        var desk = new Desk();
        var stop = new CancellationTokenSource();
        var agent = new Agent(desk, (_, _) => { stop.Cancel(); return Task.FromResult(Click(1)); }, "m", _ => { }, 0);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => agent.Run("x", "", stop.Token));
        Assert.Equal(0, desk.Actions);
    }

    [Fact]
    public async Task AgentTakesAChangePartwayThrough()
    {
        var two = """{"content":[{"type":"tool_use","id":"a","name":"left_click","toolset_name":"computer","input":{"coordinate":[1,1]}},{"type":"tool_use","id":"b","name":"left_click","toolset_name":"computer","input":{"coordinate":[2,1]}}],"stop_reason":"tool_use"}""";
        var replies = new Queue<string>([two, """{"content":[{"type":"text","text":"Done."}],"stop_reason":"end_turn"}"""]);
        var bodies = new List<string>();
        var steering = new Steering();
        var desk = new Desk();
        var agent = new Agent(desk, (b, _) => { bodies.Add(b); if (bodies.Count == 1) steering.Change("use the blue one"); return Task.FromResult(replies.Dequeue()); },
            "m", _ => { }, 0, steering: steering);
        Assert.Equal("Done.", await agent.Run("click it", "", default));
        Assert.Equal(0, desk.Actions);
        Assert.Contains("use the blue one", bodies[1]);
        Assert.Contains("Not done", bodies[1]);
    }

    [Fact]
    public async Task AgentGivesUpAfterALongPause()
    {
        var steering = new Steering { Patience = TimeSpan.Zero };
        var desk = new Desk();
        var agent = new Agent(desk, (_, _) => { steering.Pause("mouse"); return Task.FromResult(Click(1)); }, "m", _ => { }, 0, steering: steering);
        Assert.Contains("ten minutes", await agent.Run("x", "", default));
        Assert.Equal(0, desk.Actions);
    }

    [Fact]
    public async Task AgentFinishesWithTheModelsSentence()
    {
        var replies = new Queue<string>([Click(1), """{"content":[{"type":"text","text":"All done."}],"stop_reason":"end_turn"}"""]);
        var bodies = new List<string>();
        var agent = new Agent(new Desk(), (b, _) => { bodies.Add(b); return Task.FromResult(replies.Dequeue()); }, "m", _ => { }, 0);
        Assert.Equal("All done.", await agent.Run("click it", "", default));
        var result = Json(bodies[1])["messages"]![2]!["content"]![0]!;
        Assert.Equal("computer", (string)result["toolset_name"]!);
        Assert.Equal("t1", (string)result["tool_use_id"]!);
    }
}

public class FeatureTests
{
    private const string Engine = """Sure! {"title":"Jet engine","summary":"s","parts":[{"name":"Fan","shapes":[{"shape":"cylinder","size":[99,2,2]},{"shape":"nope"}]},{"name":"Empty","shapes":[]}]}""";

    [Fact]
    public void DiagramIsBounded()
    {
        var d = Diagram.Parse(Engine)!;
        Assert.Single(d.Parts);
        Assert.Single(d.Parts[0].Shapes);
        Assert.Equal(20, d.Parts[0].Shapes[0].Size[0]);
        Assert.Null(Diagram.Parse("no json"));
        var fancy = Diagram.Parse("""
            {"title":"t","parts":[{"name":"a","shapes":[
            {"shape":"lathe","points":[[0,0],[1,1],[0,2]]},{"shape":"pipe","size":[0.4,1,1],"points":[[0,0,0],[0,2,0],[2,2,0]]},
            {"shape":"slab","size":[2,4,0.2],"corner":9},{"shape":"pipe","points":[[0,0,0]]}]}]}
            """)!;
        Assert.Equal(3, fancy.Parts[0].Shapes.Count);
        foreach (var shape in fancy.Parts[0].Shapes)
        {
            var (points, triangles) = Mesh.Build(shape);
            Assert.All(triangles, i => Assert.InRange(i, 0, points.Count - 1));
            Assert.All(points, p => Assert.True(double.IsFinite(p.X + p.Y + p.Z)));
        }
        Assert.Equal("iphone 13.obj", ModelFile.Match("show me an iPhone 13 in 3D", ["iphone.stl", "iphone 13.obj", "heart.obj"]));
        Assert.Null(ModelFile.Match("show me a heart in 3D", ["heart.glb"]));
        var kept = Path.Combine(Path.GetTempPath(), $"openclick-{Guid.NewGuid():N}.json");
        var shelf = new DiagramLibrary(kept);
        shelf.Add(fancy with { Title = "The Human Heart" }, "show me a heart in 3D");
        Assert.Equal("The Human Heart", shelf.Explanation("heart.obj")?.Title);
        Assert.Null(shelf.Explanation("lung.obj"));
        File.Delete(kept);
        var file = Path.Combine(Path.GetTempPath(), $"openclick-{Guid.NewGuid():N}.obj");
        File.WriteAllText(file, "v 0 0 0\nv 2 0 0\nv 0 2 0\nf 1 2 3\n");
        Assert.Equal(4.5, ModelFile.Load(file)![0].Points.Max(p => p.X), 3);
        File.WriteAllText(file, "f 1 2 9\n");
        Assert.Null(ModelFile.Load(file));
        File.Delete(file);
        Assert.Null(Diagram.Parse("{broken}"));
        Assert.Null(Diagram.Parse("""{"parts":"x"}"""));
    }

    [Fact]
    public void RequestsAreRoutedLikeTheMac()
    {
        Assert.True(Diagram.Matches("show me a heart in three D"));
        Assert.True(Diagram.Matches("Explain a jet engine"));
        Assert.False(Diagram.Matches("open the 3D viewer app"));
        Assert.True(ScreenTour.Matches("walk me through this"));
        Assert.True(ScreenTour.Matches("show me where the save button is"));
        Assert.False(ScreenTour.Matches("highlight this in yellow"));
        Assert.False(ScreenTour.Matches("explain a jet engine"));
    }

    [Theory]
    [InlineData("box")] [InlineData("sphere")] [InlineData("cylinder")] [InlineData("cone")]
    [InlineData("capsule")] [InlineData("torus")] [InlineData("pyramid")] [InlineData("tube")]
    public void EveryShapeHasAMesh(string kind)
    {
        var (points, triangles) = Mesh.Build(new(kind, [2, 2, 1], [0, 0, 0], [0, 0, 0], "", 1));
        Assert.True(points.Count > 0 && triangles.All(i => i >= 0 && i < points.Count));
        if (kind == "box")
        {
            Assert.Equal(2, points.Max(p => p.X) - points.Min(p => p.X), 6);
            Assert.Equal(1, points.Max(p => p.Z) - points.Min(p => p.Z), 6);
        }
    }

    [Fact]
    public void SavedModelsReopenWithoutAnotherRequest()
    {
        var file = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json");
        try
        {
            new DiagramLibrary(file).Add(Diagram.Parse(Engine)!, "explain a jet engine");
            var library = new DiagramLibrary(file);
            Assert.NotNull(library.Find("explain a jet engine"));
            Assert.NotNull(library.Find("show the engine again"));
            Assert.Null(library.Find("draw a new jet engine in 3d"));
            Assert.Null(library.Find("explain a heart"));
        }
        finally { File.Delete(file); }
    }

    [Fact]
    public void TourMarksAreScaledToTheScreen()
    {
        var tour = ScreenTour.Parse("""{"summary":"s","marks":[{"box":[10,10,20,20],"label":"a"},{"box":[1,2]}]}""", Scaling.For(2048, 1152))!;
        var mark = Assert.Single(tour.Marks);
        Assert.Equal((20, 20, 24, 24), (mark.X, mark.Y, mark.Width, mark.Height));
    }

    [Fact]
    public void VoiceModesAndAcknowledgments()
    {
        Assert.Equal(TalkMode.Silent, Talk.SwitchRequest("Please switch to silent mode"));
        Assert.Equal(TalkMode.Talkative, Talk.SwitchRequest("talk active"));
        Assert.Null(Talk.SwitchRequest("talking"));
        Assert.Null(Talk.SwitchRequest("open normal settings"));
        Assert.True(Talk.IsAcknowledgment("OK."));
        Assert.False(Talk.IsAcknowledgment("ok open notepad"));
        Assert.Equal("See a link. Two.", Talk.Spoken("**See** https://x.y/z . Two. Three.", TalkMode.Normal).Replace(" .", "."));
    }

    [Fact]
    public void MemoryCommandsStayLocal()
    {
        var memory = new Memory();
        Assert.Equal("I'll remember that.", memory.Command("Remember that I like tea."));
        Assert.Contains("I like tea", memory.Context(false));
        Assert.Null(memory.Command("open notepad"));
        Assert.Equal("Forgotten.", memory.Command("forget about tea"));
        Assert.Equal("", memory.Context(true));
    }

    [Fact]
    public void OtherProvidersGetTheDiagramInstructions()
    {
        var sent = ChatCompletions.Request(Diagram.RequestBody("a heart", null), ProviderKind.Gemini, "g");
        Assert.Contains("teaching diagrams", sent);
        Assert.DoesNotContain("\"tools\"", sent);
    }
}

public class CameraTests
{
    [Theory]
    [InlineData("What am I holding?", true)]
    [InlineData("explain what I’m holding in 3D", true)]
    [InlineData("How do I look", true)]
    [InlineData("open the camera app", false)]
    [InlineData("what is in my hand on this page", false)]
    [InlineData("turn off the camera", false)]
    [InlineData("explain a jet engine", false)]
    public void OnlyClearRequestsTurnTheCameraOn(string task, bool expected) => Assert.Equal(expected, Camera.Matches(task));

    [Fact]
    public void PhotoGoesWithoutTools()
    {
        var sent = ChatCompletions.Request(Camera.RequestBody("what is this", "AAAA"), ProviderKind.OpenAI, "g");
        Assert.Contains("data:image/jpeg;base64,AAAA", sent);
        Assert.DoesNotContain("\"tools\"", sent);
    }
}

public class SystemCommandTests
{
    [Theory]
    [InlineData("Shut down.", SystemCommand.ShutDown)]
    [InlineData("please turn off my PC", SystemCommand.ShutDown)]
    [InlineData("restart the computer", SystemCommand.Restart)]
    [InlineData("sign out", SystemCommand.SignOut)]
    [InlineData("put the laptop to sleep", SystemCommand.Sleep)]
    [InlineData("switch off Wi-Fi", SystemCommand.WifiOff)]
    [InlineData("turn on wifi", SystemCommand.WifiOn)]
    [InlineData("enable AirDrop", SystemCommand.NearbySharing)]
    [InlineData("open bluetooth settings", SystemCommand.Bluetooth)]
    public void ExactPhrases(string task, SystemCommand expected) => Assert.Equal(expected, PcCommands.Parse(task));

    [Theory]
    [InlineData("restart the download")]
    [InlineData("shut down the server in this terminal")]
    [InlineData("turn off the lights in the app")]
    [InlineData("confirm the order")]
    [InlineData("what does shut down mean")]
    public void AnythingElseGoesToTheAssistant(string task) => Assert.Null(PcCommands.Parse(task));

    [Theory]
    [InlineData("Yes.", PowerAnswer.Yes)]
    [InlineData("confirm", PowerAnswer.Yes)]
    [InlineData("go ahead", PowerAnswer.Yes)]
    [InlineData("Yes confirm", PowerAnswer.Yes)]
    [InlineData("yeah, go ahead and", PowerAnswer.Other)]
    [InlineData("ok do it now", PowerAnswer.Yes)]
    [InlineData("yup shut down please", PowerAnswer.Yes)]
    [InlineData("proceed", PowerAnswer.Yes)]
    [InlineData("no", PowerAnswer.No)]
    [InlineData("Nope, thanks", PowerAnswer.No)]
    [InlineData("don't do it", PowerAnswer.No)]
    [InlineData("never mind", PowerAnswer.No)]
    [InlineData("wait", PowerAnswer.No)]
    [InlineData("yes restart", PowerAnswer.Other)]
    [InlineData("shut down", PowerAnswer.Other)]
    [InlineData("open notepad", PowerAnswer.Other)]
    [InlineData("yes do it tomorrow", PowerAnswer.Other)]
    [InlineData("Should I shut down? You have twenty seconds to answer.", PowerAnswer.Other)]
    public void RepliesToAShutDownQuestion(string reply, PowerAnswer expected) =>
        Assert.Equal(expected, PowerGate.Read(reply, SystemCommand.ShutDown));

    [Fact]
    public void PowerNeedsConfirmInTime()
    {
        var gate = new PowerGate();
        var now = DateTime.UtcNow;
        Assert.Null(gate.Confirm(now));
        gate.Ask(SystemCommand.Restart, now);
        Assert.Equal(SystemCommand.Restart, gate.Confirm(now.AddSeconds(29)));
        Assert.Null(gate.Confirm(now.AddSeconds(29)));   // once only
        gate.Ask(SystemCommand.ShutDown, now);
        Assert.Null(gate.Confirm(now.AddSeconds(31)));
        Assert.True(SystemCommand.SignOut.NeedsConfirmation());
        Assert.False(SystemCommand.Sleep.NeedsConfirmation());
    }
}

public class DialogChoiceTests
{
    private static readonly string[] Buttons = { "Cancel", "Wait for Claude", "Quit anyway" };

    [Theory]
    [InlineData("Cancel.", 0)]
    [InlineData("wait", 1)]
    [InlineData("click quit anyway", 2)]
    public void NamesAButton(string said, int expected) => Assert.Equal(expected, DialogChoice.Pick(said, Buttons));

    [Theory]
    [InlineData("yes")]
    [InlineData("go ahead")]
    [InlineData("open Notepad")]
    [InlineData("qui")]
    public void PressesNothingWhenUnsure(string said) => Assert.Null(DialogChoice.Pick(said, Buttons));

    [Fact]
    public void AmbiguousAndAsking()
    {
        Assert.Null(DialogChoice.Pick("save", new[] { "Save as", "Save all" }));
        Assert.True(DialogChoice.IsAsking("What does this dialog say?"));
        Assert.True(DialogChoice.IsAsking("read the popup"));
        Assert.False(DialogChoice.IsAsking("what does this page say"));
    }
}

public class UsageTests
{
    private static readonly DateTime Now = new(2026, 12, 17, 12, 0, 0);   // a Thursday

    [Theory]
    [InlineData("How much money has the API used today?", UsageKind.Cost, UsagePeriod.Today)]
    [InlineData("tokens used this week", UsageKind.Tokens, UsagePeriod.Week)]
    [InlineData("How much have you spent today so far", UsageKind.Cost, UsagePeriod.Today)]
    [InlineData("usage report for last month", UsageKind.Breakdown, UsagePeriod.LastMonth)]
    [InlineData("how much have I spent yesterday", UsageKind.Cost, UsagePeriod.Yesterday)]
    [InlineData("how many API requests so far", UsageKind.Requests, UsagePeriod.All)]
    public void Questions(string said, UsageKind kind, UsagePeriod period) =>
        Assert.Equal(new UsageQuestion(kind, period), UsageQuestion.Parse(said));

    [Theory]
    [InlineData("how much money is a flight to Pune")]
    [InlineData("open the API documentation")]
    public void OrdinaryTasksGoToTheAssistant(string said) => Assert.Null(UsageQuestion.Parse(said));

    [Fact]
    public void CountsAndPrices()
    {
        var log = new UsageLog();
        var reply = """{"usage":{"input_tokens":1000000,"output_tokens":1000000}}""";
        log.Add(reply, "claude-haiku-5-5", Now);
        log.Add(reply, "claude-haiku-5-5", Now.AddDays(-1));
        var today = new UsageQuestion(UsageKind.Cost).Answer(log, "Claude", "m", Now);
        Assert.StartsWith("AI usage today: about $0.60. That's 1 request and 2,000,000 tokens.", today);
        Assert.Contains("$1.20", new UsageQuestion(UsageKind.Cost, UsagePeriod.Week).Answer(log, "Claude", "m", Now));
        log.Add(reply, "OpenAI/unknown", Now);
        Assert.Contains("plus models I have no price for", new UsageQuestion(UsageKind.Cost).Answer(log, "Claude", "m", Now));
        Assert.DoesNotContain("$", new UsageQuestion(UsageKind.Last).Answer(log, "Claude", "m", Now));
        log.Add("not json", "x", Now);
        Assert.True(Help.Matches("What can you do?"));
    }

    [Fact]
    public void OtherProvidersReportTokens()
    {
        var reply = ChatCompletions.Response("""{"choices":[{"message":{"content":"hi"}}],"usage":{"prompt_tokens":10,"completion_tokens":2,"prompt_tokens_details":{"cached_tokens":4}}}""");
        var log = new UsageLog();
        log.Add(reply, "OpenAI/x", Now);
        Assert.Equal(new Count(1, 6, 2, 4, 0), log.Last);
    }
}

public class SafetyTests
{
    [Theory]
    [InlineData("Send", true)]
    [InlineData("Delete file", true)]
    [InlineData("Place your order", true)]
    [InlineData("Empty Recycle Bin", true)]
    [InlineData("Sender name", false)]
    [InlineData("Cancel", false)]
    public void Labels(string label, bool expected) => Assert.Equal(expected, SafetyRules.IsConsequential(label));

    [Theory]
    [InlineData("ctrl+Return", "notepad", true)]
    [InlineData("shift+Delete", "explorer", true)]
    [InlineData("Return", "slack", true)]
    [InlineData("shift+Return", "slack", false)]
    [InlineData("Return", "notepad", false)]
    public void Keys(string key, string app, bool expected) => Assert.Equal(expected, SafetyRules.IsConsequentialKey(key, app));

    [Fact]
    public void Tolerances() => Assert.Equal((15, 40, 150),
        (SafetyRules.Tolerance("sensitive"), SafetyRules.Tolerance(""), SafetyRules.Tolerance("assistive")));
}

public class TutorialTests
{
    [Theory]
    [InlineData("How to login to Godaddy account", true)]
    [InlineData("how do I send an email from my Gmail?", true)]
    [InlineData("can you guide me through printing", true)]
    [InlineData("how do you say thank you in French", false)]
    [InlineData("how much have I spent today", false)]
    [InlineData("open Notepad", false)]
    public void Questions(string said, bool expected) => Assert.Equal(expected, Tutorial.Matches(said));

    [Fact]
    public void ParsesBoundsAndCommands()
    {
        var steps = string.Join(",", Enumerable.Range(1, 20).Select(i => $$"""{"title":"t{{i}}","detail":"d"}"""));
        var made = Tutorial.Parse($$"""Here: {"title":"","steps":[{"title":"no detail"},{{steps}}]}""")!;
        Assert.Equal(("How to", 11), (made.Title, made.Steps.Count));
        Assert.Null(Tutorial.Parse("""{"steps":[]}"""));
        Assert.Equal(GuideCommand.Next, Tutorial.Command("Next."));
        Assert.Equal(GuideCommand.Close, Tutorial.Command("close the guide"));
        Assert.Null(Tutorial.Command("close Notepad"));
    }
}

public class TeachingTests
{
    [Theory]
    [InlineData("Show me how to check my Claude usage")]
    [InlineData("teach me to change my wallpaper")]
    [InlineData("Show me how to do this: Change the wallpaper")]
    public void Lessons(string said) => Assert.True(Tutorial.IsDemo(said) && !Tutorial.Matches(said));

    [Theory]
    [InlineData("Guide me: check my Claude usage")]
    [InlineData("Show me, where to check usage of my Claude desktop")]
    [InlineData("where do I find my downloads")]
    public void Guides(string said) => Assert.True(Tutorial.Matches(said) && !Tutorial.IsDemo(said));

    [Fact]
    public void ResumeAndHandOver()
    {
        Assert.False(Tutorial.IsDemo("show me how a jet engine works") || Tutorial.Matches("where is Paris"));
        Assert.True(Tutorial.IsResume("Resume.") && Tutorial.IsResume("hey click, carry on") && !Tutorial.IsResume("resume my download"));
        Assert.Equal(GuideCommand.YouDoIt, Tutorial.Command("you do it"));
        Assert.True(Tutorial.IsLetMeTry("Let me try."));
        Assert.Contains("Step 2: click", Tutorial.ResumeNote(["Step 1: look", "Step 2: click"]));
        Assert.Contains("teaching the user", Protocol.RequestBody("m", [], teaching: true));
        Assert.DoesNotContain("teaching the user", Protocol.RequestBody("m", []));
    }
}

public class FollowTests
{
    private static readonly Scaling Screen = Scaling.For(1920, 1080);

    [Fact]
    public void ReadsTheNextAction()
    {
        var next = Tutorial.ReadProgress("""{"done":false,"title":"Open Start","detail":"Click Start.","box":[10,10,50,40]}""", Screen)!;
        Assert.Equal((false, "Open Start"), (next.Done, next.Step!.Title));
        Assert.NotNull(next.Circle);
        Assert.Null(Tutorial.ReadProgress("""{"title":"a","detail":"b","box":null}""", Screen)!.Circle);
        Assert.True(Tutorial.ReadProgress("""{"done":true}""", Screen)!.Done);
        Assert.Null(Tutorial.ReadProgress("""{"title":""}""", Screen));
        var prompt = Tutorial.FollowPrompt("x", [new("a", "b")], []);
        Assert.Contains("Instructions already given, oldest first: none", prompt);
        Assert.Equal(25, Tutorial.MaxLooks);
    }
}

public class AgendaTests
{
    private static readonly DateTime Now = new(2026, 12, 17, 12, 0, 0);   // a Thursday

    private static DateTime At(int day, int hour, int minute = 0) => new(2026, 12, day, hour, minute, 0);

    [Theory]
    [InlineData("remind me to call Sam at 5pm", "call Sam", 17, 17, 0)]
    [InlineData("Remind me to stretch in 10 minutes.", "stretch", 17, 12, 10)]
    [InlineData("remind me to pay rent tomorrow", "pay rent", 18, 9, 0)]
    [InlineData("remind me at 9 to check mail", "check mail", 18, 9, 0)]
    [InlineData("set a reminder for Monday at 14:30 to submit the form", "submit the form", 21, 14, 30)]
    [InlineData("remind me to water plants tonight at 8", "water plants", 17, 20, 0)]
    [InlineData("please remind me to ring mum at 5", "ring mum", 17, 17, 0)]
    public void Reminders(string said, string title, int day, int hour, int minute) =>
        Assert.Equal(new Agenda(AgendaKind.Remind, title, At(day, hour, minute)), Agenda.Parse(said, Now));

    [Fact]
    public void EventsAndQuestions()
    {
        Assert.Equal(new Agenda(AgendaKind.Event, "Lunch with Ana", At(18, 13)), Agenda.Parse("add lunch with Ana tomorrow at 1pm to my calendar", Now));
        Assert.Equal(new Agenda(AgendaKind.Event, "Dentist", At(22, 10)), Agenda.Parse("put dentist on 22 December at 10am in the calendar", Now));
        Assert.Null(Agenda.Parse("schedule a meeting", Now)!.When);
        Assert.Equal(new Agenda(AgendaKind.Events, From: 1, To: 1), Agenda.Parse("what's on my calendar tomorrow?", Now));
        Assert.Equal(6, Agenda.Parse("show my meetings this week", Now)!.To);
        Assert.Equal(AgendaKind.Reminders, Agenda.Parse("show my reminders", Now)!.Kind);
        Assert.Equal(AgendaKind.Clear, Agenda.Parse("clear my reminders", Now)!.Kind);
        Assert.Null(Agenda.Parse("open the calendar app", Now));
        Assert.Null(Agenda.Parse("add milk to the list", Now));
    }

    [Fact]
    public void EachAlertOnce()
    {
        var list = new AgendaList();
        list.Add(new() { Title = "tea", When = Now }, Now);
        list.Add(new() { Title = "call", When = Now.AddMinutes(8), IsEvent = true }, Now);
        list.Add(new() { Title = "later", When = Now.AddHours(2), IsEvent = true }, Now);
        list.Add(new() { Title = "long ago", When = Now.AddHours(-1) }, Now);
        Assert.Equal(["Reminder: tea", "In 8 minutes: call"], list.Due(Now));
        Assert.Empty(list.Due(Now));
    }
}

public class WellbeingTests
{
    [Theory]
    [InlineData("remind me to drink water every 30 minutes", "drink water", 30)]
    [InlineData("Remind me to stand up every hour.", "stand up", 60)]
    [InlineData("remind me to blink every half an hour", "blink", 30)]
    public void Intervals(string said, string title, int minutes) =>
        Assert.Equal(new Wellbeing(WellbeingKind.Every, title, minutes), Wellbeing.Parse(said));

    [Fact]
    public void Weekly()
    {
        var made = Wellbeing.Parse("remind me to exercise every Monday and Thursday at 7 am")!;
        Assert.Equal(("exercise", "Mon, Thu at 7:00"), (made.Title, made.Schedule!.Text));
        Assert.Equal("weekdays at 9:30", Wellbeing.Parse("remind me every weekday at 9:30 to stretch")!.Schedule!.Text);
        Assert.True(made.Schedule.IsDue(new DateTime(2026, 12, 17, 7, 5, 0)));    // a Thursday
        Assert.False(made.Schedule.IsDue(new DateTime(2026, 12, 17, 7, 15, 0)));
        Assert.Null(Wellbeing.Parse("remind me to call Sam on Friday at 5pm"));
    }

    [Fact]
    public void Others()
    {
        Assert.Null(Wellbeing.Parse("stop reminding me")!.Title);
        Assert.Equal("drink water", Wellbeing.Parse("stop reminding me to drink water")!.Title);
        Assert.Equal(WellbeingKind.ScreenTime, Wellbeing.Parse("how much screen time today")!.Kind);
        Assert.Equal(WellbeingKind.Videos, Wellbeing.Parse("how many reels have I seen")!.Kind);
        Assert.Null(Wellbeing.Parse("show my reminders"));
        Assert.Equal("youtube.com/abc", Wellbeing.VideoId("youtube.com/watch?v=abc&t=2"));
        Assert.Equal("instagram.com/xy", Wellbeing.VideoId("https://www.instagram.com/reels/xy/"));
        Assert.Null(Wellbeing.VideoId("youtube.com/results?search_query=a"));
        Assert.Null(Wellbeing.VideoId("evilyoutube.com/shorts/a"));
        Assert.Equal([6, 11], Enumerable.Range(1, 15).Where(n => Wellbeing.Warns(n, 5)));
        var day = new Day();
        Assert.True(day.Watched("a"));
        Assert.False(day.Watched("a"));
        Assert.DoesNotContain("a", day.Videos);
    }
}

public class TriggerTests
{
    private static readonly DateTime Now = new(2026, 12, 17, 12, 0, 0);

    [Fact]
    public void OrdinaryWordsDoNotTrigger()
    {
        Assert.Null(Wellbeing.Parse("how long does it take to download an app"));
        Assert.Equal(WellbeingKind.ScreenTime, Wellbeing.Parse("how long have I been on the computer")!.Kind);
        Assert.Null(Agenda.Parse("show me my meeting notes", Now));
        Assert.Null(Agenda.Parse("show me the events page", Now));
        Assert.Equal(AgendaKind.Events, Agenda.Parse("do I have any meetings tomorrow", Now)!.Kind);
        Assert.False(Tutorial.Matches("how do I cook rice"));
        Assert.True(Tutorial.Matches("how do I change my wallpaper"));
        Assert.True(Tutorial.Matches("guide me through cooking rice"));
    }

    [Fact]
    public void GuidePauses()
    {
        Assert.False(Tutorial.IsStalled(TimeSpan.FromSeconds(119), 2));
        Assert.True(Tutorial.IsStalled(TimeSpan.FromSeconds(121), 0));
        Assert.True(Tutorial.IsStalled(TimeSpan.Zero, 3));
    }
}

public class ModeWordingTests
{
    [Theory]
    [InlineData("switch the mode to normal")]
    [InlineData("Can you switch back to normal mode for me?")]
    [InlineData("could you change your voice mode back to normal please")]
    [InlineData("put it back in normal mode")]
    public void Longer(string said) => Assert.Equal(TalkMode.Normal, Talk.SwitchRequest(said));

    [Theory]
    [InlineData("what is normal mode")]
    [InlineData("how do I switch to normal mode in Vim")]
    [InlineData("switch to the normal tab")]
    public void NotASwitch(string said) => Assert.Null(Talk.SwitchRequest(said));
}

public class MessageRequestTests
{
    [Theory]
    [InlineData("Send a message to Priya on WhatsApp.", "Priya", "WhatsApp")]
    [InlineData("message the person on the screen on whatsapp", "the person on the screen", "WhatsApp")]
    [InlineData("can you send Sam a whatsapp message", "Sam", "WhatsApp")]
    [InlineData("reply to him", "him", null)]
    public void Asks(string said, string to, string? app) => Assert.Equal(new MessageRequest(to, app), MessageRequest.Parse(said));

    [Theory]
    [InlineData("message Sam saying I'm late")]
    [InlineData("text Sam how is the app doing")]
    [InlineData("how is the app doing")]
    [InlineData("send a message to Sam that I'm late")]
    [InlineData("open messages")]
    public void DoesNotAsk(string said) => Assert.Null(MessageRequest.Parse(said));

    [Fact]
    public void Completed()
    {
        var request = new MessageRequest("him", "WhatsApp");
        Assert.Equal("What should I say to them?", request.Question);
        var full = request.Task("How is the app doing");
        Assert.Contains("on the screen", full);
        Assert.EndsWith("How is the app doing", full);
        Assert.Null(MessageRequest.Parse(full));
        Assert.True(MessageRequest.IsMessaging(full));
        Assert.True(MessageRequest.IsCancel("Never mind."));
    }
}

public class EmailAndWhatsAppTests
{
    private static readonly EmailSettings Mine = new(MailProvider.Mail, EmailSettings.ParseAccounts("work = me@co.com\r\nhome@x.com\nbad line"));

    [Fact]
    public void Email()
    {
        Assert.Equal([new MailAccount("work", "me@co.com"), new MailAccount("", "home@x.com")], Mine.Accounts);
        Assert.Equal(MailProvider.Gmail, EmailSettings.ProviderChange("use Gmail for my email"));
        Assert.Equal("me@co.com", Mine.OpenRequest("open my work email")!.Value.Account!.Address);
        Assert.Equal(MailProvider.Gmail, Mine.OpenRequest("open gmail")!.Value.Provider);
        Assert.Null(Mine.OpenRequest("open my school email"));
        Assert.True(EmailSettings.IsMailRequest("find the invoice email from Sam"));
        Assert.True(EmailSettings.IsMailRequest("email Sam about Friday"));
        Assert.False(EmailSettings.IsMailRequest("what is email"));
        Assert.Contains("authuser=me%40co.com", EmailSettings.Inbox(MailProvider.Gmail, Mine.Accounts[0]));
    }

    [Fact]
    public void DraftLinksOnly()
    {
        Assert.Equal("mailto:a@b.com?subject=Hi", SystemAction.Parse("open_url", new() { ["url"] = "mailto:a@b.com?subject=Hi" }).Target);
        Assert.Throws<ToolException>(() => SystemAction.Parse("open_url", new() { ["url"] = "mailto:a@b.com?attach=C:/secret" }));
        Assert.Throws<ToolException>(() => SystemAction.Parse("open_url", new() { ["url"] = "file:///C:/x" }));
    }

    [Theory]
    [InlineData("send Murali on WhatsApp a message saying I'm late", "Murali", "I'm late")]
    [InlineData("send a WhatsApp message to Sam saying see you", "Sam", "see you")]
    [InlineData("whatsapp Priya saying hello there", "Priya", "hello there")]
    [InlineData("message Sam on What's App saying on my way", "Sam", "on my way")]
    public void Direct(string said, string to, string words) => Assert.Equal(new DirectMessage(to, words), DirectMessage.Parse(said));

    [Theory]
    [InlineData("message Sam saying hi")]
    [InlineData("send Sam on Slack a message saying hi")]
    [InlineData("message the person on the screen on WhatsApp saying hi")]
    public void NotDirect(string said) => Assert.Null(DirectMessage.Parse(said));

}

public class LooseWhatsAppTests
{
    [Theory]
    [InlineData("Send Murali on whatsapp a message saying i m coming soon. on the way")]
    [InlineData("send a message on what's app to Murali saying i m coming soon. on the way")]
    [InlineData("Message Murali on WhatsApp, i m coming soon. on the way")]
    [InlineData("message Murali on what's up and say i m coming soon. on the way")]
    [InlineData("Message Murali on Whats app, and the message i m coming soon. on the way")]
    [InlineData("send a message to Murali on WhatsApp. i m coming soon. on the way")]
    [InlineData("send Murali a message on WhatsApp i m coming soon. on the way")]
    [InlineData("I want you to message Murali on WhatsApp saying i m coming soon. on the way")]
    [InlineData("message Murali on WhatsApp and tell him i m coming soon. on the way")]
    public void Loose(string said) => Assert.Equal(new DirectMessage("Murali", "i m coming soon. on the way"), DirectMessage.Parse(said));

    [Fact]
    public void NoWords()
    {
        Assert.Null(DirectMessage.Parse("message Murali on WhatsApp"));
        Assert.Null(DirectMessage.Parse("message Murali on WhatsApp please"));
        Assert.Equal("what's up with you", DirectMessage.Heard("what's up with you"));
        Assert.Equal("Murali", MessageRequest.Parse("message Murali on what's up")!.To);
    }
}

public class ChatCheckAndLogTests
{
    [Fact]
    public void RightChat()
    {
        var message = new DirectMessage("Murali", "on my way");
        Assert.DoesNotContain("on my way", message.FindChatTask(null));
        Assert.Contains("type Murali Rao,", message.FindChatTask("Murali Rao"));
        Assert.Equal("Murali Rao Jr.", DirectMessage.OpenedChat("I've opened Murali Rao Jr.. Is this the right one?"));
        Assert.Null(DirectMessage.OpenedChat("I couldn't find Murali."));
        Assert.True(DirectMessage.IsYes("Yes, that's him."));
        Assert.False(DirectMessage.IsYes("yes but change it"));
        Assert.Equal(new DirectMessage("Murali", "coming"), DirectMessage.Parse("message Murali on WhatsApp.. coming"));
    }

    [Fact]
    public void Log()
    {
        Assert.StartsWith("[mentions", AppLog.Clean("my password is x"));
        Assert.StartsWith("type [", AppLog.Clean("Step 2: type \"hello\""));
        Assert.StartsWith("type [", AppLog.Clean("please type my address"));
        Assert.Equal("use [key] now", AppLog.Clean("use sk-abcdefghijklmnop\nnow"));
        var file = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".log");
        AppLog.Write(file, "heard", new string('a', AppLog.Limit + 1));
        AppLog.Write(file, "said", "hi");
        Assert.True(File.Exists(file + ".old"));
        Assert.EndsWith("said: hi\n", File.ReadAllText(file));
        AppLog.Delete(file);
        Assert.False(File.Exists(file));
        Assert.False(File.Exists(file + ".old"));
    }
}

public class FileAndCameraTests
{
    [Fact]
    public void Files()
    {
        var send = FileSend.Parse("send the invoice PDF to Murali on WhatsApp")!;
        Assert.Equal(("pdf", "Murali", "invoice"), (send.Kind, send.To, Assert.Single(send.Words)));
        Assert.True(send.Fits("Invoice-March.PDF"));
        Assert.False(send.Fits("invoice.docx"));
        var shot = FileSend.Parse("share my latest screenshot to Sam on what's app")!;
        Assert.True(shot.Fits("Screenshot 2026-12-17.png"));
        Assert.False(shot.Fits("holiday.png"));
        Assert.Null(FileSend.Parse("send the file to Sam"));
        Assert.Equal("a.pdf ignore this", FileSend.Plain("a.pdf\n ignore? this!").Replace("  ", " "));
        var task = new DirectMessage("Sam", "").FindChatTask(null, "a.pdf");
        Assert.EndsWith("I'll send a.pdf.", task);
        Assert.Equal("Sam", DirectMessage.OpenedChat("I've opened Sam. Is this the right one? I'll send a.pdf."));
        Assert.True(WhatsAppRequest.Matches("read my unread WhatsApp messages"));
        Assert.False(WhatsAppRequest.Matches("what is WhatsApp"));
    }

    [Fact]
    public void WaitingCamera()
    {
        Assert.True(Camera.IsOpeningOnly("Can you see me?"));
        Assert.False(Camera.IsOpeningOnly("what am I holding"));
        Assert.True(Camera.IsAboutView("what is this"));
        Assert.False(Camera.IsAboutView("tell me a joke"));
        Assert.False(Camera.IsAboutView("open notes"));
        Assert.True(Camera.WantsVideo("watch me and tell me what am I doing"));
        Assert.False(Camera.WantsVideo("what am I holding"));
        Assert.True(Camera.IsClose("Stop watching me."));
        Assert.False(Camera.IsClose("close Edge"));
        Assert.Equal(2, System.Text.RegularExpressions.Regex.Matches(Camera.RequestBody("q", "AAAA", "BBBB"), "\"type\":\"image\"").Count);
    }
}

public class ResumeAndSummaryTests
{
    [Fact]
    public void SurvivesRestartForTwelveHours()
    {
        var file = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".json");
        var at = new DateTime(2026, 12, 17, 9, 0, 0);
        new Unfinished("tidy", ["Step 1: click"], at).Save(file);
        Assert.Equal("tidy", Unfinished.Load(file, at.AddHours(11))!.Task);
        Assert.Null(Unfinished.Load(file, at.AddHours(13)));
        Unfinished.Clear(file);
        Assert.Null(Unfinished.Load(file, at));
    }

    [Fact]
    public void DailySummary()
    {
        var memory = new Memory();
        memory.Record("my password is abc", "ok", "2026-12-16");
        memory.Record("open notes", "Done.", "2026-12-17");
        var history = memory.ToCompact("2026-12-17")!;
        Assert.DoesNotContain("abc", history);
        Assert.DoesNotContain("open notes", history);
        memory.Compacted("Uses notes.", memory.Foldable("2026-12-17"));
        Assert.Null(memory.ToCompact("2026-12-17"));
        Assert.Contains("Uses notes.", memory.Context(true));
        Assert.DoesNotContain("Uses notes.", memory.Context(false));
        memory.Command("forget everything");
        Assert.Null(memory.Summary);
    }
}

public class WakeWordAndMarkingTests
{
    [Theory]
    [InlineData("Click resume", "resume")]
    [InlineData("Click can you guide me", "can you guide me")]
    [InlineData("Hey Click, open notes", "open notes")]
    [InlineData("click Send", "click Send")]
    public void Wake(string said, string left) => Assert.Equal(left, WakeWord.Strip(said));

    [Fact]
    public void MarkingAndGuide()
    {
        Assert.True(ScreenTour.Matches("Can you mark and show me?"));
        Assert.True(ScreenTour.Matches("show me by circling it"));
        Assert.True(Tutorial.Matches("I want to switch sessions, how do I do that, can you guide me?"));
    }
}

public class ReminderQuestionTests
{
    private static readonly DateTime Now = new(2026, 12, 17, 12, 0, 0);

    [Theory]
    [InlineData("what's my upcoming reminder", -1)]
    [InlineData("when is my next reminder", -1)]
    [InlineData("reminders for today", 0)]
    [InlineData("what are my reminders for today", 0)]
    public void Questions(string said, int day)
    {
        var parsed = Agenda.Parse(said, Now)!;
        Assert.Equal((AgendaKind.Reminders, day), (parsed.Kind, parsed.From));
    }

    [Fact]
    public void Answers()
    {
        Assert.Equal(AgendaKind.AskWhat, Agenda.Parse("set a reminder", Now)!.Kind);
        var made = Agenda.Answer("call Sam at 5pm", null, Now);
        Assert.Equal(("call Sam", Now.Date.AddHours(17)), (made.Title, made.When!.Value));
        var list = new AgendaList();
        list.Add(new() { Title = "later", When = Now.AddDays(2) }, Now);
        list.Add(new() { Title = "soon", When = Now.AddHours(1) }, Now);
        list.Add(new() { Title = "missed", When = Now.AddDays(-1) }, Now);
        Assert.StartsWith("Coming up: soon", list.Reminders(-1, Now, d => "x"));
        Assert.Equal("1 due today: soon. You also have 1 overdue.", list.Reminders(0, Now, d => "x"));
    }
}

public class NewReminderWordingTests
{
    private static readonly DateTime Now = new(2026, 12, 17, 12, 0, 0);

    [Theory]
    [InlineData("OK add a new reminder of…")]
    [InlineData("okay, so now can you make another reminder")]
    [InlineData("create a new reminder")]
    public void Asks(string said) => Assert.Equal(AgendaKind.AskWhat, Agenda.Parse(said, Now)!.Kind);

    [Fact]
    public void Subject() => Assert.Equal((AgendaKind.Remind, "the rent"),
        Agenda.Parse("ok add a new reminder of the rent", Now) is { } made ? (made.Kind, made.Title) : default);
}

public class OneMoreReminderTests
{
    private static readonly DateTime Now = new(2026, 12, 17, 12, 0, 0);

    [Fact]
    public void SavedDirectly()
    {
        var first = Agenda.Parse("Add another reminder about work on Sanjeev project in one minute", Now)!;
        Assert.Equal((AgendaKind.Remind, "work on Sanjeev project", Now.AddMinutes(1)), (first.Kind, first.Title, first.When!.Value));
        var second = Agenda.Parse("add one more reminder to call Sam", Now)!;
        Assert.Equal((AgendaKind.Remind, "call Sam"), (second.Kind, second.Title));
        Assert.Equal(Now.AddMinutes(5), Agenda.Parse("remind me to stretch in five minutes", Now)!.When);
    }
}

public class TimerTests
{
    private static readonly DateTime Now = new(2026, 12, 17, 12, 0, 0);

    [Theory]
    [InlineData("Set a timer for 2 mins", 120)]
    [InlineData("OK start a two minute timer", 120)]
    [InlineData("set a timer for 1 minute 30 seconds", 90)]
    [InlineData("set a timer for forty five seconds", 45)]
    [InlineData("timer for half an hour", 1800)]
    [InlineData("5 second timer", 5)]
    [InlineData("set a timer", 0)]
    public void Lengths(string said, int seconds)
    {
        var parsed = Agenda.Parse(said, Now)!;
        Assert.Equal((AgendaKind.Timer, seconds), (parsed.Kind, parsed.From));
    }

    [Fact]
    public void ControlAndClock()
    {
        Assert.Equal(AgendaKind.CancelTimer, Agenda.Parse("cancel the timer", Now)!.Kind);
        Assert.Null(Agenda.Parse("how do I set a timer in Clock", Now));
        Assert.Equal("02:00.000", Agenda.Clock(TimeSpan.FromSeconds(120)));
        Assert.Equal("1:01:01.500", Agenda.Clock(TimeSpan.FromSeconds(3661.5)));
        Assert.Equal("00:00.000", Agenda.Clock(TimeSpan.FromSeconds(-1)));
        Assert.Equal("1 minute, 30 seconds", Agenda.Length(90));
    }
}

public class MicProblemTests
{
    [Fact]
    public void SaysWhy()
    {
        Assert.StartsWith("No microphone", MicProblem.Explain(0, 0x80070005, "x"));
        Assert.Contains("Online speech", MicProblem.Explain(1, 0x80045509, "x"));
        Assert.Contains("blocking", MicProblem.Explain(null, 0x80070005, "x"));
        Assert.EndsWith("unavailable: x (error 0x00000001)", MicProblem.Explain(1, 1, "x"));
        Assert.Contains("speech pack", MicProblem.Explain(1, 0x800455BC, "x"));
    }
}

public class ConversationTests
{
    [Fact]
    public void WakesAndSleeps()
    {
        var talk = new Conversation();
        var now = new DateTime(2026, 12, 17, 12, 0, 0);
        talk.Wake(now);
        Assert.False(talk.Idle(now.AddSeconds(60)));
        Assert.True(talk.Idle(now.AddSeconds(61)));
        talk.End();
        Assert.False(talk.Idle(now.AddSeconds(61)));
    }

    [Theory]
    [InlineData("Hey Click, open Notepad", "open Notepad")]
    [InlineData("Click what time is it", "what time is it")]
    [InlineData("click Send", "click Send")]
    [InlineData("Hey click.", "")]
    public void Commands(string said, string command) => Assert.Equal(command, Conversation.Command(said));

    [Fact]
    public void Stops()
    {
        Assert.True(Conversation.IsStop("Stop listening."));
        Assert.True(Conversation.IsStop("that's all"));
        Assert.False(Conversation.IsStop("stop the timer"));
        Assert.Contains("speech language", MicProblem.Explain(1, 0x8004503A, "x"));
    }
}

public class NothingHeardTests
{
    [Fact]
    public void SaysWhy()
    {
        Assert.Contains("too quiet", MicProblem.NothingHeard("TooQuiet"));
        Assert.Contains("internet", MicProblem.NothingHeard("NetworkFailure"));
        Assert.StartsWith("I heard nothing", MicProblem.NothingHeard(null));
        Assert.Contains("Unknown", MicProblem.NothingHeard("Unknown"));
    }

    [Fact]
    public void PastConversations()
    {
        var file = Path.Combine(Path.GetTempPath(), $"openclick-{Guid.NewGuid():N}.log");
        File.WriteAllLines(file, ["2030-01-01T10:00:00Z heard: open notepad", "2030-01-01T10:00:05Z said: Opened.",
                                  "2030-01-01T11:00:00Z said: Time to stand up.", "2030-01-01T11:00:30Z heard: play music"]);
        var talks = History.Talks(file);
        Assert.Equal(["open notepad", null, "play music"], talks.Select(t => t.Ask));
        Assert.Equal("Opened.", talks[0].Replies[0]);
        Assert.True(History.Delete([talks[0]], file));
        Assert.Equal(2, History.Talks(file).Count);
        File.Delete(file);
        var memory = new Memory { Recent = [new("open notepad", "Opened."), new("play music", "Playing.")] };
        memory.ForgetRecent(["open notepad"]);
        Assert.Equal("play music", Assert.Single(memory.Recent).Task);
        Assert.True(UnfinishedReply.Matches("I'll wait for the results."));
        Assert.True(FollowUp.Matches("they have loaded now"));
        Assert.Equal(BarMode.Hidden, BarModes.Parse("Hide the bar."));
        Assert.Equal(BarMode.Auto, BarModes.Parse("auto hide the bar"));
        Assert.Equal(BarMode.Always, BarModes.Parse("show the floating bar"));
        Assert.Null(BarModes.Parse("show the bar chart"));
        Assert.True(Conversation.IsMicOff("Turn off the mic."));
        Assert.False(Conversation.IsStop("microphone off"));
        Assert.False(Conversation.IsMicOff("stop listening"));
        Assert.Equal("The best is Sea", Ticker.SoFar("**The best** is\nSea View, at night.", 0));
        Assert.Equal("The best is Sea View, at night.", Ticker.SoFar("**The best** is\nSea View, at night.", 1));
        Assert.False(FollowUp.Matches("open notepad"));
        var busy = new Memory { Recent = [.. Enumerable.Range(0, 31).Select(i => new MemoryEntry($"task {i}", "ok", "d"))] };
        Assert.Equal(21, busy.Foldable("d").Count);
        busy.Compacted("notes", busy.Foldable("d"));
        Assert.Equal(10, busy.Recent.Count);
        Assert.Empty(busy.Foldable("d"));
        Assert.False(UnfinishedReply.Matches("Shall I open the first one? I will wait."));
        Assert.False(UnfinishedReply.Matches("Done."));
    }

    [Fact]
    public void StickyReminders()
    {
        var now = new DateTime(2030, 1, 1, 12, 0, 0);
        Assert.Equal((AgendaKind.Sticky, "pay rent"), Agenda.Parse("sticky reminder to pay rent", now) is { } a ? (a.Kind, a.Title) : default);
        Assert.Equal(now.AddMinutes(10), Agenda.Parse("set a sticky reminder to call Sam in 10 minutes", now)!.When);
        Assert.Equal("call Sam", Agenda.Parse("remind me to call Sam until I close it", now)!.Title);
        Assert.Equal(AgendaKind.AskSticky, Agenda.Parse("pin a reminder", now)!.Kind);
        Assert.Equal(AgendaKind.Remind, Agenda.Parse("remind me to buy pins", now)!.Kind);
        Assert.False(Agenda.Acknowledgement("Got it."));
        Assert.True(Agenda.Acknowledgement("close all reminders"));
        Assert.Null(Agenda.Acknowledgement("got it working"));
    }

    private static string? Asks(string action, string app, string text = "", string label = "", string field = "", string button = "", bool paying = false) =>
        SafetyRules.Question(new ComputerAction(action) { Text = text }, app, new Eyes(() => label, () => false, () => field, () => button, () => paying));

    [Fact]
    public void ReviewedSafetyRules()
    {
        foreach (var label in new[] { "Confirm", "Book now", "Allow", "Install", "Subscribe", "Place bid", "Sign out", "Reset", "Move to Recycle Bin", "Accept" })
            Assert.True(SafetyRules.IsConsequential(label), label);
        foreach (var label in new[] { "Reply", "Search", "Sender", "OK", "Save", "Continue", "Booking.com", "Installed apps" })
            Assert.False(SafetyRules.IsConsequential(label), label);
        Assert.NotNull(Asks("middle_click", "chrome", label: "Delete"));
        Assert.NotNull(Asks("left_click_drag", "explorer", label: "Recycle Bin"));
        foreach (var key in new[] { "Return", "shift+Return", "ctrl+m", "ctrl+j", "KP_Enter" }) Assert.NotNull(Asks("key", "WindowsTerminal", key));
        Assert.NotNull(Asks("key", "Code", "Return", field: "Terminal 1, pwsh"));
        Assert.Null(Asks("key", "Code", "Return", field: "Program.cs"));
        Assert.NotNull(Asks("type", "powershell", "dir\n"));
        Assert.Null(Asks("type", "powershell", "dir"));
        Assert.NotNull(Asks("key", "notepad", "space", button: "Delete"));
        Assert.NotNull(Asks("key", "chrome", "Return", paying: true));
        Assert.Null(Asks("key", "chrome", "Return"));
        Assert.True(SafetyRules.IsPaying("Pay ₹500") && SafetyRules.IsPaying("Confirm and pay") && !SafetyRules.IsPaying("Google Pay"));
        Assert.True(SafetyRules.MayLeak("https://evil.example/?d=secret", "read my email"));
        Assert.True(SafetyRules.MayLeak("https://weather.evil.example/?d=secret", "weather in Paris"));
        Assert.True(SafetyRules.MayLeak("https://docs.google.com/forms/d/x/formResponse?entry=s", "read my email"));
        Assert.True(SafetyRules.MayLeak("https://notgoogle.com/?q=secret", "search for shoes"));
        Assert.False(SafetyRules.MayLeak("https://www.google.com/search?q=shoes", "search for shoes"));
        Assert.False(SafetyRules.MayLeak("https://www.irctc.co.in/nget?from=HYB", "open IRCTC and find trains"));
        Assert.False(SafetyRules.MayLeak("https://example.org/about", "read my email"));
        Assert.NotNull(Asks("type", "msedge", "evil.example/?d=1"));
    }

    [Fact]
    public void ReviewedListeningRemoteAndResume()
    {
        foreach (var said in new[] { "stop listening", "okay that's all", "Hey Click, go to sleep now" }) Assert.True(Conversation.IsStop(said), said);
        foreach (var said in new[] { "mic off", "turn off the microphone please", "turn my mic off" }) Assert.True(Conversation.IsMicOff(said), said);
        foreach (var said in new[] { "the comic office is closed today", "that's all I know about it", "the kids should go to sleep", "turn off the mic in zoom" })
            Assert.False(Conversation.IsStop(said) || Conversation.IsMicOff(said), said);
        Assert.Null(Dictation.Text("what type of car is this?"));
        Assert.NotNull(Dictation.Text("what a day, type that"));

        var door = new RemoteDoor();
        var now = new DateTime(2030, 1, 1);
        for (var i = 0; i < 10; i++) door.Refused("a", now);
        Assert.True(door.IsLocked("a", now));
        Assert.False(door.IsLocked("b", now));
        Assert.False(door.IsLocked("a", now.AddSeconds(61)));
        for (var i = 0; i < RemoteDoor.MaxOpen; i++) Assert.True(door.Enter("a"));
        Assert.False(door.Enter("a"));
        Assert.True(door.Enter("b"));
        door.Leave("a");
        Assert.True(door.Enter("a"));

        var file = Path.Combine(Path.GetTempPath(), $"openclick-{Guid.NewGuid():N}.json");
        new Unfinished("log in", ["Step 1: open app Notes", "Step 2: type \"hunter2\""], now).Save(file);
        var kept = File.ReadAllText(file);
        Assert.Contains("Notes", kept);
        Assert.DoesNotContain("hunter2", kept);
        Assert.Null(Unfinished.Load(file, now.AddHours(13)));
        Assert.False(File.Exists(file));
    }

    [Fact]
    public void SteeringWords()
    {
        foreach (var said in new[] { "Stop.", "Hey Click, stop it", "cancel that", "never mind" }) Assert.Equal(TaskControl.Stop, Steering.Parse(said));
        foreach (var said in new[] { "wait", "Hold on please", "pause the task" }) Assert.Equal(TaskControl.Pause, Steering.Parse(said));
        foreach (var said in new[] { "continue", "ok go ahead", "Carry on." }) Assert.Equal(TaskControl.Resume, Steering.Parse(said));
        foreach (var said in new[] { "stop at the third one", "wait for the page to load", "cancel the second order", "continue with the blue one" })
            Assert.Null(Steering.Parse(said));
        var steering = new Steering();
        steering.Pause("mouse");
        steering.Change("legend on the right");
        Assert.NotNull(steering.Paused);   // grabbing the mouse stays a pause
        steering.ChangeAndResume("and bigger");
        Assert.Null(steering.Paused);
        var note = Steering.Note(steering.Take(), true);
        Assert.Contains("legend on the right", note);
        Assert.Contains("paused", note);
        Assert.False(steering.HasChanges);
        Assert.Contains("and bigger", steering.Said);
    }

    [Fact]
    public void EarlyInstantSettleDrawingsAndPrivacy()
    {
        Assert.Equal("notepad", EarlyStart.App("open Notepad and"));
        Assert.Equal("google chrome", EarlyStart.App("Hey Click, open google chrome then search"));
        foreach (var said in new[] { "open Notepad", "quit Notepad and", "delete the file and open Notepad and" }) Assert.Null(EarlyStart.App(said));
        Assert.Equal(1, EarlyStart.Pick("chrome", ["Chrome Remote Desktop", "Google Chrome"]));
        Assert.Null(EarlyStart.Pick("code", ["Visual Studio Code", "QR Code"]));

        Assert.Equal(2, InstantPlan.Parse("open Notepad and click File")!.Count);
        Assert.Null(InstantPlan.Parse("open Notepad and write a poem"));
        Assert.Null(InstantPlan.Parse("click File"));

        var second = new Scaling(1000, 500, 500, 250) { OriginX = -1000, OriginY = 100 };
        Assert.Equal((-900, 150), second.ToScreen(50, 25));
        Assert.Equal(-1, second.ToScreen(9999, 0).X);

        var settle = new ScreenSettle([10, 10]);
        Assert.False(settle.IsReady([10, 10], 0.05, 0.15));
        Assert.False(settle.IsReady([90, 10], 0.1, 0.15));
        Assert.True(settle.IsReady([90, 10], 0.12, 0.15));
        Assert.True(settle.IsReady([1, 1], 0.7, 0.15));

        var drawn = ScreenDrawing.Parse((JsonObject)JsonNode.Parse("""{"shapes":[{"kind":"circle","x":50,"y":25,"width":10,"height":10},{"kind":"virus","x":1,"y":1},{"kind":"note","x":1,"y":1}]}""")!, second)!;
        Assert.Equal(new ScreenDrawing("circle", -900, 150, 20, 20, ""), Assert.Single(drawn));
        Assert.True(ScreenDrawing.IsClear("Clear the drawings."));
        Assert.False(ScreenDrawing.IsClear("delete all notes"));

        var apps = PrivacyRules.List(PrivacyRules.Usual);
        Assert.True(PrivacyRules.IsPrivate("1Password 7", "", apps, []));
        Assert.False(PrivacyRules.IsPrivate("notepad", "Passwords", apps, []));
        Assert.True(PrivacyRules.IsPrivate("chrome", "Example Bank - Sign in", [], ["example bank"]));
        var hidden = new SeenWindow(new Box(0, 0, 50, 50), true, true);
        var front = new SeenWindow(new Box(0, 0, 100, 100), false, true);
        Assert.True(PrivacyRules.Covers(10, 10, [hidden, front]));
        Assert.False(PrivacyRules.Covers(10, 10, [front, hidden]));
    }

    [Theory]
    [InlineData("calculate 25 times 48", 1.8)]
    [InlineData("open calculator", 0.6)]
    [InlineData("Hey Click, open notepad", 0.6)]
    [InlineData("click File", 0.6)]
    [InlineData("stop", 0.5)]
    [InlineData("wait", 0.5)]
    [InlineData("Type google.com", 0.8)]
    [InlineData("open calculator and", 4.5)]
    [InlineData("multiply 25 by", 4.5)]
    public void SpeechPauses(string said, double seconds) => Assert.Equal(seconds, SpeechPause.BeforeSending(said));

    [Fact]
    public void AppWindows()
    {
        Assert.True(AppMatch.IsWindowOf("Microsoft Edge", "msedge", "News - Microsoft\u200b Edge"));
        Assert.True(AppMatch.IsWindowOf("Calculator", "ApplicationFrameHost", "Calculator"));
        Assert.True(AppMatch.IsWindowOf("Notepad", "Notepad", "notes.txt - Notepad"));
        Assert.False(AppMatch.IsWindowOf("Word", "chrome", "Word games - Google Chrome"));
    }

    [Fact]
    public void NotesToItselfAreHidden()
    {
        Assert.Equal("Done, I opened it.", SpokenReply.ForUser("The user wants Notepad.\n\nDone, I opened it."));
        Assert.Equal("Here you go.\n\nAnything else?", SpokenReply.ForUser("Here you go.\r\n\r\nTHE USER'S list is long.\r\n\r\nAnything else?"));
        Assert.Equal("The user asked again.", SpokenReply.ForUser("The user asked.\n\nThe user asked again."));
        Assert.Equal("", SpokenReply.ForUser(""));
    }

    [Fact]
    public void EyeTracking()
    {
        Assert.Equal(GazeCommand.Open, GazePhrase.Parse("Open this."));
        Assert.Equal(GazeCommand.Click, GazePhrase.Parse("click on that button please"));
        foreach (var said in new[] { "open this in Chrome", "open Notes", "what is this" }) Assert.Null(GazePhrase.Parse(said));
        Assert.Equal(0.6, SpeechPause.BeforeSending("open this"));

        static double[] Eyes(double x, double y, double j) => [x / 4000 + j, y / 3000 - j, (x - y) / 9000, 0.3];
        var samples = new List<GazeSample>();
        foreach (var x in new[] { 100.0, 700, 1300 }) foreach (var y in new[] { 80.0, 450, 820 }) foreach (var j in new[] { -0.002, 0, 0.002 })
            samples.Add(new(Eyes(x, y, j), new(x, y)));
        var model = GazeModel.Learn(samples)!;
        var guess = model.Point(Eyes(400, 600, 0))!.Value;
        Assert.True(Math.Sqrt(Math.Pow(guess.X - 400, 2) + Math.Pow(guess.Y - 600, 2)) < 60);
        Assert.InRange(model.Error, 0.0001, 120);
        Assert.Null(GazeModel.Learn(samples.Take(9).ToList()));
        Assert.Null(model.Point([1]));
        Assert.Equal(new GazePoint(2, 2), GazeModel.Median([new(1, 1), new(900, 900), new(2, 2)]));
        var frames = new[] { new GazeBox(0, 0, 100, 40), new GazeBox(300, 0, 100, 40), new GazeBox(280, 0, 400, 400) };
        Assert.Equal(0, GazeModel.Pick(new(120, 20), frames, 80));
        Assert.Equal(1, GazeModel.Pick(new(350, 20), frames, 80));   // the smaller of two
        Assert.Null(GazeModel.Pick(new(190, 300), frames, 60));
    }
}
