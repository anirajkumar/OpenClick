// The camera, looked at about once a second for a face. Faces are found by Windows on this PC.
using System;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading.Tasks;
using Windows.Graphics.Imaging;
using Windows.Media.Capture;
using Windows.Media.FaceAnalysis;
using Windows.Media.MediaProperties;
using Windows.Storage.Streams;

namespace OpenClick;

internal sealed class GuardCamera : IDisposable
{
    private readonly MediaCapture camera = new();
    private FaceDetector? detector;

    /// The latest picture, kept in memory until it is worth saving.
    public byte[]? Last { get; private set; }

    public async Task Open()
    {
        await camera.InitializeAsync(new MediaCaptureInitializationSettings { StreamingCaptureMode = StreamingCaptureMode.Video, MemoryPreference = MediaCaptureMemoryPreference.Cpu });
        detector = await FaceDetector.CreateAsync();
    }

    public async Task<bool> SeesFace()
    {
        using var stream = new InMemoryRandomAccessStream();
        await camera.CapturePhotoToStreamAsync(ImageEncodingProperties.CreateJpeg(), stream);
        var bytes = new byte[stream.Size];
        stream.Seek(0);
        await stream.ReadAsync(bytes.AsBuffer(), (uint)bytes.Length, InputStreamOptions.None);
        Last = bytes;
        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        using var picture = await decoder.GetSoftwareBitmapAsync();
        using var gray = SoftwareBitmap.Convert(picture, BitmapPixelFormat.Gray8);
        return detector != null && (await detector.DetectFacesAsync(gray)).Count > 0;
    }

    public void Dispose() => camera.Dispose();
}
