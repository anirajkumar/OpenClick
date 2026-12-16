// One photo, on request: a preview with a short countdown, then the camera is switched off. Nothing is saved.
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
    /// Returns a JPEG as base64. Cancelling (Esc) closes the camera without taking it.
    public static async Task<string> Take(CancellationToken cancel)
    {
        Window? window = null;
        MediaFrameReader? reader = null;
        var camera = new MediaCapture();
        try
        {
            await camera.InitializeAsync(new MediaCaptureInitializationSettings
            { StreamingCaptureMode = StreamingCaptureMode.Video, MemoryPreference = MediaCaptureMemoryPreference.Cpu });
            var source = camera.FrameSources.Values.FirstOrDefault(s => s.Info.SourceKind == MediaFrameSourceKind.Color)
                ?? throw new ApiException("I couldn't use the camera.");
            reader = await camera.CreateFrameReaderAsync(source, MediaEncodingSubtypes.Bgra8);
            cancel.ThrowIfCancellationRequested();

            var preview = new Image { Stretch = Stretch.UniformToFill };
            var label = new TextBlock
            { Foreground = Brushes.White, FontSize = 22, FontWeight = FontWeights.Bold, TextAlignment = TextAlignment.Center,
              VerticalAlignment = VerticalAlignment.Bottom, Margin = new(0, 0, 0, 14) };
            var grid = new Grid { Background = Brushes.Black, ClipToBounds = true };
            grid.Children.Add(preview);
            grid.Children.Add(label);
            window = Overlay.Make();
            window.Width = 480;
            window.Height = 360;
            window.WindowStartupLocation = WindowStartupLocation.CenterScreen;
            window.Content = grid;
            window.Show();

            BitmapSource? latest = null;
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
            for (var seconds = 3; seconds > 0; seconds--)
            {
                label.Text = $"Photo in {seconds} · Esc to cancel";
                await Task.Delay(1000, cancel);
            }
            var photo = latest ?? throw new ApiException("The camera sent no picture.");
            SystemSounds.Asterisk.Play();
            return Shrink(photo);
        }
        catch (UnauthorizedAccessException)
        {
            throw new ApiException("Turn on camera access for desktop apps in Windows Settings > Privacy & security > Camera.");
        }
        catch (System.Runtime.InteropServices.COMException) { throw new ApiException("I couldn't use the camera."); }
        finally
        {
            window?.Close();
            reader?.Dispose();
            camera.Dispose();
        }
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
