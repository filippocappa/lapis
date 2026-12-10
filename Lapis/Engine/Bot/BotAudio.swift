import AVFoundation

/// The call as the bot hears it: 16 kHz mono from inside the meeting's page, every remote voice mixed.
/// Read like `SystemAudio` (positions counted from the start, older audio dropped once cut), so the meeting
/// pipeline takes it the same way. Samples arrive with their position in the page's audio clock: a gap
/// (the page throttled, a chunk lost) is filled with silence so times stay true.
nonisolated final class BotAudio: CallSound, @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var base = 0
    private var peak: Float = 0
    private var hearers: [String: Clip.Listener] = [:]

    var sampleCount: Int { lock.withLock { base + samples.count } }

    /// The loudest moment so far.
    var peakRMS: Float { lock.withLock { peak } }

    func listen(_ name: String, _ listener: Clip.Listener?) { lock.withLock { hearers[name] = listener } }

    /// `chunk` starts at `position` (frames since the page's audio began). Overlaps are dropped, gaps filled.
    func add(_ chunk: [Float], at position: Int) {
        guard !chunk.isEmpty else { return }
        var piece = chunk
        var start = position
        let listeners: [Clip.Listener]
        lock.lock()
        let end = base + samples.count
        if start < end {
            let skip = end - start
            guard skip < piece.count else { lock.unlock(); return }
            piece.removeFirst(skip)
            start = end
        } else if start > end {
            // At most a minute of silence: a jump further than that is a clock gone wrong, not a gap.
            let gap = min(start - end, Int(Clip.sampleRate) * 60)
            samples.append(contentsOf: [Float](repeating: 0, count: gap))
            start = end + gap
        }
        samples.append(contentsOf: piece)
        let rms = (piece.reduce(0) { $0 + $1 * $1 } / Float(piece.count)).squareRoot()
        peak = max(peak, rms)
        listeners = Array(hearers.values)
        lock.unlock()

        guard !listeners.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(piece.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(piece.count)
        piece.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: piece.count) }
        for hear in listeners { hear(buffer, start) }
    }

    /// Samples between two positions counted from the start; anything already dropped is skipped.
    func samples(from start: Int, to end: Int) -> [Float] {
        lock.withLock {
            let s = max(start - base, 0), e = min(end - base, samples.count)
            return s < e ? Array(samples[s..<e]) : []
        }
    }

    func discard(upTo position: Int) {
        lock.withLock {
            let n = min(max(position - base, 0), samples.count)
            guard n > 0 else { return }
            samples.removeFirst(n)
            base += n
        }
    }
}
