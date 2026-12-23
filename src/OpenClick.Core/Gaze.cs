// Ported from the Mac's Gaze.swift: "open this" while looking at it. Numbers only; the camera is elsewhere.
using System.Text.RegularExpressions;

namespace OpenClick.Core;

public enum GazeCommand { Open, Click }

public static class GazePhrase
{
    /// Only the bare phrase: "open this in Chrome" or "open this file and print it" is a task for the AI.
    public static GazeCommand? Parse(string raw)
    {
        var text = raw.ToLowerInvariant().Trim().Trim('.', ',', '!', '?', ' ');
        if (!Regex.IsMatch(text, @"^(?:please )?(open|click|press|tap|select)(?: on)? (?:this|that)(?: one| app| file| folder| link| button| tab)?(?: please)?$")) return null;
        return text.Contains("open") ? GazeCommand.Open : GazeCommand.Click;
    }
}

public readonly record struct GazePoint(double X, double Y);
public readonly record struct GazeBox(double X, double Y, double Width, double Height);
public record GazeSample(double[] Features, GazePoint Point);

/// Where on the screen you look, worked out from numbers describing your eyes and head.
/// Fitted to one person at one desk by looking at a few dots.
public class GazeModel
{
    public const double LargestError = 260;

    public double[] Mean { get; init; } = [];
    public double[] Spread { get; init; } = [];
    public double[] X { get; init; } = [];
    public double[] Y { get; init; } = [];
    public GazePoint Middle { get; init; }
    /// How far off it was, in points, on dots it had not been fitted to.
    public double Error { get; set; }

    public GazePoint? Point(double[] features)
    {
        if (features.Length != Mean.Length) return null;
        double x = Middle.X, y = Middle.Y;
        for (var i = 0; i < features.Length; i++)
        {
            var z = (features[i] - Mean[i]) / Spread[i];
            x += z * X[i];
            y += z * Y[i];
        }
        return new(x, y);
    }

    public static GazeModel? Learn(IReadOnlyList<GazeSample> samples)
    {
        var dots = samples.Select(s => s.Point).Distinct().ToList();
        if (dots.Count < 5 || Fit(samples) is not { } model) return null;
        // Leave each dot out in turn, and see how far off the rest would have put it.
        var misses = new List<double>();
        foreach (var dot in dots)
        {
            if (Fit(samples.Where(s => s.Point != dot).ToList()) is not { } other) continue;
            if (Median(samples.Where(s => s.Point == dot).Select(s => other.Point(s.Features)).OfType<GazePoint>().ToList()) is not { } guess) continue;
            misses.Add(Math.Sqrt(Math.Pow(guess.X - dot.X, 2) + Math.Pow(guess.Y - dot.Y, 2)));
        }
        if (misses.Count == 0) return null;
        model.Error = misses.Average();
        return model;
    }

    /// Ridge regression: with few dots, plain least squares would chase the noise.
    private static GazeModel? Fit(IReadOnlyList<GazeSample> samples, double ridge = 0.02)
    {
        if (samples.Count == 0) return null;
        var width = samples[0].Features.Length;
        if (width == 0 || samples.Any(s => s.Features.Length != width)) return null;
        double n = samples.Count;
        var mean = Enumerable.Range(0, width).Select(i => samples.Sum(s => s.Features[i]) / n).ToArray();
        var spread = Enumerable.Range(0, width).Select(i => Math.Max(Math.Sqrt(samples.Sum(s => Math.Pow(s.Features[i] - mean[i], 2)) / n), 1e-6)).ToArray();
        var middle = new GazePoint(samples.Sum(s => s.Point.X) / n, samples.Sum(s => s.Point.Y) / n);
        var a = new double[width, width + 2];
        foreach (var s in samples)
        {
            var z = Enumerable.Range(0, width).Select(i => (s.Features[i] - mean[i]) / spread[i]).ToArray();
            for (var i = 0; i < width; i++)
            {
                for (var j = 0; j < width; j++) a[i, j] += z[i] * z[j];
                a[i, width] += z[i] * (s.Point.X - middle.X);
                a[i, width + 1] += z[i] * (s.Point.Y - middle.Y);
            }
        }
        for (var i = 0; i < width; i++) a[i, i] += ridge * n;
        // Gauss-Jordan; the ridge keeps every pivot above zero.
        for (var i = 0; i < width; i++)
        {
            var pivot = a[i, i];
            if (Math.Abs(pivot) <= 1e-12) return null;
            for (var k = i; k < width + 2; k++) a[i, k] /= pivot;
            for (var j = 0; j < width; j++)
            {
                if (j == i) continue;
                var factor = a[j, i];
                for (var k = i; k < width + 2; k++) a[j, k] -= factor * a[i, k];
            }
        }
        return new GazeModel
        {
            Mean = mean, Spread = spread, Middle = middle,
            X = Enumerable.Range(0, width).Select(i => a[i, width]).ToArray(), Y = Enumerable.Range(0, width).Select(i => a[i, width + 1]).ToArray(),
        };
    }

    /// One blink or glance must not move it, so the middle value rather than the average.
    public static GazePoint? Median(IReadOnlyList<GazePoint> points) => points.Count == 0 ? null
        : new(points.Select(p => p.X).Order().ElementAt(points.Count / 2), points.Select(p => p.Y).Order().ElementAt(points.Count / 2));

    /// How far from the spot to look for something to click: as far as it is usually off, within reason.
    public double Reach => Math.Min(Math.Max(Error * 1.3, 60), 220);

    /// The thing nearest to where you look; of two equally near, the smaller. Null when nothing is within reach.
    public static int? Pick(GazePoint p, IReadOnlyList<GazeBox> frames, double reach)
    {
        double Far(GazeBox r) => Math.Sqrt(Math.Pow(Math.Max(Math.Max(r.X - p.X, 0), p.X - (r.X + r.Width)), 2) + Math.Pow(Math.Max(Math.Max(r.Y - p.Y, 0), p.Y - (r.Y + r.Height)), 2));
        var near = Enumerable.Range(0, frames.Count).Where(i => Far(frames[i]) <= reach).ToList();
        return near.Count == 0 ? null : near.MinBy(i => (Far(frames[i]), frames[i].Width * frames[i].Height));
    }
}

/// Numbers describing eyes and head, from a face-landmark model. None is included, because the model and
/// its runtime must be chosen and downloaded by the user: see EyeSource.Create.
public interface IEyeSource : IDisposable
{
    Task Start();
    /// Features of the last 'seconds', newest last.
    IReadOnlyList<double[]> Recent(double seconds);
}
