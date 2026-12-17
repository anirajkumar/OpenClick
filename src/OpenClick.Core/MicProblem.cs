// Why listening can't work, in plain words.
namespace OpenClick.Core;

public static class MicProblem
{
    /// Null count: Windows would not say, so only the error is used.
    public static string Explain(int? microphones, uint hresult, string detail) =>
        microphones == 0 ? "No microphone found. Plug one in, or check it is enabled in Windows Sound settings."
        : hresult == 0x80045509 ? "Turn on Online speech recognition in Windows Settings (OpenClick Settings has a button)."
        : hresult == 0x80070005 ? "Windows is blocking the microphone. Allow it under Settings, Privacy and security, Microphone."
        : hresult == 0x8004503A ? "Windows has no speech language installed for this. Add one under Settings, Time and language, Speech."
        : "Speech recognition is unavailable: " + detail;
}
