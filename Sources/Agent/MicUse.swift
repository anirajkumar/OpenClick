import CoreAudio
import Foundation

/// Is another app recording right now, such as a call? Only asks who has the microphone open; needs no permission.
enum MicUse {
    static let pauseKey = "OpenClickPauseOnCalls"

    /// macOS keeps its own "Hey Siri" and dictation listeners open all the time: they aren't calls.
    static func counts(_ bundle: String) -> Bool {
        let low = bundle.lowercased()
        return !["com.apple.corespeech", "com.apple.assistant", "com.apple.siri", "com.apple.speech", "com.openclick."].contains { low.hasPrefix($0) }
    }

    static func otherAppListening() -> Bool {
        guard #available(macOS 14.2, *) else { return false }   // older Macs can't say which app it is
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
            var from = address(selector), size = UInt32(MemoryLayout<T>.size)
            return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &from, 0, nil, &size, $0) == noErr }
        }
        var from = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &from, 0, nil, &size) == noErr else { return false }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &from, 0, nil, &size, &list) == noErr else { return false }
        return list.contains { process in
            var running: UInt32 = 0, pid: pid_t = 0
            guard read(process, kAudioProcessPropertyIsRunningInput, &running), running != 0,
                  read(process, kAudioProcessPropertyPID, &pid), pid != ProcessInfo.processInfo.processIdentifier else { return false }
            var bundle: Unmanaged<CFString>?
            _ = read(process, kAudioProcessPropertyBundleID, &bundle)
            return counts(bundle?.takeRetainedValue() as String? ?? "")
        }
    }
}
