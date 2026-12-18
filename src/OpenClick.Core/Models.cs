// The user's own model files (OBJ and STL), and the rule for which one a request means.
using System.Globalization;
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public record ModelPiece(List<(double X, double Y, double Z)> Points, List<int> Triangles, string Color);

public static class ModelFile
{
    public static readonly string[] Types = [".obj", ".stl"];
    public const long MaxBytes = 60_000_000;
    public const int MaxPoints = 1_500_000;
    private const string Grey = "#b8bcc6";

    /// The file named in the request; the most specific name wins ("iphone 13" over "iphone").
    public static string? Match(string task, IEnumerable<string> files)
    {
        if (!Diagram.Matches(task)) return null;
        var asked = Words(task).ToHashSet();
        return files.Where(f => Types.Contains(Path.GetExtension(f).ToLowerInvariant()))
            .Select(f => (File: f, Name: Words(Path.GetFileNameWithoutExtension(f))))
            .Where(f => f.Name.Length > 0 && f.Name.All(asked.Contains))
            .OrderByDescending(f => f.Name.Length).Select(f => f.File).FirstOrDefault();
    }

    private static string[] Words(string text)
    {
        var t = " " + text.ToLowerInvariant().Replace("-", "") + " ";
        foreach (var spoken in new[] { " three d ", " 3 d " }) t = t.Replace(spoken, " 3d ");
        return Regex.Split(t, @"[^\p{L}\p{N}]+").Where(w => w.Length > 0).ToArray();
    }

    /// Centred and scaled to 9 units across. Null when the file can't be read or is too big.
    public static List<ModelPiece>? Load(string file)
    {
        try
        {
            if (new FileInfo(file).Length > MaxBytes) return null;
            var pieces = Path.GetExtension(file).Equals(".stl", StringComparison.OrdinalIgnoreCase) ? Stl(File.ReadAllBytes(file)) : Obj(file);
            return pieces == null ? null : Fit(pieces);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or FormatException or OverflowException or ArgumentException) { return null; }
    }

    private static List<ModelPiece>? Fit(List<ModelPiece> pieces)
    {
        var all = pieces.SelectMany(p => p.Points).ToList();
        if (all.Count == 0 || all.Count > MaxPoints || all.Any(p => !double.IsFinite(p.X + p.Y + p.Z))) return null;
        double x0 = all.Min(p => p.X), x1 = all.Max(p => p.X), y0 = all.Min(p => p.Y), y1 = all.Max(p => p.Y), z0 = all.Min(p => p.Z), z1 = all.Max(p => p.Z);
        var largest = Math.Max(x1 - x0, Math.Max(y1 - y0, z1 - z0));
        if (largest <= 0) return null;
        var scale = 9 / largest;
        return pieces.Select(p => p with { Points = p.Points.Select(v => ((v.X - (x0 + x1) / 2) * scale, (v.Y - (y0 + y1) / 2) * scale, (v.Z - (z0 + z1) / 2) * scale)).ToList() }).ToList();
    }

    private static double Number(string text) => double.Parse(text, NumberStyles.Float, CultureInfo.InvariantCulture);
    private static string[] Fields(string line) => line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);

    private static List<ModelPiece>? Stl(byte[] data)
    {
        var points = new List<(double, double, double)>();
        // Binary: 80 bytes of header, a count, then 50 bytes a triangle.
        if (data.Length >= 84 && data.Length == 84 + 50L * BitConverter.ToUInt32(data, 80))
        {
            for (var at = 84; at + 50 <= data.Length && points.Count <= MaxPoints; at += 50)
                for (var v = 0; v < 3; v++)
                {
                    var p = at + 12 + v * 12;
                    points.Add((BitConverter.ToSingle(data, p), BitConverter.ToSingle(data, p + 4), BitConverter.ToSingle(data, p + 8)));
                }
        }
        else
            foreach (var line in System.Text.Encoding.ASCII.GetString(data).Split('\n'))
                if (Fields(line) is ["vertex", var x, var y, var z] && points.Count <= MaxPoints) points.Add((Number(x), Number(y), Number(z)));
        points.RemoveRange(points.Count - points.Count % 3, points.Count % 3);
        return points.Count == 0 ? null : [new(points, Enumerable.Range(0, points.Count).ToList(), Grey)];
    }

    private static List<ModelPiece>? Obj(string file)
    {
        var vertices = new List<(double, double, double)>();
        var colours = new Dictionary<string, string>();
        var pieces = new Dictionary<string, (ModelPiece Piece, Dictionary<int, int> Seen)>();
        var colour = Grey;
        var total = 0;
        foreach (var line in File.ReadLines(file))
        {
            var f = Fields(line);
            if (f.Length < 2) continue;
            if (f[0] == "v" && f.Length >= 4) vertices.Add((Number(f[1]), Number(f[2]), Number(f[3])));
            // Only a file of that name beside the model is read, never a path the model gives.
            else if (f[0] == "mtllib") Colours(Path.Combine(Path.GetDirectoryName(file) ?? "", Path.GetFileName(line[7..].Trim())), colours);
            else if (f[0] == "usemtl") colour = colours.GetValueOrDefault(f[1], Grey);
            else if (f[0] == "f" && f.Length >= 4)
            {
                if (!pieces.TryGetValue(colour, out var piece)) pieces[colour] = piece = (new([], [], colour), []);
                var face = new List<int>();
                foreach (var part in f.Skip(1))
                {
                    var n = int.Parse(part.Split('/')[0], CultureInfo.InvariantCulture);
                    n = n < 0 ? vertices.Count + n : n - 1;
                    if (n < 0 || n >= vertices.Count) return null;
                    if (!piece.Seen.TryGetValue(n, out var at))
                    {
                        at = piece.Seen[n] = piece.Piece.Points.Count;
                        piece.Piece.Points.Add(vertices[n]);
                    }
                    face.Add(at);
                }
                for (var i = 1; i + 1 < face.Count; i++) piece.Piece.Triangles.AddRange([face[0], face[i], face[i + 1]]);
                if ((total += face.Count) > MaxPoints * 3) return null;
            }
        }
        return pieces.Count == 0 ? null : pieces.Values.Select(p => p.Piece).ToList();
    }

    private static void Colours(string file, Dictionary<string, string> into)
    {
        if (!File.Exists(file) || new FileInfo(file).Length > 1_000_000) return;
        var name = "";
        foreach (var line in File.ReadLines(file))
        {
            var f = Fields(line);
            if (f is ["newmtl", var n, ..]) name = n;
            else if (f is ["Kd", var r, var g, var b])
                into[name] = "#" + string.Concat(new[] { r, g, b }.Select(c => ((int)(Math.Clamp(Number(c), 0, 1) * 255)).ToString("x2")));
        }
    }
}
