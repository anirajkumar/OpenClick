// The default microphone as 16 kHz mono samples, for cloud transcription. Held in memory only.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using OpenClick.Core;

namespace OpenClick;

internal sealed class Recorder : IDisposable
{
    private const int Rate = 16_000, Chunk = Rate / 10 * 2, Count = 4, Done = 1;

    [StructLayout(LayoutKind.Sequential)] private struct Format { public ushort tag, channels; public uint rate, bytesPerSecond; public ushort align, bits, extra; }
    [StructLayout(LayoutKind.Sequential)] private struct Header { public IntPtr data; public int length, recorded; public IntPtr user; public uint flags, loops; public IntPtr next, reserved; }

    [DllImport("winmm.dll")] private static extern int waveInOpen(out IntPtr handle, int device, ref Format format, IntPtr callback, IntPtr instance, int flags);
    [DllImport("winmm.dll")] private static extern int waveInPrepareHeader(IntPtr handle, IntPtr header, int size);
    [DllImport("winmm.dll")] private static extern int waveInUnprepareHeader(IntPtr handle, IntPtr header, int size);
    [DllImport("winmm.dll")] private static extern int waveInAddBuffer(IntPtr handle, IntPtr header, int size);
    [DllImport("winmm.dll")] private static extern int waveInStart(IntPtr handle);
    [DllImport("winmm.dll")] private static extern int waveInReset(IntPtr handle);
    [DllImport("winmm.dll")] private static extern int waveInClose(IntPtr handle);

    private readonly MemoryStream pcm = new();
    private readonly IntPtr[] headers = new IntPtr[Count];
    private readonly object gate = new();
    private IntPtr device;
    private Timer? timer;
    private int next, quiet, total;
    private static readonly int Size = Marshal.SizeOf<Header>();

    /// Something louder than background noise was heard.
    public bool HeardSound { get; private set; }
    /// Raised once: a pause after speech, a long silence, or the longest recording.
    public event Action? Finished;

    public void Start()
    {
        var format = new Format { tag = 1, channels = 1, rate = Rate, bytesPerSecond = Rate * 2, align = 2, bits = 16 };
        if (waveInOpen(out device, -1, ref format, IntPtr.Zero, IntPtr.Zero, 0) != 0)
            throw new InvalidOperationException("Windows could not open the microphone.");
        for (var i = 0; i < Count; i++)
        {
            headers[i] = Marshal.AllocHGlobal(Size);
            Marshal.StructureToPtr(new Header { data = Marshal.AllocHGlobal(Chunk), length = Chunk }, headers[i], false);
            waveInPrepareHeader(device, headers[i], Size);
            waveInAddBuffer(device, headers[i], Size);
        }
        waveInStart(device);
        timer = new(_ => Drain(), null, 50, 50);
    }

    private void Drain()
    {
        var finished = false;
        lock (gate)
        {
            if (device == IntPtr.Zero) return;
            for (var i = 0; i < Count; i++)
            {
                var header = Marshal.PtrToStructure<Header>(headers[next]);
                if ((header.flags & Done) == 0) break;
                var bytes = new byte[header.recorded];
                Marshal.Copy(header.data, bytes, 0, bytes.Length);
                pcm.Write(bytes);
                total++;
                if (CloudSpeech.Loudness(bytes) > 0.015) { HeardSound = true; quiet = 0; } else quiet++;
                // Counted in tenths of a second: 2.5 s after speech, 8 s of nothing, 30 s at most.
                if ((HeardSound && quiet == 25) || (!HeardSound && total == 80) || total == 300) finished = true;
                waveInAddBuffer(device, headers[next], Size);
                next = (next + 1) % Count;
            }
        }
        if (finished) Finished?.Invoke();
    }

    public byte[] Stop()
    {
        Drain();
        var wav = CloudSpeech.Wav(pcm.ToArray(), Rate);
        Dispose();
        return wav;
    }

    public void Dispose()
    {
        timer?.Dispose();
        lock (gate)
        {
            if (device == IntPtr.Zero) return;
            waveInReset(device);
            foreach (var header in headers)
            {
                if (header == IntPtr.Zero) continue;
                waveInUnprepareHeader(device, header, Size);
                Marshal.FreeHGlobal(Marshal.PtrToStructure<Header>(header).data);
                Marshal.FreeHGlobal(header);
            }
            waveInClose(device);
            device = IntPtr.Zero;
        }
    }
}
