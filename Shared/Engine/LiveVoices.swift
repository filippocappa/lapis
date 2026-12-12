import AVFoundation
import FluidAudio
import os

/// Who's speaking right now, for the live captions: FluidAudio's streaming Sortformer, up to four voices,
/// about two seconds behind. Fed the same 16 kHz audio as the recording, worked on its own queue. Only for the
/// screen: the note's voices still come from the whole recording at the end, which tells them apart better.
nonisolated final class LiveVoices: @unchecked Sendable {
    /// Seconds per frame of the model's answer.
    static let frame = 0.08

    /// The efficient streaming model (about two seconds behind), 6-bit. It works through 2 s of audio at a time
    /// where the balanced one did half a second: on five test meetings (Dec 2026) the balanced one kept the Neural
    /// Engine busy 6 times as long (t1: 26 s against 4 s for 2 minutes), and this one put the right person on as
    /// much of the talk or more (t2 93 → 97%, t3 67 → 70%, AMI 80 → 81%, 95 → 95%) and heard as many voices.
    /// The config must be the one the model was built with, or it runs wrong and slow (FluidAudio #726).
    static let config: SortformerConfig = {
        var c = SortformerConfig.efficientV2_1
        #if DEBUG
        // -liveModel balanced: the one before, to compare (-testLiveVoices).
        if UserDefaults.standard.string(forKey: "liveModel") == "balanced" { c = .balancedV2_1 }
        #endif
        c.precision = .palettized
        return c
    }()

    static var folder: URL {
        Voices.folder.deletingLastPathComponent().appendingPathComponent("live-speakers", isDirectory: true)
    }

    /// Whether the model is on this device already.
    static var isDownloaded: Bool {
        guard let bundle = ModelNames.Sortformer.bundle(for: config) else { return false }
        let found = try? FileManager.default.subpathsOfDirectory(atPath: folder.path)
        return found?.contains { $0.hasSuffix(bundle) } ?? false
    }

    private var diarizer: SortformerDiarizer?
    private let queue = DispatchQueue(label: "com.fcappa.Lapis.live-voices", qos: .userInitiated)
    private let lock = NSLock()
    private let log = Logger(subsystem: "com.fcappa.Lapis", category: "meetings")
    /// Who speaks in each frame (-1 for nobody): first the settled ones, then the ones that may still change.
    private var settled: [Int8] = []
    private var maybe: [Int8] = []
    /// Where the first frame starts in the recording, in samples.
    private var origin: Int?
    /// What's heard while the model loads (it takes a while), worked through once it's ready.
    private var waiting: [Float] = []
    /// Samples handed over and not worked on yet, to notice when it falls behind.
    private var backlog = 0
    private var warned = false
    /// Working through what was heard while loading: behind on purpose.
    private var catchingUp = false
    private var stopped = false
    private var loading: Task<Void, Never>?
    /// Told after each answer, on the main actor.
    private let changed: @MainActor @Sendable () -> Void

    /// Starts loading the model, fetching it the first time; what's heard meanwhile waits for it.
    /// `changed` is called on the main actor after each answer.
    init(changed: @escaping @MainActor @Sendable () -> Void) {
        self.changed = changed
        loading = Task.detached(priority: .userInitiated) { [weak self] in
            let started = Date()
            do {
                let models = try await SortformerModels.loadFromHuggingFace(config: Self.config, cacheDirectory: Self.folder,
                                                                          computeUnits: Voices.units)
                let diarizer = SortformerDiarizer(config: Self.config)
                diarizer.initialize(models: models)
                guard let self else { return }
                self.log.notice("live voices ready in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
                self.ready(diarizer)
            } catch {
                self?.log.error("live voices didn't load: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func ready(_ diarizer: SortformerDiarizer) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { diarizer.cleanup(); return }
        self.diarizer = diarizer
        let waiting = self.waiting
        self.waiting = []
        catchingUp = !waiting.isEmpty
        // Queued while holding the lock, so it goes before anything heard from now on.
        if !waiting.isEmpty { queue.async { [self] in work(waiting, diarizer) } }
    }

    /// What the recorder hands each bit of audio to.
    var listener: Clip.Listener {
        { [weak self] buffer, position in self?.push(buffer, at: position) }
    }

    private func push(_ buffer: AVAudioPCMBuffer, at position: Int) {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        lock.lock()
        defer { lock.unlock() }
        if stopped { return }
        if origin == nil { origin = position }
        backlog += samples.count
        guard let diarizer else {
            waiting += samples
            return
        }
        if backlog > Int(Clip.sampleRate) * 10, !warned, !catchingUp {
            warned = true
            log.error("live voices: more than 10 s behind")
        }
        queue.async { [self] in work(samples, diarizer) }
    }

    /// On the queue.
    private func work(_ samples: [Float], _ diarizer: SortformerDiarizer) {
        diarizer.addAudio(samples)
        let update: DiarizerTimelineUpdate?
        do { update = try diarizer.process() } catch {
            log.error("live voices: \(error.localizedDescription, privacy: .public)")
            update = nil
        }
        lock.lock()
        backlog -= samples.count
        if backlog < Int(Clip.sampleRate) { catchingUp = false }
        if let chunk = update?.chunkResult { take(chunk) }
        let stopped = self.stopped
        lock.unlock()
        if update != nil, !stopped { Task { @MainActor in self.changed() } }
    }

    /// Keeps the loudest voice of each frame, if any is more likely than not. Holding the lock.
    private func take(_ chunk: DiarizerChunkResult) {
        let n = Self.config.numSpeakers
        func voices(_ p: [Float], _ count: Int) -> [Int8] {
            (0..<count).map { f in
                var best: Int8 = -1, top: Float = 0.5
                for s in 0..<n where f * n + s < p.count && p[f * n + s] > top {
                    top = p[f * n + s]
                    best = Int8(s)
                }
                return best
            }
        }
        if settled.count > chunk.startFrame { settled.removeSubrange(chunk.startFrame...) }
        if settled.count < chunk.startFrame { settled += Array(repeating: -1, count: chunk.startFrame - settled.count) }
        settled += voices(chunk.finalizedPredictions, chunk.finalizedFrameCount)
        maybe = voices(chunk.tentativePredictions, chunk.tentativeFrameCount)
    }

    /// Who spoke in each frame from `start` (seconds into the recording) on, and when the first of those
    /// frames starts. Empty before anything is known.
    func frames(from start: Double) -> (start: Double, voices: [Int8]) {
        lock.lock(); defer { lock.unlock() }
        guard let origin else { return (0, []) }
        let zero = Double(origin) / Clip.sampleRate
        let first = max(0, Int((start - zero) / Self.frame))
        let all = settled + maybe
        guard first < all.count else { return (zero + Double(all.count) * Self.frame, []) }
        return (zero + Double(first) * Self.frame, Array(all[first...]))
    }

    /// How many voices talked for at least `seconds` in all.
    func talkers(atLeast seconds: Double) -> Int {
        lock.lock(); defer { lock.unlock() }
        var frames: [Int8: Int] = [:]
        for v in settled + maybe where v >= 0 { frames[v, default: 0] += 1 }
        return frames.values.filter { Double($0) * Self.frame >= seconds }.count
    }

    #if DEBUG
    /// The model is loaded.
    var isReady: Bool { lock.withLock { diarizer != nil } }
    /// Nothing handed over is still waiting to be worked on.
    var isIdle: Bool { lock.withLock { backlog <= 0 && waiting.isEmpty } }
    #endif

    /// Stops working on what's still queued and lets the model go.
    func stop() {
        lock.lock()
        stopped = true
        waiting = []
        let diarizer = self.diarizer
        lock.unlock()
        loading?.cancel()
        if let diarizer { queue.async { diarizer.cleanup() } }
    }
}
