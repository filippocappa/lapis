import AVFoundation
import Observation
import os
import SwiftData

/// The mic for the Lapis keyboard. iOS doesn't let a keyboard listen, so its first tap opens the app
/// (lapis://keyboard), which opens the mic and keeps it open in the background (the audio background mode)
/// for five minutes after the last dictation. Until then the keyboard's taps start and stop listening here
/// without opening the app, and the written text goes back to the keyboard through `KeyLink`.
@MainActor @Observable
final class KeyboardMic {
    static let shared = KeyboardMic()

    private(set) var state: KeyLink.State = .off
    /// Opened from the keyboard: show "go back to keep talking" until the app goes to the background.
    var showBack = false
    /// When the mic closes if it's not used.
    private(set) var warmUntil: Date?

    @ObservationIgnored private var recorder: PhoneRecorder?
    /// Where this dictation starts in the recording.
    @ObservationIgnored private var from = 0
    @ObservationIgnored private var heart: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    /// Which `finish()` is the current one; a cancelled one mustn't touch the state when it ends.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var startedAt = Date()
    /// The keyboard's last dictation, when what's being said is how to change it (the keyboard's wand).
    @ObservationIgnored private var editing: String?
    @ObservationIgnored private let connectivity = Connectivity()
    @ObservationIgnored private let log = Logger(subsystem: AppInfo.bundleID, category: "keyboard")

    /// A bit of what came just before the keyboard's tap reached the app, so the first word isn't cut.
    private static let lead = Int(0.3 * Clip.sampleRate)
    /// The longest dictation; past this it stops by itself.
    private static let longest: TimeInterval = 5 * 60

    /// Listens for the keyboard. Called once at launch.
    func setUp() {
        KeyLink.observe(.start) { [weak self] in self?.listen() }
        KeyLink.observe(.stop) { [weak self] in self?.finish() }
        KeyLink.observe(.cancel) { [weak self] in self?.cancel() }
        // Whatever an earlier run of the app left there isn't true any more.
        KeyLink.setBusy(nil)
        KeyLink.set(.off)
        // Nor are the words of an earlier dictation, or an edit the keyboard never got to ask for.
        KeyLink.clearResult()
        KeyLink.edit = nil
        #if DEBUG
        // -keyboardAfter N: listens as if the keyboard's mic was tapped, and stops after N seconds, for
        // checking the app's side from the Mac.
        let after = UserDefaults.standard.double(forKey: "keyboardAfter")
        if after > 0 {
            Task {
                await open(start: true)
                try? await Task.sleep(for: .seconds(after))
                finish()
            }
        }
        #endif
    }

    /// Opened from the keyboard: opens the mic and, with `start`, listens straight away.
    func open(start: Bool) async {
        guard !PhoneMeeting.shared.isRecording else {
            KeyLink.setNote("Lapis is taking notes on a meeting")
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            KeyLink.setNote("Allow the microphone for Lapis in Settings")
            return
        }
        if recorder == nil {
            let r = PhoneRecorder()
            do {
                try await r.start(alongside: true)
            } catch {
                r.stop()
                log.error("couldn't open the mic for the keyboard: \(error.localizedDescription, privacy: .public)")
                KeyLink.setNote("Couldn't start the microphone")
                return
            }
            // Opened twice while the mic was coming on: keep the first.
            guard recorder == nil else { r.stop(); return }
            recorder = r
            state = .ready
            KeyLink.setNote(nil)
            KeyLink.set(.ready)
            keepWarm()
            beat()
            log.notice("mic open for the keyboard")
        }
        if start {
            showBack = true
            listen()
        }
    }

    /// Loudness of the last bit heard, 0 to 1.
    var level: Float { recorder?.currentLevel ?? 0 }

    /// Closes the mic: the time ran out, a meeting needs it, or you turned it off in Settings.
    func close() {
        guard recorder != nil else { return }
        job?.cancel()
        generation += 1
        heart?.cancel()
        heart = nil
        recorder?.stop()
        recorder = nil
        warmUntil = nil
        showBack = false
        state = .off
        KeyLink.setLevel(0)
        KeyLink.set(.off)
        log.notice("mic closed for the keyboard")
    }

    private func listen() {
        guard let recorder else {
            // The keyboard thought the mic was open; it'll go through the app next time.
            KeyLink.set(.off)
            return
        }
        guard state == .ready else { return }
        from = max(0, recorder.sampleCount - Self.lead)
        startedAt = Date()
        editing = KeyLink.editByVoice ? KeyLink.edit.flatMap { $0.isEmpty ? nil : $0 } : nil
        KeyLink.edit = nil
        state = .listening
        KeyLink.setNote(nil)
        KeyLink.set(.listening)
    }

    func finish() {
        guard state == .listening, let recorder else { return }
        let samples = recorder.samples(from: from, to: recorder.sampleCount)
        recorder.discard(upTo: recorder.sampleCount)
        let seconds = Double(samples.count) / Clip.sampleRate
        let stoppedAt = ContinuousClock.now
        state = .writing
        KeyLink.setLevel(0)
        KeyLink.set(.writing)
        let editing = editing
        self.editing = nil
        // Only the newest job may put the mic back to ready: a cancelled one finishing late would otherwise
        // overwrite a dictation started since.
        generation += 1
        let mine = generation
        job = Task { [weak self] in
            if let editing {
                await self?.change(editing, by: samples, seconds: seconds)
            } else {
                await self?.write(samples, seconds: seconds, stoppedAt: stoppedAt)
            }
            guard let self, self.recorder != nil, self.generation == mine, self.state == .writing else { return }
            self.state = .ready
            self.keepWarm()
            KeyLink.set(.ready)
        }
    }

    func cancel() {
        guard state == .listening || state == .writing, recorder != nil else { return }
        job?.cancel()
        generation += 1
        editing = nil
        state = .ready
        showBack = false
        KeyLink.setLevel(0)
        KeyLink.set(.ready)
        keepWarm()
    }

    private func keepWarm() {
        warmUntil = Date().addingTimeInterval(KeyLink.warmFor)
        KeyLink.beat(warmUntil: warmUntil)
    }

    /// Every second while the mic is open: tells the keyboard the app is there, frees the audio nobody asked
    /// for, and closes the mic when its time is up. Ten times a second while listening, for the keyboard's
    /// waveform.
    private func beat() {
        heart?.cancel()
        heart = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self, let recorder = self.recorder else { return }
                if self.state == .listening {
                    KeyLink.setLevel(recorder.currentLevel)
                    if Date().timeIntervalSince(self.startedAt) > Self.longest { self.finish() }
                } else if self.state == .ready {
                    // Only the last bit is needed, for the start of the next dictation.
                    recorder.discard(upTo: recorder.sampleCount - Self.lead)
                    if let until = self.warmUntil, Date() > until { self.close(); return }
                }
                if tick % 10 == 0 { KeyLink.beat() }
                tick += 1
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: Writing

    /// The keyboard's wand: what you said is how to change its last dictation; the changed text goes back
    /// in its place. Not in History: the dictation already is.
    private func change(_ text: String, by samples: [Float], seconds: Double) async {
        guard seconds >= 0.3, Clip.speechSeconds(samples) >= 0.15 else {
            KeyLink.setNote("Didn't hear anything")
            return
        }
        guard connectivity.isOnline else {
            KeyLink.setNote("Editing by voice needs the internet")
            return
        }
        if let why = TextEdit.unavailable {
            KeyLink.setNote("Editing by voice \(why)")
            return
        }
        do {
            let (heard, engine) = try await Dictate.transcribe(Clip.boost(samples), Vocabulary.all(), online: true)
            guard !Task.isCancelled else { return }
            let instruction = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !instruction.isEmpty, !Cleanup.isHallucination(instruction, speech: Clip.speechSeconds(samples)) else {
                KeyLink.setNote("Didn't hear anything")
                return
            }
            let changed = try await TextEdit.rewrite(text, instruction: instruction)
            guard !Task.isCancelled else { return }
            guard !changed.isEmpty else {
                KeyLink.setNote("Nothing came back: say it another way")
                return
            }
            KeyLink.deliver(changed, send: false)
            log.notice("keyboard: changed \(text.count) chars to \(changed.count), engine \(engine, privacy: .public)")
        } catch {
            if Task.isCancelled { return }
            log.error("keyboard edit failed: \(error.localizedDescription, privacy: .public)")
            KeyLink.setNote(error.localizedDescription)
        }
    }

    private func write(_ samples: [Float], seconds: Double, stoppedAt: ContinuousClock.Instant) async {
        guard seconds >= 0.3, Clip.speechSeconds(samples) >= 0.15 else {
            KeyLink.setNote("Didn't hear anything")
            return
        }
        let entries = Vocabulary.all()
        let online = connectivity.isOnline
        do {
            let (transcript, engine) = try await Dictate.transcribe(Clip.boost(samples), entries, online: online)
            guard !Task.isCancelled else { return }
            guard !Cleanup.isHallucination(transcript.text, speech: Clip.speechSeconds(samples)) else {
                KeyLink.setNote("Didn't hear anything")
                return
            }
            let written = try await Dictate.write(transcript.text, tone: .normal, appName: nil, entries: entries,
                                                  online: online)
            guard !Task.isCancelled else { return }
            KeyLink.deliver(written.text, send: written.send)
            let latency = stoppedAt.duration(to: .now)
            let ms = Int(latency.components.seconds * 1000 + latency.components.attoseconds / 1_000_000_000_000_000)
            log.notice("keyboard: \(written.text.count) chars in \(ms) ms, engine \(engine, privacy: .public)")
            let text = written.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            // The keyboard can't tell which app it's in, so History says it came from the iPhone.
            let d = Dictation(text: text, raw: transcript.text, audioSeconds: seconds, latencyMs: ms,
                              appName: "iPhone", appBundleID: AppInfo.bundleID, engine: engine,
                              language: transcript.language ?? (engine == "apple" ? Dictate.offlineLanguage : nil))
            Store.context.insert(d)
            try? Store.context.save()
        } catch {
            if Task.isCancelled { return }
            log.error("keyboard dictation failed: \(error.localizedDescription, privacy: .public)")
            KeyLink.setNote(error.localizedDescription)
        }
    }
}
