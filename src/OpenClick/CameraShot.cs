// A preview that stays until closed. A picture is taken only when you ask something; nothing is sent otherwise or saved.
using System;
using System.IO;
using System.Linq;
using System.Media;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using OpenClick.Core;
using Windows.Graphics.Imaging;
using Windows.Media.Capture;
using Windows.Media.Capture.Frames;
using Windows.Media.MediaProperties;

namespace OpenClick;

internal static class CameraShot
{
    private const string Hint = "Ask me anything · say “close the camera”";
    private static Window? window;
    private static MediaCapture? camera;
    private static MediaFrameReader? reader;
    private static TextBlock? label;
    private static volatile BitmapSource? latest;

    public static bool IsOpen => window != null;

    public static async Task Open(CancellationToken cancel)
    {
        if (IsOpen) return;
        try
        {
            latest = null;
            camera = new MediaCapture();
            await camera.InitializeAsync(new MediaCaptureInitializationSettings
            { StreamingCaptureMode = StreamingCaptureMode.Video, MemoryPreference = MediaCaptureMemoryPreference.Cpu });
            var source = camera.FrameSources.Values.FirstOrDefault(s => s.Info.SourceKind == MediaFrameSourceKind.Color)
                ?? throw new ApiException("I couldn't use the camera.");
            reader = await camera.CreateFrameReaderAsync(source, MediaEncodingSubtypes.Bgra8);
            cancel.ThrowIfCancellationRequested();

            var preview = new Image { Stretch = Stretch.UniformToFill };
            label = new TextBlock
            { Text = Hint, Foreground = Brushes.White, FontSize = 14, FontWeight = FontWeights.Bold, TextAlignment = TextAlignment.Center,
              VerticalAlignment = VerticalAlignment.Bottom, Margin = new(0, 0, 0, 10) };
            var close = new Button { Content = "✕", Width = 30, Height = 26, Margin = new(8),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top };
            System.Windows.Automation.AutomationProperties.SetName(close, "Close the camera");
            close.Click += (_, _) => Close();
            var grid = new Grid { Background = Brushes.Black, ClipToBounds = true };
            grid.Children.Add(preview);
            grid.Children.Add(label);
            grid.Children.Add(close);
            var area = SystemParameters.WorkArea;
            window = new Window
            {
                WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, Topmost = true, ShowInTaskbar = false, ShowActivated = false,
                Width = 400, Height = 300, Left = area.Right - 420, Top = area.Bottom - 320, Content = grid,
            };
            window.MouseLeftButtonDown += (s, _) => ((Window)s).DragMove();
            window.Show();

            reader.FrameArrived += (sender, _) =>
            {
                using var frame = sender.TryAcquireLatestFrame();
                if (frame?.VideoMediaFrame?.SoftwareBitmap is not { } raw) return;
                using var bitmap = SoftwareBitmap.Convert(raw, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore);
                var pixels = new byte[bitmap.PixelWidth * bitmap.PixelHeight * 4];
                bitmap.CopyToBuffer(pixels.AsBuffer());
                var picture = BitmapSource.Create(bitmap.PixelWidth, bitmap.PixelHeight, 96, 96, PixelFormats.Bgr32, null, pixels, bitmap.PixelWidth * 4);
                picture.Freeze();
                latest = picture;
                preview.Dispatcher.BeginInvoke(() => preview.Source = picture);
            };
            if (await reader.StartAsync() != MediaFrameReaderStartStatus.Success) throw new ApiException("I couldn't use the camera. Is another app using it?");
        }
        catch (UnauthorizedAccessException)
        {
            Close();
            throw new ApiException("Turn on camera access for desktop apps in Windows Settings > Privacy & security > Camera.");
        }
        catch (System.Runtime.InteropServices.COMException) { Close(); throw new ApiException("I couldn't use the camera."); }
        catch { Close(); throw; }
    }

    public static void Close()
    {
        window?.Close();
        reader?.Dispose();
        camera?.Dispose();
        (window, reader, camera, latest) = (null, null, null, null);
    }

    /// Photos as base64 JPEGs: one, or a few a second apart to follow movement.
    public static async Task<string[]> Take(int count, int countdown, CancellationToken cancel)
    {
        await Open(cancel);
        try
        {
            for (var seconds = countdown; seconds > 0; seconds--)
            {
                label!.Text = $"Photo in {seconds}";
                await Task.Delay(1000, cancel);
            }
            var frames = new string[count];
            for (var i = 0; i < count; i++)
            {
                if (count > 1) label!.Text = $"Watching {i + 1} of {count}";
                if (i > 0) await Task.Delay(1000, cancel);
                for (var wait = 0; latest == null && IsOpen && wait < 30; wait++) await Task.Delay(100, cancel);
                if (!IsOpen) throw new OperationCanceledException();
                frames[i] = Shrink(latest ?? throw new ApiException("The camera sent no picture."));
            }
            SystemSounds.Asterisk.Play();
            return frames;
        }
        finally { if (label != null) label.Text = Hint; }
    }

    /// No bigger than 1280 on the long side: enough to read a label, cheap to send.
    private static string Shrink(BitmapSource photo)
    {
        var factor = Math.Min(1.0, 1280.0 / Math.Max(photo.PixelWidth, photo.PixelHeight));
        var encoder = new JpegBitmapEncoder { QualityLevel = 70 };
        encoder.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(new TransformedBitmap(photo, new ScaleTransform(factor, factor))));
        using var stream = new MemoryStream();
        encoder.Save(stream);
        return Convert.ToBase64String(stream.ToArray());
    }
}
