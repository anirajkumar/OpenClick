// The screenshot -> model -> action loop, ported from ComputerUseAgent.swift.
using System.Text.Json.Nodes;

namespace OpenClick.Core;

public record Shot(string Base64Jpeg, Scaling Scaling);

/// What the loop needs from the PC.
public interface IDesktop
{
    Shot Capture();
    string Context();
    /// Runs one computer action; returns a short note for the model, or "".
    Task<string> Perform(ComputerAction action, Scaling scaling, CancellationToken cancel);
    Task<string> Perform(SystemAction action, CancellationToken cancel);
    /// Waits until the screen has reacted to the last action and stopped changing.
    Task Settle(int leastMs, CancellationToken cancel) => Task.Delay(leastMs, cancel);
    /// Another screen; 1 is the main one.
    Shot Look(int screen) => screen == 1 ? Capture() : throw new ToolException($"There is no screen {screen}.");
    void Draw(IReadOnlyList<ScreenDrawing> drawings) { }
}

public class Agent(IDesktop desktop, Func<string, CancellationToken, Task<string>> send, string model, Action<string> log, int settleMs = 150, bool talkative = false,
    Func<ComputerAction, Scaling, CancellationToken, Task<bool>>? approve = null,
    // Set for a lesson: says the sentence and circles the point (screen pixels) before each action.
    Func<string, (int X, int Y)?, CancellationToken, Task>? teach = null,
    Func<SystemAction, CancellationToken, Task<bool>>? approveOpen = null,
    // Changes, pauses and the go-ahead you give while it runs.
    Steering? steering = null)
{
    /// Returns the closing sentence. Throws OperationCanceledException when stopped.
    public async Task<string> Run(string task, string earlier, CancellationToken cancel)
    {
        var capture = desktop.Capture();
        var text = $"{task}\n\n[{desktop.Context()}]" + (earlier.Length > 0 ? $"\n\n[Just before this: {earlier}]" : "");
        var messages = new JsonArray(Protocol.UserMessage(text, capture.Base64Jpeg));
        var guard = new RepeatGuard();
        var step = 0;
        var nudges = 0;
        var sent = capture.Base64Jpeg;   // the picture the model has

        /// Waits out a pause, then returns what the model must be told, or "".
        async Task<(string Note, bool TookOver)> Interruption()
        {
            var tookOver = steering?.Paused != null;
            var since = DateTime.UtcNow;
            while (steering?.Paused != null)
            {
                if (DateTime.UtcNow - since > steering.Patience) return ("", true);
                await Task.Delay(100, cancel);
            }
            return (Steering.Note(steering?.Take() ?? [], tookOver), tookOver);
        }
        const string TooLong = "I was paused for ten minutes, so I stopped. Say resume to carry on.";

        while (true)
        {
            cancel.ThrowIfCancellationRequested();
            var turn = Protocol.ParseResponse(await send(Protocol.RequestBody(model, messages, talkative, teach != null), cancel));
            cancel.ThrowIfCancellationRequested();   // a reply that arrives after Esc must not act
            messages.Add((JsonNode)new JsonObject { ["role"] = "assistant", ["content"] = turn.Content });
            if (turn.StopReason == "refusal") return "The model declined this request.";
            var words = SpokenReply.ForUser(turn.Text);   // shown and spoken without its notes to itself
            if (turn.ToolUses.Count == 0)
            {
                if (nudges++ < 2 && UnfinishedReply.Matches(turn.Text))
                {
                    messages.Add((JsonNode)Protocol.UserMessage("You haven't finished. Do that now with a tool call, then give the result.", null));
                    continue;
                }
                if (steering != null && (steering.Paused != null || steering.HasChanges))   // you added something just as it finished
                {
                    var (late, _) = await Interruption();
                    if (steering.Paused != null) return TooLong;
                    capture = desktop.Capture();
                    sent = capture.Base64Jpeg;
                    messages.Add((JsonNode)Protocol.UserMessage(late + "\n\n[" + desktop.Context() + "]", capture.Base64Jpeg));
                    continue;
                }
                return words.Length > 0 ? words : "Done.";
            }
            if (words.Length > 0) log(words);
            if (guard.IsStuck(turn.ToolUses, capture.Base64Jpeg)) return "I kept trying the same thing and nothing changed, so I stopped.";

            var results = new JsonArray();
            var computerFailed = false;
            var planned = capture.Scaling;   // every action of this turn was aimed at this picture
            var skipped = false;
            for (var i = 0; i < turn.ToolUses.Count; i++)
            {
                cancel.ThrowIfCancellationRequested();
                if (step >= Config.MaxSteps) return $"Reached the {Config.MaxSteps}-step limit.";
                step++;
                var use = turn.ToolUses[i];
                if (use.IsComputer && computerFailed)
                {
                    results.Add((JsonNode)Protocol.ToolResult(use, "Not executed: an earlier computer action in this turn failed.", isError: true));
                    continue;
                }
                var isLast = i == turn.ToolUses.Count - 1;
                skipped |= steering != null && (steering.Paused != null || steering.HasChanges);
                if (skipped)
                {
                    results.Add((JsonNode)Protocol.ToolResult(use, "Not done: the user paused you or changed the request.", isError: true));
                    continue;
                }
                try
                {
                    string note;
                    var look = isLast;
                    if (use.Name == ScreenDrawing.ToolName)
                    {
                        var drawings = ScreenDrawing.Parse(use.Input, planned) ?? throw new ToolException("Missing required field: shapes");
                        desktop.Draw(drawings);
                        note = drawings.Count == 0 ? "Cleared." : $"Drawn {drawings.Count}. The user sees them; your screenshots don't.";
                        look = false;
                    }
                    else if (use.Name == "look_at_screen")
                    {
                        var number = int.TryParse(use.Input["screen"]?.ToString(), out var n) ? n : throw new ToolException("Missing required field: screen");
                        capture = desktop.Look(number);
                        sent = capture.Base64Jpeg;
                        results.Add((JsonNode)Protocol.ToolResult(use, $"Screen {number}. {desktop.Context()}", capture.Base64Jpeg));
                        continue;
                    }
                    else if (SystemAction.Names.Contains(use.Name))
                    {
                        var action = SystemAction.Parse(use.Name, use.Input);
                        if (teach != null) await teach(i == 0 ? words : "", null, cancel);
                        log($"Step {step}: {use.Name.Replace('_', ' ')} {action.Target}".TrimEnd());
                        if (approveOpen != null && !await approveOpen(action, cancel)) throw new ToolException(SafetyRules.Refused);
                        note = await desktop.Perform(action, cancel);
                        if (look) await desktop.Settle(settleMs * 3, cancel);
                    }
                    else if (use.IsComputer)
                    {
                        var action = ComputerAction.Parse(use.Name, use.Input);
                        if (teach != null && action.Name is not ("screenshot" or "wait" or "cursor_position"))
                            await teach(i == 0 ? words : "", action.At is { } p ? planned.ToScreen(p.X, p.Y) : null, cancel);
                        log($"Step {step}: {Describe(action)}");
                        note = "";
                        if (approve != null && !await approve(action, planned, cancel)) throw new ToolException(SafetyRules.Refused);
                        for (var n = 0; n < action.Repeat; n++)
                        {
                            cancel.ThrowIfCancellationRequested();
                            if (steering != null && (steering.Paused != null || steering.HasChanges)) throw new ToolException("Not done: the user paused you or changed the request.");
                            note = await desktop.Perform(action, planned, cancel);
                        }
                        look |= action.Name == "screenshot";
                        if (look) await desktop.Settle(action.Name is "screenshot" or "wait" ? 0 : settleMs, cancel);
                    }
                    else throw new ToolException($"Unknown tool: {use.Name}");

                    if (look) capture = desktop.Capture();
                    var said = string.Join("\n", new[] { note, desktop.Context() }.Where(s => s.Length > 0));
                    var unchanged = look && capture.Base64Jpeg == sent;   // the model has this picture already
                    if (unchanged) said = (said + "\nThe screen looks exactly as in the last picture.").Trim();
                    else if (look) sent = capture.Base64Jpeg;
                    results.Add((JsonNode)Protocol.ToolResult(use, said, look && !unchanged ? capture.Base64Jpeg : null));
                }
                catch (ToolException e)
                {
                    computerFailed |= use.IsComputer;
                    results.Add((JsonNode)Protocol.ToolResult(use, e.Message, isError: true));
                }
            }
            if (steering != null && (skipped || steering.Paused != null || steering.HasChanges))
            {
                var (note, _) = await Interruption();
                if (steering.Paused != null) return TooLong;
                capture = desktop.Capture();
                sent = capture.Base64Jpeg;
                results.Add((JsonNode)Protocol.TextBlock(note + "\n\n[" + desktop.Context() + "]"));
                results.Add((JsonNode)Protocol.Image(capture.Base64Jpeg));
            }
            messages.Add((JsonNode)new JsonObject { ["role"] = "user", ["content"] = results });
        }
    }

    private static string Describe(ComputerAction a) => a.Name switch
    {
        "screenshot" => "look at screen",
        "key" => $"press {a.Text}",
        "type" => $"type \"{(a.Text.Length > 60 ? a.Text[..60] : a.Text)}\"",
        "scroll" => $"scroll {a.Direction} {a.Amount}",
        "wait" => $"wait {a.Seconds}s",
        _ => a.Name.Replace('_', ' ') + (a.At is { } p ? $" at ({p.X:0}, {p.Y:0})" : ""),
    };
}
