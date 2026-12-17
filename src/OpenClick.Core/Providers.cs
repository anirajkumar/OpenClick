// Ported from the Mac app's AIProvider.swift. Claude speaks the app's own request shape; the others are
// translated to and from the OpenAI chat-completions shape. Each key only goes to its own provider.
using System.Text.Json.Nodes;

namespace OpenClick.Core;

public enum ProviderKind { Claude, OpenAI, Gemini, OpenRouter, Ollama, Custom }

public static class Providers
{
    public static bool NeedsKey(this ProviderKind p) => p is not (ProviderKind.Ollama or ProviderKind.Custom);

    public static string DefaultModel(this ProviderKind p) => p switch
    {
        ProviderKind.Claude => Config.DefaultModel,
        ProviderKind.OpenAI => "gpt-6-luna",
        ProviderKind.Gemini => "gemini-3.5-flash-lite",
        ProviderKind.Ollama => "bonsai-2:4b",
        _ => "",   // there are hundreds: you name it
    };

    /// Any OpenAI-compatible server. Plain HTTP only to this PC. Null when not allowed.
    public static Uri? CustomEndpoint(string text)
    {
        var address = text.Trim().TrimEnd('/');
        if (!Uri.TryCreate(address, UriKind.Absolute, out var url) || url.Host.Length == 0 || url.UserInfo.Length > 0) return null;
        if (!(url.Scheme == "https" || (url.Scheme == "http" && url.Host is "127.0.0.1" or "localhost"))) return null;
        return address.EndsWith("/chat/completions") ? url : new Uri(address + "/chat/completions");
    }

    public static Uri Endpoint(this ProviderKind p, string customUrl = "") => p switch
    {
        ProviderKind.Claude => new(Config.ClaudeEndpoint),
        ProviderKind.OpenAI => new("https://api.openai.com/v1/chat/completions"),
        ProviderKind.Gemini => new("https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"),
        ProviderKind.OpenRouter => new("https://openrouter.ai/api/v1/chat/completions"),
        ProviderKind.Ollama => new("http://127.0.0.1:11434/v1/chat/completions"),   // this PC only
        _ => CustomEndpoint(customUrl) ?? throw new ApiException("The custom address must start with https:// (or http://localhost)."),
    };
}

public static class ChatCompletions
{
    private static JsonObject Point() => new()
    {
        ["type"] = "array", ["items"] = new JsonObject { ["type"] = "integer" }, ["minItems"] = 2, ["maxItems"] = 2,
        ["description"] = "[x, y] in screenshot pixels",
    };
    private static JsonObject Text() => new() { ["type"] = "string" };
    private static JsonObject Num() => new() { ["type"] = "number" };

    /// The computer toolset written out as ordinary functions, with the same names and inputs.
    private static IEnumerable<(string Name, string About, (string, JsonObject)[] Props, string[] Required)> ComputerActions()
    {
        yield return ("screenshot", "Look at the screen.", [], []);
        foreach (var (name, about) in new[] { ("left_click", "Click."), ("right_click", "Right-click."), ("middle_click", "Middle-click."),
                                              ("double_click", "Double-click."), ("triple_click", "Triple-click."), ("mouse_move", "Move the pointer.") })
            yield return (name, about, [("coordinate", Point())], ["coordinate"]);
        yield return ("left_click_drag", "Drag from one point to another.", [("start_coordinate", Point()), ("coordinate", Point())], ["start_coordinate", "coordinate"]);
        var direction = new JsonObject { ["type"] = "string", ["enum"] = new JsonArray("up", "down", "left", "right") };
        yield return ("scroll", "Scroll.", [("coordinate", Point()), ("scroll_direction", direction), ("scroll_amount", Num())], ["scroll_direction"]);
        yield return ("type", "Type text.", [("text", Text())], ["text"]);
        yield return ("key", "Press a key or shortcut, such as Return or ctrl+t.", [("text", Text())], ["text"]);
        yield return ("wait", "Wait some seconds.", [("duration", Num())], ["duration"]);
        yield return ("cursor_position", "Where the pointer is.", [], []);
    }

    private static readonly HashSet<string> ComputerNames = ComputerActions().Select(a => a.Name).ToHashSet();

    private static JsonObject Function(string name, string about, JsonNode parameters) => new()
    {
        ["type"] = "function",
        ["function"] = new JsonObject { ["name"] = name, ["description"] = about, ["parameters"] = parameters },
    };

    private static string? Str(JsonNode? n) => n is JsonValue v && v.TryGetValue(out string? s) ? s : null;

    private static JsonObject? Picture(JsonNode? block) =>
        Str(block?["type"]) == "image" && Str(block?["source"]?["data"]) is { } data
            ? new JsonObject
            {
                ["type"] = "image_url",
                ["image_url"] = new JsonObject { ["url"] = $"data:{Str(block?["source"]?["media_type"]) ?? "image/jpeg"};base64,{data}" },
            }
            : null;

    public static string Request(string claudeBody, ProviderKind provider, string model)
    {
        var source = (JsonObject)JsonNode.Parse(claudeBody)!;
        var system = string.Join("\n", (source["system"] as JsonArray ?? []).Select(b => Str(b?["text"])))
            .Replace("Anthropic's Claude", $"a {provider} model");
        var messages = new JsonArray(new JsonObject { ["role"] = "system", ["content"] = system });

        foreach (var message in (source["messages"] as JsonArray ?? []).OfType<JsonObject>())
        {
            var blocks = (message["content"] as JsonArray ?? []).OfType<JsonObject>().ToList();
            if (Str(message["role"]) == "assistant")
            {
                var reply = new JsonObject
                {
                    ["role"] = "assistant",
                    ["content"] = string.Join("\n", blocks.Select(b => Str(b["text"])).Where(t => t != null)),
                };
                var calls = new JsonArray();
                foreach (var block in blocks.Where(b => Str(b["type"]) == "tool_use"))
                {
                    var call = new JsonObject
                    {
                        ["id"] = Str(block["id"]), ["type"] = "function",
                        ["function"] = new JsonObject { ["name"] = Str(block["name"]), ["arguments"] = block["input"]?.ToJsonString() ?? "{}" },
                    };
                    // Gemini insists on getting this back.
                    if (block["extra_content"] is { } extra) call["extra_content"] = extra.DeepClone();
                    calls.Add((JsonNode)call);
                }
                if (calls.Count > 0) reply["tool_calls"] = calls;
                messages.Add((JsonNode)reply);
                continue;
            }

            var parts = new List<JsonNode>();
            var pictures = new List<JsonNode>();
            foreach (var block in blocks)
            {
                if (Str(block["type"]) == "tool_result")
                {
                    var inner = block["content"] as JsonArray ?? [];
                    var said = Str(block["content"]) ?? string.Join("\n", inner.Select(b => Str(b?["text"])).Where(t => t != null));
                    messages.Add((JsonNode)new JsonObject
                    { ["role"] = "tool", ["tool_call_id"] = Str(block["tool_use_id"]), ["content"] = said.Length == 0 ? "Done." : said });
                    pictures.AddRange(inner.Select(Picture).OfType<JsonObject>());
                }
                else if (Picture(block) is { } image) parts.Add(image);
                else if (Str(block["text"]) is { } words) parts.Add(Protocol.TextBlock(words));
            }
            // Tool messages can't carry pictures here, so the screenshot follows as its own message.
            if (pictures.Count > 0) parts = [Protocol.TextBlock("The screen after those actions:"), .. pictures, .. parts];
            if (parts.Count > 0) messages.Add((JsonNode)new JsonObject { ["role"] = "user", ["content"] = new JsonArray([.. parts]) });
        }

        var request = new JsonObject { ["model"] = model, ["messages"] = messages };
        request[provider == ProviderKind.OpenAI ? "max_completion_tokens" : "max_tokens"] = source["max_tokens"]?.DeepClone() ?? Config.MaxTokens;
        if (provider == ProviderKind.OpenAI) request["reasoning_effort"] = "none";   // required for function calling
        var tools = new JsonArray();
        foreach (var tool in (source["tools"] as JsonArray ?? []).OfType<JsonObject>())
        {
            if (Str(tool["type"]) != Config.ToolType)
            {
                tools.Add((JsonNode)Function(Str(tool["name"]) ?? "", Str(tool["description"]) ?? "", tool["input_schema"]!.DeepClone()));
                continue;
            }
            foreach (var a in ComputerActions())
                tools.Add((JsonNode)Function(a.Name, a.About, new JsonObject
                {
                    ["type"] = "object",
                    ["properties"] = new JsonObject(a.Props.Select(p => KeyValuePair.Create(p.Item1, (JsonNode?)p.Item2))),
                    ["required"] = new JsonArray(a.Required.Select(r => (JsonNode?)r).ToArray()),
                }));
        }
        if (tools.Count > 0) request["tools"] = tools;
        return request.ToJsonString();
    }

    /// Rewrites a reply into the Claude shape Protocol.ParseResponse reads. Errors pass through.
    public static string Response(string json)
    {
        JsonNode? node;
        try { node = JsonNode.Parse(json); }
        catch (System.Text.Json.JsonException) { throw new ApiException("The service sent an unreadable reply."); }
        if (node is JsonArray { Count: > 0 } list) node = list[0];   // Gemini wraps errors in a list
        var root = node as JsonObject ?? throw new ApiException("The service sent an unreadable reply.");
        if (root["error"] is { } error)
            return new JsonObject { ["error"] = new JsonObject { ["message"] = Str(error) ?? Str(error["message"]) ?? "Unknown API error" } }.ToJsonString();
        if (root["choices"] is not JsonArray { Count: > 0 } choices || choices[0]?["message"] is not JsonObject message)
            throw new ApiException("The service sent an unreadable reply.");

        var content = new JsonArray();
        if (Str(message["content"]) is { Length: > 0 } words) content.Add((JsonNode)Protocol.TextBlock(words));
        var usedTools = false;
        foreach (var call in (message["tool_calls"] as JsonArray ?? []).OfType<JsonObject>())
        {
            if (Str(call["function"]?["name"]) is not { } name) continue;
            var raw = Str(call["function"]!["arguments"]);
            JsonObject? input;
            try { input = JsonNode.Parse(string.IsNullOrEmpty(raw) ? "{}" : raw) as JsonObject; }
            catch (System.Text.Json.JsonException) { input = null; }
            // A half-written call must never become an action with missing values.
            if (input == null) throw new ApiException("The model sent a broken action, so nothing was done.");
            var block = new JsonObject
            {
                ["type"] = "tool_use", ["id"] = Str(call["id"]) is { Length: > 0 } id ? id : $"call_{Guid.NewGuid():N}",
                ["name"] = name, ["input"] = input,
            };
            if (ComputerNames.Contains(name)) block["toolset_name"] = "computer";
            if (call["extra_content"] is { } extra) block["extra_content"] = extra.DeepClone();
            content.Add((JsonNode)block);
            usedTools = true;
        }
        var stop = Str(choices[0]!["finish_reason"]) == "content_filter" || Str(message["refusal"]) != null ? "refusal"
            : usedTools ? "tool_use" : "end_turn";
        var result = new JsonObject { ["content"] = content, ["stop_reason"] = stop };
        if (root["usage"] is JsonObject used)
        {
            static int Number(JsonNode? n) => n is JsonValue v && v.TryGetValue(out int i) ? i : 0;
            var cached = Number((used["prompt_tokens_details"] as JsonObject)?["cached_tokens"]);
            result["usage"] = new JsonObject
            {
                ["input_tokens"] = Math.Max(0, Number(used["prompt_tokens"]) - cached),
                ["output_tokens"] = Number(used["completion_tokens"]), ["cache_read_input_tokens"] = cached,
            };
        }
        return result.ToJsonString();
    }
}
