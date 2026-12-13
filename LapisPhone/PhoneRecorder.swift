import AVFoundation

/// The iPhone's microphone as 16 kHz mono Float32, the same as the Mac's `AudioRecorder`, for a meeting in a
/// room. It keeps going with the screen locked (the audio background mode). A phone call or Siri pauses it:
/// the gap is filled with silence, so times in the transcript keep matching the clock.
/// The tap runs on an audio thread, so this class is not main-actor bound; the samples sit behind `lock`.
nonisolated final class PhoneRecorder: LiveSource, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    /// Samples dropped from the front with `discard(upTo:)`. Positions keep counting from the start.
    private var base = 0
    private var level: Float = 0
    /// Loudness every 50 ms, newest last, for the waveform; `meterCount` counts every slice since the start.
    private var meterLevels: [Float] = []
    private var meterCount = 0
    private var meterSum: Float = 0
    private var meterFill = 0
    /// When the newest audio came in (reference-date seconds), so the waveform can glide between deliveries.
    private var meterWall: Double = 0
    /// Also get every bit heard, at 16 kHz mono, on the audio thread, with where it starts in the recording:
    /// the live captions and the live voices.
    private var listeners: [String: Clip.Listener] = [:]
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate, channels: 1, interleaved: false)!
    /// When the mic went quiet because something else took it, to fill the gap once it's back.
    private var stoppedAt: Date?
    private var observers: [NSObjectProtocol] = []
    private(set) var isRunning = false

    /// `alongside`: for the keyboard, which keeps the mic open for minutes: music and videos keep playing
    /// (on AirPods too), and the phone's own mic hears you. A meeting takes the audio to itself.
    func start(alongside: Bool = false) async throws {
        // Off the main thread: switching the session on waits for the audio server and the engine for the mic
        // (about 75 ms each on an iPhone 15 Pro, longer when AirPods have to give the mic back). On the main
        // thread it was the tap on Record stalling (13 Dec 2026).
        try await Task.detached(priority: .userInitiated) { [self] in
            try Self.activate(alongside: alongside)
            try open()
        }.value
        isRunning = true
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                self?.interrupted(began: type == .began)
            },
            // A different mic (a headset plugged in, the route changed): the format may change with it.
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                self?.reopen()
            },
        ]
    }

    nonisolated private static func activate(alongside: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if alongside {
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker])
        } else {
            // The phone's own mic, which hears the room. Not AirPods: they'd only hear you.
            try session.setCategory(.record, mode: .default)
        }
        try session.setActive(true)
    }

    /// Installs the tap at the mic's own format and starts the engine.
    private func open() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "Lapis", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found"])
        }
        // Mono at the mic's rate first, so the converter only resamples.
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false) else {
            throw NSError(domain: "Lapis", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported microphone format"])
        }
        converter = AVAudioConverter(from: mono, to: outFormat)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: mono) { [weak self] buffer, _ in
            self?.process(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    private func interrupted(began: Bool) {
        guard isRunning else { return }
        if began {
            stoppedAt = Date()
            engine.pause()
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            reopen()
        }
    }

    /// Starts the mic again after an interruption or a route change, padding what was missed with silence.
    private func reopen() {
        guard isRunning else { return }
        let gapFrom = stoppedAt ?? Date()
        engine.stop()
        do {
            try open()
            let gap = Int(Date().timeIntervalSince(gapFrom) * Clip.sampleRate)
            if gap > 0 { lock.lock(); samples.append(contentsOf: repeatElement(0, count: gap)); lock.unlock() }
            stoppedAt = nil
        } catch {
            // Still taken: try again when the interruption ends.
            stoppedAt = gapFrom
        }
    }

    /// Whether the mic is actually listening now (not taken by a phone call).
    var listening: Bool { isRunning && stoppedAt == nil }

    /// How many samples are recorded so far.
    var sampleCount: Int { lock.lock(); defer { lock.unlock() }; return base + samples.count }

    /// Loudness of the last bit heard, 0 to 1.
    var currentLevel: Float { lock.lock(); defer { lock.unlock() }; return level }

    /// How many 50 ms slices one second has, for the waveform.
    static let meterRate = 20.0

    /// The newest `count` loudness slices (oldest first), how many there have been, and when the last came in.
    func meter(last count: Int) -> (levels: [Float], total: Int, wall: Double) {
        lock.lock(); defer { lock.unlock() }
        return (Array(meterLevels.suffix(count)), meterCount, meterWall)
    }

    /// Hands every bit heard from now on to `listener` too, under `name` (nil stops it).
    func listen(_ name: String, _ listener: Clip.Listener?) {
        lock.lock(); listeners[name] = listener; lock.unlock()
    }

    /// A copy of part of the recording. Positions count from the start; anything discarded is skipped.
    func samples(from start: Int, to end: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let s = max(start - base, 0), e = min(end - base, samples.count)
        return s < e ? Array(samples[s..<e]) : []
    }

    /// Frees everything before `position`, once it's been transcribed, so an hour stays small.
    func discard(upTo position: Int) {
        lock.lock(); defer { lock.unlock() }
        let n = min(max(position - base, 0), samples.count)
        guard n > 0 else { return }
        samples.removeFirst(n)
        base += n
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // Back to playing recordings with the ring switch on silent, as the app does otherwise.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let n = Int(out.frameLength)
        let chunk = UnsafeBufferPointer(start: ch, count: n)
        var sum: Float = 0
        for s in chunk { sum += s * s }
        let slice = Int(Clip.sampleRate / Self.meterRate)
        lock.lock()
        let position = base + samples.count
        samples.append(contentsOf: chunk)
        level = Self.loudness(sum / Float(n))
        // The waveform's slices: the mic delivers about a tenth of a second at a time, cut finer here.
        for s in chunk {
            meterSum += s * s
            meterFill += 1
            if meterFill == slice {
                meterLevels.append(Self.loudness(meterSum / Float(slice)))
                meterCount += 1
                meterSum = 0
                meterFill = 0
            }
        }
        if meterLevels.count > 400 { meterLevels.removeFirst(meterLevels.count - 200) }
        meterWall = Date.timeIntervalSinceReferenceDate
        let listeners = self.listeners.values
        lock.unlock()
        for listener in listeners { listener(out, position) }
    }

    /// Speech loudness (about 0.005 to 0.2 RMS) onto 0...1, on a log scale.
    private static func loudness(_ meanSquare: Float) -> Float {
        let db = 10 * log10(max(meanSquare, 1e-12))
        return min(1, max(0, (db + 50) / 40))
    }
}
