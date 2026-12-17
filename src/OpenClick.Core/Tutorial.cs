// Ported from the Mac app's Tutorial.swift: a step-by-step guide to a "how do I…" question. Model output is bounded here.
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public record Step(string Title, string Detail);

public enum GuideCommand { Next, Back, Again, Show, Close, YouDoIt }

public record Tutorial(string Title, List<Step> Steps)
{
    public const int MaxSteps = 12;

    public const string Prompt =
        "You are a patient teacher for someone using a Windows 11 PC. Reply with JSON only, no other text:\n" +
        "{\"title\":\"short title\",\"steps\":[{\"title\":\"a few words\",\"detail\":\"one to three plain spoken sentences\"}]}\n" +
        "Give 3 to 10 steps in order. In each, say exactly what to click or type, where it is, and what they should then see. " +
        "Cover Windows settings, apps and websites from what you know. If menus may differ between versions, say what to look for. " +
        "Never ask them to tell you a password or code; tell them to type it themselves.";

    public static string RequestBody(string question) => Loose.Request(Prompt, question, null, 3000);

    public static Tutorial? Parse(string reply)
    {
        if (Loose.Json(reply) is not { } root) return null;
        var steps = (root["steps"] as JsonArray ?? []).OfType<JsonObject>().Take(MaxSteps)
            .Select(s => new Step(Loose.Text(s["title"], 80), Loose.Text(s["detail"], 500)))
            .Where(s => s.Title.Length > 0 && s.Detail.Length > 0).ToList();
        var title = Loose.Text(root["title"], 80);
        return steps.Count == 0 ? null : new(title.Length > 0 ? title : "How to", steps);
    }

    private static string Plain(string text) =>
        Regex.Replace(text.ToLowerInvariant().Trim().Trim('.', '!', '?', ',', ' ').Replace(",", "").Replace(":", ""), "^hey click +", "");

    private const string Opening = "^(please |can you |could you )?";

    /// "Show me how to…": OpenClick does it, explaining each step.
    public static bool IsDemo(string task) =>
        Regex.IsMatch(Plain(task), Opening + "(show me how (to|i |we )|teach me (how )?to |teach me how i )");

    /// "Guide me…", "how do I…": you do it, OpenClick points.
    public static bool Matches(string task)
    {
        var t = Plain(task);
        return !IsDemo(task)
            && Regex.IsMatch(t, Opening + @"(guide me|how (to|do (i|you|we)|can (i|we)|should i)|where (do|can) (i|we)|where to (check|find|change|see)|show me where|(give me )?(a )?(tutorial|step by step)|walk me through how|what are the steps)\b")
            && !Regex.IsMatch(t, @"\bhow (to|do (i|you)) (say|pronounce|spell)\b");
    }

    /// "Resume" after a task was stopped partway.
    public static bool IsResume(string said) =>
        Plain(said) is "resume" or "continue" or "carry on" or "keep going" or "resume the task" or "resume that";

    /// Hands a lesson over: "you do it" the other way round.
    public static bool IsLetMeTry(string said) => Plain(said) is "let me try" or "let me do it";

    /// Added to a resumed task, so finished steps aren't repeated.
    public static string ResumeNote(IReadOnlyList<string> done) =>
        "\n\nYou were stopped partway through this task. Already done:\n" +
        (done.Count == 0 ? "nothing yet" : string.Join("\n", done.TakeLast(15))) +
        "\nLook at the screen and carry on from there. Do not repeat what is already done.";

    /// Only whole phrases, so ordinary requests still work while a guide is open.
    public static GuideCommand? Command(string said) => Plain(said) switch
    {
        "next" or "next step" or "done" or "okay next" or "ok next" or "continue" => GuideCommand.Next,
        "back" or "previous" or "previous step" or "go back" => GuideCommand.Back,
        "repeat" or "again" or "repeat that" or "say that again" or "repeat the step" => GuideCommand.Again,
        "show me" or "show me where" or "point to it" => GuideCommand.Show,
        "you do it" or "do it for me" => GuideCommand.YouDoIt,
        "close the tutorial" or "close tutorial" or "close the guide" or "stop the tutorial" or "end tutorial" => GuideCommand.Close,
        _ => null,
    };
}
