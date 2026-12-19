// A task stopped partway, or cut off by a restart, kept on this PC so that "resume" can finish it.
using System.Text.Json;

namespace OpenClick.Core;

public record Unfinished(string Task, List<string> Done, DateTime At)
{
    public static Unfinished? Load(string file, DateTime now)
    {
        try
        {
            if (JsonSerializer.Deserialize<Unfinished>(File.ReadAllText(file)) is { } saved && now - saved.At < TimeSpan.FromHours(12)) return saved;
        }
        catch (JsonException) { }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
        Clear(file);
        return null;
    }

    public void Save(string file)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            // The words it typed could be anything, so they never reach the disk.
            File.WriteAllText(file, JsonSerializer.Serialize(this with { Done = Done.Select(AppLog.Clean).ToList() }));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // saving must not stop the task
    }

    public static void Clear(string file)
    {
        try { File.Delete(file); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
