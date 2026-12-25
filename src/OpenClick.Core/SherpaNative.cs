// The parts of sherpa-onnx 2.0.4's C API that offline speech needs, laid out exactly as in its c-api.h.
// Sizes were checked against the header compiled with clang (see the test). Loaded only in the voice helper process.
using System.Runtime.InteropServices;

namespace OpenClick.Core;

[StructLayout(LayoutKind.Sequential)] public struct SherpaVits { public IntPtr Model, Lexicon, Tokens, DataDir; public float NoiseScale, NoiseScaleW, LengthScale; public IntPtr DictDir; }
[StructLayout(LayoutKind.Sequential)] public struct SherpaMatcha { public IntPtr AcousticModel, Vocoder, Lexicon, Tokens, DataDir; public float NoiseScale, LengthScale; public IntPtr DictDir; }
[StructLayout(LayoutKind.Sequential)] public struct SherpaKokoro { public IntPtr Model, Voices, Tokens, DataDir; public float LengthScale; public IntPtr DictDir, Lexicon, Lang; }
[StructLayout(LayoutKind.Sequential)] public struct SherpaKitten { public IntPtr Model, Voices, Tokens, DataDir; public float LengthScale; public IntPtr Lexicon; }
[StructLayout(LayoutKind.Sequential)] public struct SherpaZipvoice { public IntPtr Tokens, Encoder, Decoder, Vocoder, DataDir, Lexicon; public float FeatScale, TShift, TargetRms, GuidanceScale; }
[StructLayout(LayoutKind.Sequential)] public struct SherpaPocket { public IntPtr LmFlow, LmMain, Encoder, Decoder, TextConditioner, VocabJson, TokenScoresJson; public int VoiceEmbeddingCacheCapacity; }
[StructLayout(LayoutKind.Sequential)] public struct SherpaSupertonic { public IntPtr DurationPredictor, TextEncoder, VectorEstimator, Vocoder, TtsJson, UnicodeIndexer, VoiceStyle; }

[StructLayout(LayoutKind.Sequential)]
public struct SherpaModel
{
    public SherpaVits Vits;
    public int NumThreads, Debug;
    public IntPtr Provider;
    public SherpaMatcha Matcha;
    public SherpaKokoro Kokoro;
    public SherpaKitten Kitten;
    public SherpaZipvoice Zipvoice;
    public SherpaPocket Pocket;
    public SherpaSupertonic Supertonic;
}

[StructLayout(LayoutKind.Sequential)]
public struct SherpaTtsConfig { public SherpaModel Model; public IntPtr RuleFsts; public int MaxNumSentences; public IntPtr RuleFars; public float SilenceScale; }

[StructLayout(LayoutKind.Sequential)]
public struct SherpaGenerationConfig
{
    public float SilenceScale, Speed;
    public int Sid;
    public IntPtr ReferenceAudio;
    public int ReferenceAudioLen, ReferenceSampleRate;
    public IntPtr ReferenceText;
    public int NumSteps;
    public IntPtr Extra, PhonemeCodepoints, PhonemeCodepointsLens;
    public int PhonemeCodepointsNumSentences;
    public IntPtr Tokens, TokensLens;
    public int TokensNumSentences;
}

[StructLayout(LayoutKind.Sequential)] public struct SherpaAudio { public IntPtr Samples; public int N, SampleRate; }

public static class Sherpa
{
    private const string Dll = "sherpa-onnx-c-api";
    [DllImport(Dll)] public static extern IntPtr SherpaOnnxCreateOfflineTts(ref SherpaTtsConfig config);
    [DllImport(Dll)] public static extern void SherpaOnnxDestroyOfflineTts(IntPtr tts);
    [DllImport(Dll)] public static extern IntPtr SherpaOnnxOfflineTtsGenerateWithConfig(IntPtr tts, IntPtr text, ref SherpaGenerationConfig config, IntPtr callback, IntPtr arg);
    [DllImport(Dll)] public static extern void SherpaOnnxDestroyOfflineTtsGeneratedAudio(IntPtr audio);
}
