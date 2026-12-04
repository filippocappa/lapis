import AVFoundation
import AudioToolbox

/// Captures the microphone as 16 kHz mono Float32, which is what Whisper wants.
/// The mic is only open while recording, so the mic indicator is off the rest of the time.
/// The tap runs on a Core Audio thread, so this class is not main-actor bound; shared state sits behind `lock`.
nonisolated final class AudioRecorder: LiveSource, @unchecked Sendable {
    static let sampleRate = Clip.sampleRate

    /// Called on the main actor ~30 times a second with a 0...1 loudness value.
    var onLevel: (@MainActor @Sendable (Float) -> Void)?

    /// Called on a background queue when the mic couldn't be reopened after a device change, so the recording has a hole.
    var onLost: (@Sendable (String) -> Void)?

    private var unit: AudioUnit?
    /// When the mic went missing, so the hole is filled with silence once it's back. Behind `unitLock`.
    private var lostSince: Date?
    private var renderBuffer: AVAudioPCMBuffer?
    private let lock = NSLock()
    private var samples: [Float] = []
    /// Also get every bit heard as it comes in: the live captions and voices.
    private var listeners: [String: Clip.Listener] = [:]
    /// Samples dropped from the front with `discard(upTo:)`. Positions keep counting from the start.
    private var base = 0
    private var peakRMS: Float = 0
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    private var lastLevelPost: TimeInterval = 0
    private(set) var isRunning = false
    /// Guards the unit and the device it's on: start/stop (main) and a rate change (`control`) both touch them.
    private let unitLock = NSLock()
    private var currentDevice = AudioDeviceID(0)
    private var openRate: Double = 0
    private var rateListener: AudioObjectPropertyListenerBlock?
    private let listenQueue = DispatchQueue(label: "verbatim.recorder.listen")
    private let control = DispatchQueue(label: "verbatim.recorder.control", qos: .userInitiated)

    /// Records from one input device through a bare Core Audio input unit.
    ///
    /// Not AVAudioEngine: the engine builds a hidden aggregate of the default input *and output* devices,
    /// and setting that up interrupts whatever AirPods are playing, even when we record from another mic.
    /// - Parameter device: the mic to use, or nil for the system default.
    func start(device: Microphone.Device? = nil) throws {
        unitLock.lock(); defer { unitLock.unlock() }
        guard !isRunning else { return }
        lock.lock(); samples.removeAll(keepingCapacity: true); base = 0; peakRMS = 0; lock.unlock()
        guard let deviceID = device?.id ?? Microphone.systemDefault()?.id else {
            throw NSError(domain: "Verbatim", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found"])
        }
        try open(deviceID)
        isRunning = true
    }

    /// The mic being recorded from.
    var deviceID: AudioDeviceID { unitLock.lock(); defer { unitLock.unlock() }; return currentDevice }

    /// Moves to another mic mid-recording, keeping what's recorded so far. The switch itself is a few
    /// milliseconds of silence, so positions keep matching the clock.
    func switchDevice(to device: AudioDeviceID) throws {
        unitLock.lock(); defer { unitLock.unlock() }
        guard isRunning, device != currentDevice else { return }
        try reopen(device)
    }

    /// Opens a Core Audio input unit on `deviceID` and starts it. Call with `unitLock` held.
    private func open(_ deviceID: AudioDeviceID) throws {
        func fail(_ what: String, _ status: OSStatus) -> NSError {
            NSError(domain: "Verbatim", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "\(what) (\(status))"])
        }
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &desc) else { throw fail("No audio input unit", -1) }
        var newUnit: AudioUnit?
        var status = AudioComponentInstanceNew(component, &newUnit)
        guard status == noErr, let au = newUnit else { throw fail("Couldn't create the audio unit", status) }

        let u32 = UInt32(MemoryLayout<UInt32>.size)
        var on: UInt32 = 1, off: UInt32 = 0
        // Input only: bus 1 is the mic side, bus 0 the speaker side, which stays off.
        AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, u32)
        AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, u32)
        var id = deviceID
        status = AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { AudioComponentInstanceDispose(au); throw fail("Couldn't open the microphone", status) }

        // Ask for mono Float32 at the device's own rate; the converter does the resampling to 16 kHz.
        var deviceFormat = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioUnitGetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &deviceFormat, &size)
        let rate = deviceFormat.mSampleRate > 0 ? deviceFormat.mSampleRate : 48_000
        guard let inFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: 8192) else {
            AudioComponentInstanceDispose(au); throw fail("Unsupported microphone format", -1)
        }
        var clientFormat = inFormat.streamDescription.pointee
        AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &clientFormat, size)
        var maxFrames: UInt32 = 8192
        AudioUnitSetProperty(au, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, u32)

        var callback = AURenderCallbackStruct(inputProc: { refCon, flags, timeStamp, bus, frames, _ in
            let recorder = Unmanaged<AudioRecorder>.fromOpaque(refCon).takeUnretainedValue()
            return recorder.render(flags, timeStamp, bus, frames)
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        AudioUnitSetProperty(au, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback,
                             UInt32(MemoryLayout<AURenderCallbackStruct>.size))

        converter = AVAudioConverter(from: inFormat, to: outFormat)
        renderBuffer = buffer
        unit = au
        status = AudioUnitInitialize(au)
        if status == noErr { status = AudioOutputUnitStart(au) }
        guard status == noErr else {
            AudioComponentInstanceDispose(au); unit = nil
            throw fail("Couldn't start the microphone", status)
        }
        currentDevice = deviceID
        openRate = rate
        // AirPods change rate when a call app switches them to call mode: the converter has to follow.
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rateChanged() }
        if AudioObjectAddPropertyListenerBlock(deviceID, &addr, listenQueue, block) == noErr { rateListener = block }
    }

    /// Stops and disposes the unit, keeping the samples. Call with `unitLock` held.
    private func close() {
        if let block = rateListener {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(currentDevice, &addr, listenQueue, block)
            rateListener = nil
        }
        guard let au = unit else { return }
        AudioOutputUnitStop(au)
        AudioUnitUninitialize(au)
        AudioComponentInstanceDispose(au)
        unit = nil
    }

    /// Closes and opens again, padding the gap with silence. Call with `unitLock` held.
    /// If `deviceID` won't open (AirPods gone, device busy), tries the mic it was on, then the system default,
    /// a couple of times each, so the mic side doesn't go silent. If nothing opens, `onLost` says so and it keeps retrying.
    private func reopen(_ deviceID: AudioDeviceID) throws {
        let started = lostSince ?? Date()
        let previous = currentDevice
        close()
        var candidates = [deviceID]
        if previous != 0, !candidates.contains(previous) { candidates.append(previous) }
        if let d = Microphone.systemDefault()?.id, !candidates.contains(d) { candidates.append(d) }
        var lastError: Error?
        for candidate in candidates {
            for attempt in 0..<2 {
                if attempt > 0 { Thread.sleep(forTimeInterval: 0.15) }
                do {
                    try open(candidate)
                    lostSince = nil
                    let gap = Int(Date().timeIntervalSince(started) * Self.sampleRate)
                    lock.lock(); samples.append(contentsOf: repeatElement(0, count: gap)); lock.unlock()
                    return
                } catch { lastError = error }
            }
        }
        // The unit is gone but the recording goes on: report it and try again later.
        lostSince = started
        onLost?(lastError?.localizedDescription ?? "Couldn't open the microphone")
        retryLater(after: 3)
        throw lastError ?? NSError(domain: "Verbatim", code: 2, userInfo: [NSLocalizedDescriptionKey: "Couldn't open the microphone"])
    }

    /// While the unit is missing, tries the system default every few seconds.
    private func retryLater(after seconds: Double) {
        control.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            self.unitLock.lock(); defer { self.unitLock.unlock() }
            guard self.isRunning, self.unit == nil else { return }
            guard let id = Microphone.systemDefault()?.id else { return self.retryLater(after: 5) }
            // `reopen` schedules the next try itself when this one fails.
            try? self.reopen(id)
        }
    }

    /// On `listenQueue`, which never waits on `unitLock`: `close()` removes this listener while holding it.
    private func rateChanged() {
        control.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.unitLock.lock(); defer { self.unitLock.unlock() }
            guard self.isRunning, let au = self.unit else { return }
            var format = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            AudioUnitGetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &format, &size)
            guard format.mSampleRate > 0, format.mSampleRate != self.openRate else { return }
            try? self.reopen(self.currentDevice)  // failure is reported through `onLost`
        }
    }

    /// How many samples are recorded so far.
    func listen(_ name: String, _ listener: Clip.Listener?) {
        lock.lock(); listeners[name] = listener; lock.unlock()
    }

    var sampleCount: Int { lock.lock(); defer { lock.unlock() }; return base + samples.count }

    /// A copy of part of the recording so far, for sending the start of a long dictation early.
    /// Positions count from the start of the recording; anything already discarded is skipped.
    func samples(from start: Int, to end: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let s = max(start - base, 0), e = min(end - base, samples.count)
        return s < e ? Array(samples[s..<e]) : []
    }

    /// Frees everything before `position`. Meetings call this once a stretch is transcribed,
    /// so an hour-long call stays small. Dictation never does.
    func discard(upTo position: Int) {
        lock.lock(); defer { lock.unlock() }
        let n = min(max(position - base, 0), samples.count)
        guard n > 0 else { return }
        samples.removeFirst(n)
        base += n
    }

    /// Stops capture and returns everything recorded.
    func stop() -> (samples: [Float], peakRMS: Float) {
        unitLock.lock()
        guard isRunning else { unitLock.unlock(); return ([], 0) }
        close()
        isRunning = false
        unitLock.unlock()
        lock.lock(); defer { lock.unlock() }
        let out = (samples, peakRMS)
        samples = []
        return out
    }

    /// Called on the audio thread whenever the mic has new frames: pull them out of the unit and process them.
    private func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ timeStamp: UnsafePointer<AudioTimeStamp>,
                        _ bus: UInt32, _ frames: UInt32) -> OSStatus {
        guard let au = unit, let buffer = renderBuffer, frames <= buffer.frameCapacity else { return noErr }
        let list = buffer.mutableAudioBufferList
        list.pointee.mBuffers.mDataByteSize = frames * 4
        let status = AudioUnitRender(au, flags, timeStamp, bus, frames, list)
        guard status == noErr else { return status }
        buffer.frameLength = frames
        process(buffer)
        return noErr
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
        let rms = sqrt(sum / Float(n))

        lock.lock()
        let position = base + samples.count
        samples.append(contentsOf: chunk)
        if rms > peakRMS { peakRMS = rms }
        let listeners = self.listeners.values
        lock.unlock()
        for listener in listeners { listener(out, position) }

        let now = ProcessInfo.processInfo.systemUptime
        if now - lastLevelPost > 0.033, let onLevel {
            lastLevelPost = now
            // Map speech loudness (roughly 0.005...0.2 RMS) onto 0...1 on a log scale.
            let db = 20 * log10(max(rms, 1e-6))
            let level = Float(min(1, max(0, (db + 50) / 40)))
            Task { @MainActor in onLevel(level) }
        }
    }
}
