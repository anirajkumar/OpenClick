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
}

public class Agent(IDesktop desktop, Func<string, CancellationToken, Task<string>> send, string model, Action<string> log, int settleMs = 150, bool talkative = false,
    Func<ComputerAction, Scaling, CancellationToken, Task<bool>>? approve = null,
    // Set for a lesson: says the sentence and circles the point (screen pixels) before each action.
    Func<string, (int X, int Y)?, CancellationToken, Task>? teach = null,
    Func<SystemAction, CancellationToken, Task<bool>>? approveOpen = null)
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

        while (true)
        {
            cancel.ThrowIfCancellationRequested();
            var turn = Protocol.ParseResponse(await send(Protocol.RequestBody(model, messages, talkative, teach != null), cancel));
            cancel.ThrowIfCancellationRequested();   // a reply that arrives after Esc must not act
            messages.Add((JsonNode)new JsonObject { ["role"] = "assistant", ["content"] = turn.Content });
            if (turn.StopReason == "refusal") return "The model declined this request.";
            if (turn.ToolUses.Count == 0)
            {
                if (nudges++ < 2 && UnfinishedReply.Matches(turn.Text))
                {
                    messages.Add((JsonNode)Protocol.UserMessage("You haven't finished. Do that now with a tool call, then give the result.", null));
                    continue;
                }
                return turn.Text.Length > 0 ? turn.Text : "Done.";
            }
            if (turn.Text.Length > 0) log(turn.Text);
            if (guard.IsStuck(turn.ToolUses, capture.Base64Jpeg)) return "I kept trying the same thing and nothing changed, so I stopped.";

            var results = new JsonArray();
            var computerFailed = false;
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
                try
                {
                    string note;
                    var look = isLast;
                    if (SystemAction.Names.Contains(use.Name))
                    {
                        var action = SystemAction.Parse(use.Name, use.Input);
                        if (teach != null) await teach(i == 0 ? turn.Text : "", null, cancel);
                        log($"Step {step}: {use.Name.Replace('_', ' ')} {action.Target}".TrimEnd());
                        if (approveOpen != null && !await approveOpen(action, cancel)) throw new ToolException(SafetyRules.Refused);
                        note = await desktop.Perform(action, cancel);
                        if (look) await Task.Delay(settleMs * 3, cancel);
                    }
                    else if (use.IsComputer)
                    {
                        var action = ComputerAction.Parse(use.Name, use.Input);
                        if (teach != null && action.Name is not ("screenshot" or "wait" or "cursor_position"))
                            await teach(i == 0 ? turn.Text : "", action.At is { } p ? capture.Scaling.ToScreen(p.X, p.Y) : null, cancel);
                        log($"Step {step}: {Describe(action)}");
                        note = "";
                        if (approve != null && !await approve(action, capture.Scaling, cancel)) throw new ToolException(SafetyRules.Refused);
                        for (var n = 0; n < action.Repeat; n++)
                        {
                            cancel.ThrowIfCancellationRequested();
                            note = await desktop.Perform(action, capture.Scaling, cancel);
                        }
                        look |= action.Name == "screenshot";
                        if (look) await Task.Delay(settleMs, cancel);
                    }
                    else throw new ToolException($"Unknown tool: {use.Name}");

                    if (look) capture = desktop.Capture();
                    var said = string.Join("\n", new[] { note, desktop.Context() }.Where(s => s.Length > 0));
                    results.Add((JsonNode)Protocol.ToolResult(use, said, look ? capture.Base64Jpeg : null));
                }
                catch (ToolException e)
                {
                    computerFailed |= use.IsComputer;
                    results.Add((JsonNode)Protocol.ToolResult(use, e.Message, isError: true));
                }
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
