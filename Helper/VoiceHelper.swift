import Foundation
import SherpaOnnx

// The offline voice, in its own process: OpenClick itself never loads the speech libraries, and all
// of the model's memory comes back when this quits. It has no permissions and opens no connections.
//
//   openclick-voice <model folder>
//   in:  one JSON line per sentence: {"text": "...", "language": "en", "voice": 0}
//   out: a 4-byte length (little endian), then a WAV file. Length 0 means it could not.

struct Request: Decodable {
    let text: String
    let language: String
    let voice: Int32
}

@main
enum VoiceHelper {
    static let idleSeconds: Int32 = 300

    static func main() {
        guard CommandLine.arguments.count > 1 else { exit(2) }
        // The libraries may print to standard output, which carries the sound: keep the pipe for ourselves.
        let out = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        signal(SIGPIPE, SIG_IGN)
        guard let voice = load(CommandLine.arguments[1]) else { exit(1) }

        var waiting = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            while let end = waiting.firstIndex(of: 10) {
                let line = waiting[waiting.startIndex..<end]
                let sound = (try? JSONDecoder().decode(Request.self, from: Data(line))).flatMap { speak($0, with: voice) } ?? Data()
                waiting = Data(waiting[(end + 1)...])
                var length = UInt32(sound.count).littleEndian
                guard send(Data(bytes: &length, count: 4) + sound, to: out) else { exit(0) }
            }
            var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            guard poll(&input, 1, idleSeconds * 1000) > 0 else { exit(0) }   // idle: give the memory back
            let count = read(STDIN_FILENO, &chunk, chunk.count)
            guard count > 0 else { exit(0) }                                   // OpenClick has gone
            waiting.append(contentsOf: chunk[0..<count])
        }
    }

    private static func load(_ folder: String) -> OpaquePointer? {
        var strings: [UnsafeMutablePointer<CChar>?] = []
        defer { strings.forEach { free($0) } }
        func c(_ text: String) -> UnsafePointer<CChar>? { strings.append(strdup(text)); return UnsafePointer(strings.last!) }
        func file(_ name: String) -> UnsafePointer<CChar>? { c(folder + "/" + name) }
        var config = SherpaOnnxOfflineTtsConfig()
        config.model.supertonic.duration_predictor = file("duration_predictor.int8.onnx")
        config.model.supertonic.text_encoder = file("text_encoder.int8.onnx")
        config.model.supertonic.vector_estimator = file("vector_estimator.int8.onnx")
        config.model.supertonic.vocoder = file("vocoder.int8.onnx")
        config.model.supertonic.tts_json = file("tts.json")
        config.model.supertonic.unicode_indexer = file("unicode_indexer.bin")
        config.model.supertonic.voice_style = file("voice.bin")
        config.model.num_threads = 2
        config.model.provider = c("cpu")
        config.max_num_sentences = 1
        return SherpaOnnxCreateOfflineTts(&config)
    }

    private static func speak(_ request: Request, with voice: OpaquePointer) -> Data? {
        guard let extra = try? JSONSerialization.data(withJSONObject: ["lang": request.language]) else { return nil }
        var config = SherpaOnnxGenerationConfig()
        config.sid = request.voice
        config.speed = 1.05
        config.num_steps = 8
        config.silence_scale = 0.2
        let audio = String(decoding: extra, as: UTF8.self).withCString { extra in
            config.extra = extra
            return SherpaOnnxOfflineTtsGenerateWithConfig(voice, request.text, &config, nil, nil)
        }
        guard let audio else { return nil }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        guard audio.pointee.n > 0, let samples = audio.pointee.samples else { return nil }
        let rate = Int(audio.pointee.sample_rate)
        let all = UnsafeBufferPointer(start: samples, count: Int(audio.pointee.n))
        // Each clip has quiet ends, which add up to a long gap between sentences.
        guard let first = all.firstIndex(where: { abs($0) > 0.01 }), let last = all.lastIndex(where: { abs($0) > 0.01 }) else { return nil }
        let heard = max(0, first - rate / 20)..<min(all.count, last + rate / 4)
        return wav(UnsafeBufferPointer(rebasing: all[heard]), rate: UInt32(rate))
    }

    private static func wav(_ samples: UnsafeBufferPointer<Float>, rate: UInt32) -> Data {
        var data = Data()
        func number<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let size = UInt32(samples.count * 2)
        data.append(contentsOf: "RIFF".utf8); number(36 + size); data.append(contentsOf: "WAVEfmt ".utf8)
        number(UInt32(16)); number(UInt16(1)); number(UInt16(1)); number(rate); number(rate * 2); number(UInt16(2)); number(UInt16(16))
        data.append(contentsOf: "data".utf8); number(size)
        let pcm = samples.map { Int16(max(-1, min(1, $0.isFinite ? $0 : 0)) * 32_767).littleEndian }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    private static func send(_ data: Data, to file: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(file, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                sent += count
            }
            return true
        }
    }
}
