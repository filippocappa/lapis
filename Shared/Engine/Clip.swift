import AVFoundation

/// A recording that hands its audio to listeners as it comes in: the Mac's mic and the call's other side,
/// the iPhone's mic. For the live captions and the live voices.
nonisolated protocol LiveSource: AnyObject, Sendable {
    /// Hands every bit heard from now on to `listener` too, under `name` (nil stops it).
    func listen(_ name: String, _ listener: Clip.Listener?)
}

/// 16 kHz mono audio, what every speech model here takes: how much of it is talk, where it pauses, and
/// making quiet speech louder. Shared by the Mac's recorder and the iPhone's.
nonisolated enum Clip {
    static let sampleRate: Double = 16_000

    /// Gets each bit of a recording as it comes in, on the audio thread: 16 kHz mono Float32, and the
    /// position of its first sample in the recording.
    typealias Listener = @Sendable (AVAudioPCMBuffer, Int) -> Void

    /// Roughly how many seconds of the clip sound like a voice: 20 ms frames well above the room's
    /// background noise. The first and last moments are skipped because they hold the click of the
    /// ⌘ taps, which on an otherwise silent clip is enough for Whisper to invent "Thank you".
    static func speechSeconds(_ samples: [Float]) -> Double {
        let frame = Int(sampleRate * 0.02)
        let start = Int(sampleRate * 0.15), end = samples.count - Int(sampleRate * 0.25)
        guard end - start >= frame else { return 0 }
        var rms: [Float] = []
        var i = start
        while i + frame <= end {
            var sum: Float = 0
            for j in i..<(i + frame) { sum += samples[j] * samples[j] }
            rms.append((sum / Float(frame)).squareRoot())
            i += frame
        }
        let floor = rms.sorted()[rms.count / 5]
        let threshold = max(floor * 4, 0.0012)
        return Double(rms.filter { $0 > threshold }.count) * 0.02
    }

    /// Where to split a long recording: the middle of the latest pause of at least 0.45 s in the last
    /// `lookback` samples, as an index into `samples`. nil if there's no pause there.
    /// "Pause" uses the same idea of quiet as speechSeconds: well under the room's background level times four.
    static func pause(in samples: [Float], lookback: Int) -> Int? {
        let frame = Int(sampleRate * 0.02)
        let count = samples.count / frame
        guard count > 50 else { return nil }
        var rms = [Float](repeating: 0, count: count)
        for f in 0..<count {
            var sum: Float = 0
            for j in (f * frame)..<((f + 1) * frame) { sum += samples[j] * samples[j] }
            rms[f] = (sum / Float(frame)).squareRoot()
        }
        let threshold = max(rms.sorted()[count / 5] * 4, 0.0012)
        let first = max(0, count - lookback / frame)
        var f = count - 1, runEnd = -1
        while f >= first {
            if rms[f] <= threshold {
                if runEnd < 0 { runEnd = f }
                if runEnd - f + 1 >= 23 { return (f + runEnd) / 2 * frame + frame / 2 }
            } else {
                runEnd = -1
            }
            f -= 1
        }
        return nil
    }

    /// Whisper mode: brings quiet speech up to a normal level before it's transcribed,
    /// so talking softly works. Loud recordings pass through untouched.
    static func boost(_ samples: [Float]) -> [Float] {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        guard peak > 0, peak < 0.25 else { return samples }
        let gain = min(12, 0.5 / peak)
        return samples.map { $0 * gain }
    }
}

nonisolated enum Compressed {
    /// The clip as a small compressed file, for uploading. kind is "m4a" (AAC) or "flac". nil if encoding fails.
    static func encode(_ samples: [Float], kind: String, bitRate: Int = 32_000) -> Data? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-\(UUID().uuidString).\(kind)")
        defer { try? FileManager.default.removeItem(at: url) }
        var settings: [String: Any] = [AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1]
        if kind == "flac" {
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVLinearPCMBitDepthKey] = 16
        } else {
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = bitRate
        }
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buf)
        } catch { return nil }
        return try? Data(contentsOf: url)
    }
}

nonisolated enum WAV {
    /// 16-bit PCM mono WAV, small enough to upload fast (32 KB per second).
    static func encode(_ samples: [Float], sampleRate: Int = 16_000) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + byteCount)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(byteCount)
        var pcm = [Int16](repeating: 0, count: samples.count)
        for i in samples.indices { pcm[i] = Int16(max(-1, min(1, samples[i])) * 32767) }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
