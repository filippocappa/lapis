import AVFoundation
import AudioToolbox
import CoreAudio

/// The other side of a call as the meeting notes read it: positions counted from the start, older audio
/// dropped once cut. `SystemAudio` when you're in the call, `BotAudio` when the bot went instead.
nonisolated protocol CallSound: LiveSource {
    var sampleCount: Int { get }
    /// The loudest moment so far.
    var peakRMS: Float { get }
    func samples(from start: Int, to end: Int) -> [Float]
    func discard(upTo position: Int)
}

/// The sound other apps are playing (the other people on a call), through a Core Audio process tap.
/// Nothing joins the call: macOS hands us a copy of what the meeting app sends to the speakers.
///
/// Needs the "System Audio Recording" permission (`NSAudioCaptureUsageDescription`). When it's refused,
/// the tap still runs but delivers silence, so callers watch `peakRMS` rather than waiting for an error.
/// Audio comes in on a Core Audio thread, so shared state sits behind `lock`, like `AudioRecorder`.
nonisolated final class SystemAudio: CallSound, @unchecked Sendable {
    /// An app process Core Audio knows about.
    struct Process: Sendable, CustomStringConvertible {
        let object: AudioObjectID
        let pid: pid_t
        let bundleID: String
        /// Using a microphone right now.
        let input: Bool
        /// Playing sound right now.
        let output: Bool

        var description: String { "\(bundleID) pid \(pid)\(input ? " mic" : "")\(output ? " sound" : "")" }
    }

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate,
                                          channels: 1, interleaved: false)!
    private let queue = DispatchQueue(label: "verbatim.systemaudio", qos: .userInitiated)
    /// Property listeners only post here; the rebuild itself runs on `control`, so removing a listener never waits on a rebuild.
    private let listenQueue = DispatchQueue(label: "verbatim.systemaudio.listen")
    private let control = DispatchQueue(label: "verbatim.systemaudio.control", qos: .userInitiated)

    private let lock = NSLock()
    private var samples: [Float] = []
    /// Also get every bit heard as it comes in: the live captions and voices.
    private var hearers: [String: Clip.Listener] = [:]
    /// How many samples were dropped from the front, so indexes stay the same for the whole call.
    private var base = 0
    private var peak: Float = 0
    /// When it started (uptime, ns): the tap only sends audio while something plays, so the silence before and
    /// between is put back by the clock. Without it the call ran 3.5 s ahead of the mic (Dec 2026), and its
    /// lines and the mic's no longer lined up.
    private var startedAt: UInt64 = 0

    /// Guards the Core Audio objects below, which start/stop (main) and a rebuild (`control`) both touch.
    private let deviceLock = NSLock()
    private var prefixes: [String] = []
    /// The speakers and rate the tap was built on; a rebuild happens when either changes.
    private var builtOn: (output: String, rate: Double)?
    private var outputDevice = AudioObjectID(kAudioObjectUnknown)
    private var listeners: [(object: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    /// Behind `lock`, not `deviceLock`.
    private var rebuildScheduled = false

    private(set) var isRunning = false
    /// What's being tapped, for logs.
    private(set) var tapped: [String] = []
    /// The rate the call audio really arrives at, for logs (AirPods in call mode: 24 kHz, or 16 kHz).
    private(set) var inputRate: Double = 0
    /// Called on a background queue after the tap was rebuilt for new speakers or a new rate, for logs.
    var onRebuild: (@Sendable (String) -> Void)?
    /// Called on a background queue when the call audio couldn't be rebuilt, so the other side is silent for now.
    var onLost: (@Sendable (String) -> Void)?
    /// Failed rebuilds in a row, for the retry delay. Behind `deviceLock`.
    private var failures = 0

    deinit { stop() }

    // MARK: Start and stop

    /// Starts listening to every process whose bundle ID starts with one of `prefixes`
    /// ("com.google.Chrome" also covers its helper processes, which are the ones that play the sound).
    /// With no prefixes, or no matching process, it listens to the whole Mac except Verbatim.
    func start(prefixes: [String]) throws {
        deviceLock.lock(); defer { deviceLock.unlock() }
        guard !isRunning else { return }
        lock.lock(); samples.removeAll(); base = 0; peak = 0; startedAt = DispatchTime.now().uptimeNanoseconds; lock.unlock()
        self.prefixes = prefixes
        do { try build() } catch { teardown(); throw error }
        isRunning = true
        // Speakers change mid-call (AirPods put in or taken out): follow them.
        listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
    }

    func stop() {
        deviceLock.lock(); defer { deviceLock.unlock() }
        for l in listeners {
            var a = l.address
            AudioObjectRemovePropertyListenerBlock(l.object, &a, listenQueue, l.block)
        }
        listeners = []
        teardown()
        isRunning = false
    }

    /// Creates the tap, the aggregate device it's read through, and the IO proc. Call with `deviceLock` held.
    private func build() throws {
        let all = Self.processes()
        let matching = all.filter { p in prefixes.contains { p.bundleID.hasPrefix($0) } }
        let description: CATapDescription
        if matching.isEmpty {
            let me = all.filter { $0.pid == getpid() }.map(\.object)
            description = CATapDescription(monoGlobalTapButExcludeProcesses: me)
            tapped = ["everything except Verbatim"]
        } else {
            description = CATapDescription(monoMixdownOfProcesses: matching.map(\.object))
            tapped = matching.map(\.description)
        }
        description.name = "Verbatim meeting"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        // Picks the app back up if it restarts its audio process mid-call (macOS 26).
        description.isProcessRestoreEnabled = true

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "Couldn't start listening to the call")
        tapID = tap

        // A tap can only be read through an aggregate device. It sits on the current speakers so the clock matches.
        guard let output = Self.defaultOutput(), let outputUID = Self.string(output, kAudioDevicePropertyDeviceUID) else {
            throw Self.error("No sound output found", 0)
        }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Verbatim meeting",
            kAudioAggregateDeviceUIDKey: "verbatim.meeting.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg), "Couldn't set up the call audio")
        aggregateID = agg

        // The tap's own format says 48 kHz, but the audio arrives at the aggregate's rate, which is the speakers' clock.
        // AirPods in call mode run at 24 kHz (or 16): reading that as 48 kHz made the other side half as long.
        guard var asbd = Self.tapFormat(tap) else { throw Self.error("Couldn't read the call's audio format", 0) }
        let rate = Self.inputRate(agg) ?? Self.nominalRate(agg) ?? asbd.mSampleRate
        asbd.mSampleRate = rate
        guard let inFormat = AVAudioFormat(streamDescription: &asbd),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw Self.error("Couldn't read the call's audio format", 0)
        }
        inputRate = rate

        var proc: AudioDeviceIOProcID?
        // Each build has its own format and converter, so a rebuild never changes them under a running proc.
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, queue) { [weak self] _, input, _, _, _ in
            guard let self, let buffer = AVAudioPCMBuffer(pcmFormat: inFormat, bufferListNoCopy: input, deallocator: nil) else { return }
            self.receive(buffer, converter)
        }
        try check(status, "Couldn't read the call audio")
        procID = proc
        try check(AudioDeviceStart(agg, proc), "Couldn't start the call audio")
        builtOn = (outputUID, rate)
        outputDevice = output
        // AirPods switching between music and call mode change rate without changing device.
        listen(agg, kAudioDevicePropertyNominalSampleRate)
        listen(output, kAudioDevicePropertyNominalSampleRate)
    }

    /// Destroys the tap and aggregate, keeping the samples. Call with `deviceLock` held.
    private func teardown() {
        listeners.removeAll { l in
            guard l.object == aggregateID || l.object == outputDevice else { return false }
            var a = l.address
            AudioObjectRemovePropertyListenerBlock(l.object, &a, listenQueue, l.block)
            return true
        }
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        outputDevice = AudioObjectID(kAudioObjectUnknown)
        builtOn = nil
    }

    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        var addr = Self.address(selector)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleRebuild() }
        guard AudioObjectAddPropertyListenerBlock(object, &addr, listenQueue, block) == noErr else { return }
        listeners.append((object, addr, block))
    }

    /// Changes come in bursts (a device switch fires several), so wait for them to settle and rebuild once.
    /// Runs on `listenQueue`. Never takes `deviceLock`: `stop()` holds it while removing these listeners.
    private func scheduleRebuild() {
        lock.lock(); defer { lock.unlock() }
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        control.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.rebuildIfNeeded() }
    }

    private func rebuildIfNeeded() {
        lock.lock(); rebuildScheduled = false; lock.unlock()
        deviceLock.lock()
        guard isRunning else { deviceLock.unlock(); return }
        let output = Self.defaultOutput().flatMap { Self.string($0, kAudioDevicePropertyDeviceUID) }
        let rate = aggregateID != kAudioObjectUnknown ? (Self.inputRate(aggregateID) ?? Self.nominalRate(aggregateID)) : nil
        // Also rebuilds when the last try failed (`builtOn` is nil then): that's the retry.
        guard builtOn == nil || output != builtOn?.output || rate != builtOn?.rate else { deviceLock.unlock(); return }
        let before = builtOn.map { "\($0.output) \(Int($0.rate)) Hz" } ?? "nothing"
        teardown()
        var result: String
        var failed: String?
        do {
            try build()
            failures = 0
            // The time spent rebuilding comes back as silence with the next sound (see `receive`).
            result = "rebuilt call audio: \(before) → \(builtOn?.output ?? "?") \(Int(inputRate)) Hz"
        } catch {
            teardown()
            result = "couldn't rebuild call audio: \(error.localizedDescription)"
            failed = error.localizedDescription
            // Nothing else would wake this up: try again after 1 s, 2 s, 5 s, then every 5 s.
            let delay = [1.0, 2, 5][min(failures, 2)]
            failures += 1
            lock.lock()
            if !rebuildScheduled {
                rebuildScheduled = true
                control.asyncAfter(deadline: .now() + delay) { [weak self] in self?.rebuildIfNeeded() }
            }
            lock.unlock()
        }
        let first = failed != nil && failures == 1
        deviceLock.unlock()
        onRebuild?(result)
        if first, let failed { onLost?(failed) }
    }

    // MARK: Reading

    /// Total samples heard since start, including ones already dropped.
    func listen(_ name: String, _ listener: Clip.Listener?) {
        lock.lock(); hearers[name] = listener; lock.unlock()
    }

    var sampleCount: Int { lock.lock(); defer { lock.unlock() }; return base + samples.count }

    /// The loudest moment so far. Stays at zero when the permission is missing.
    var peakRMS: Float { lock.lock(); defer { lock.unlock() }; return peak }

    /// Samples between two positions counted from the start; anything already dropped is skipped.
    func samples(from start: Int, to end: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let s = max(start - base, 0), e = min(end - base, samples.count)
        return s < e ? Array(samples[s..<e]) : []
    }

    /// Frees everything before `position` once it has been transcribed, so an hour-long call stays small.
    func discard(upTo position: Int) {
        lock.lock(); defer { lock.unlock() }
        let n = min(max(position - base, 0), samples.count)
        guard n > 0 else { return }
        samples.removeFirst(n)
        base += n
    }

    private func receive(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter) {
        guard buffer.frameLength > 0 else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat,
                                         frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let chunk = UnsafeBufferPointer(start: ch, count: Int(out.frameLength))
        var sum: Float = 0
        for s in chunk { sum += s * s }
        let rms = sqrt(sum / Float(chunk.count))
        lock.lock()
        // Nothing came while nothing played: that time is silence. A quarter of a second's leeway, since
        // buffers arrive a little unevenly.
        let due = Int(Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1e9 * Clip.sampleRate) - chunk.count
        let missing = due - (base + samples.count)
        var silence: (buffer: AVAudioPCMBuffer, at: Int)?
        if missing > Int(Clip.sampleRate / 4) {
            // The live captions and voices count on the audio being continuous: they get the silence too.
            if let quiet = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(missing)) {
                quiet.frameLength = AVAudioFrameCount(missing)
                if let q = quiet.floatChannelData?[0] { q.update(repeating: 0, count: missing) }
                silence = (quiet, base + samples.count)
            }
            samples.append(contentsOf: repeatElement(0, count: missing))
        }
        let position = base + samples.count
        samples.append(contentsOf: chunk)
        if rms > peak { peak = rms }
        let hearers = self.hearers.values
        lock.unlock()
        for hear in hearers {
            if let silence { hear(silence.buffer, silence.at) }
            hear(out, position)
        }
    }

    // MARK: Core Audio lookups

    /// Every process that has used audio since it started, with what it's doing now.
    static func processes() -> [Process] {
        let objects: [AudioObjectID] = array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        return objects.compactMap { object in
            let pid: pid_t = value(object, kAudioProcessPropertyPID) ?? -1
            let bundle = string(object, kAudioProcessPropertyBundleID) ?? ""
            let input: UInt32 = value(object, kAudioProcessPropertyIsRunningInput) ?? 0
            let output: UInt32 = value(object, kAudioProcessPropertyIsRunningOutput) ?? 0
            return Process(object: object, pid: pid, bundleID: bundle, input: input != 0, output: output != 0)
        }
    }

    /// The device the Mac plays sound on. Not the "system output", which is only for alerts and can differ.
    private static func defaultOutput() -> AudioObjectID? {
        value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
    }

    /// The mic the call app records from right now, when it's recording.
    static func inputDevice(prefixes: [String]) -> AudioDeviceID? {
        for p in processes() where p.input && prefixes.contains(where: { p.bundleID.hasPrefix($0) }) {
            let devices: [AudioObjectID] = array(p.object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput)
            if let id = devices.first(where: { $0 != kAudioObjectUnknown }) { return id }
        }
        return nil
    }

    private static func nominalRate(_ device: AudioObjectID) -> Double? {
        let rate: Float64? = value(device, kAudioDevicePropertyNominalSampleRate)
        return rate.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The rate of the aggregate's input stream, which is where the tap's audio comes out.
    private static func inputRate(_ device: AudioObjectID) -> Double? {
        let streams: [AudioObjectID] = array(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        guard let stream = streams.first, let format: AudioStreamBasicDescription = value(stream, kAudioStreamPropertyVirtualFormat),
              format.mSampleRate > 0 else { return nil }
        return format.mSampleRate
    }

    private static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        value(tap, kAudioTapPropertyFormat)
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, raw) == noErr else { return nil }
        return raw.load(as: T.self)
    }

    private static func array<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [T] {
        var addr = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<T>.stride
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, raw) == noErr else { return [] }
        let typed = raw.bindMemory(to: T.self, capacity: count)
        return Array(UnsafeBufferPointer(start: typed, count: count))
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw Self.error(what, status) }
    }

    private static func error(_ what: String, _ status: OSStatus) -> NSError {
        NSError(domain: "Verbatim", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "\(what) (\(status))"])
    }
}
