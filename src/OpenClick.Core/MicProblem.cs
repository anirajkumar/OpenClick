// Why listening can't work, in plain words.
namespace OpenClick.Core;

public static class MicProblem
{
    /// Listening worked but no words came: what Windows complained of, if anything.
    public static string NothingHeard(string? complaint) => complaint switch
    {
        "NoSignal" or "MicrophoneUnavailable" => "No sound reached Windows. Choose the right microphone in Sound settings and check it isn't muted.",
        "TooQuiet" => "Your voice was too quiet. Move closer, or raise the microphone volume in Sound settings.",
        "TooLoud" => "The sound was too loud. Lower the microphone volume in Sound settings.",
        "TooNoisy" or "AudioQualityFailure" => "There was too much noise, or poor audio, for Windows to make out words.",
        "TooFast" => "That was too fast for Windows. Try a little slower.",
        "TooSlow" => "That was too slow for Windows. Try a normal pace.",
        "NetworkFailure" => "Windows could not reach Microsoft's speech service. Check your internet connection.",
        "TopicLanguageNotSupported" or "GrammarLanguageMismatch" => "This speech language can't be used for talking. Pick another in Run setup again.",
        null => "I heard nothing. Check the microphone and speech language in Run setup again.",
        _ => $"Windows stopped listening: {complaint}.",
    };

    /// Null count: Windows would not say, so only the error is used.
    public static string Explain(int? microphones, uint hresult, string detail) =>
        microphones == 0 ? "No microphone found. Plug one in, or check it is enabled in Windows Sound settings."
        : hresult == 0x80045509 ? "Turn on Online speech recognition in Windows Settings (OpenClick Settings has a button)."
        : hresult == 0x80070005 ? "Windows is blocking the microphone. Allow it under Settings, Privacy and security, Microphone."
        : hresult == 0x8004503A ? "Windows has no speech language installed for this. Add one under Settings, Time and language, Speech."
        : hresult == 0x800455BC ? "Windows has no speech pack for this language. Add it under Settings, Time and language, Speech, or pick another."
        : $"Speech recognition is unavailable: {detail.Trim()} (error 0x{hresult:X8})";
}
