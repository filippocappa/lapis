import ActivityKit
import AVFoundation
import Observation
import UIKit
import os

/// Notes for a meeting in the room, taken on the iPhone: the mic is cut into ~25 s pieces and transcribed as it
/// goes, and when it stops the voices are told apart, named and a recap goes on top, like "In person" on the Mac.
/// The note is written to the Lapis folder in iCloud, so the Mac has it too.
@MainActor @Observable
final class PhoneMeeting {
    static let shared = PhoneMeeting()

    enum Phase: Equatable {
        case idle
        case recording
        /// Stopped; the note is being finished. The text says what's happening.
        case writing(String)
        case saved(URL)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var title = "In person"
    private(set) var place: String?
    private(set) var started: Date?
    /// Made-up loudness for the demo screen; a real recording's comes from `recorder`, read as it's drawn.
    private(set) var levels: [Float] = []
    /// What's being said, word by word, when the phone has the speech model for the language.
    let captions = LiveCaptions()
    /// The newest lines of the transcript, as they come in.
    private(set) var recent: [String] = []
    /// How many lines have come in so far, to show the new ones one at a time.
    private(set) var heard = 0
    /// A phone call has the mic.
    private(set) var paused = false
    /// What you're typing on the meeting. Saved to the note a second after you stop typing; the recap is built on it.
    var typed = "" {
        didSet {
            guard typed != oldValue else { return }
            typedSave?.cancel()
            typedSave = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.notes?.typed = self.typed
            }
        }
    }
    @ObservationIgnored private var typedSave: Task<Void, Never>?
    var isRecording: Bool { phase == .recording }
    /// Between Record and the mic being on (a fraction of a second): the screen is already up, in red.
    private(set) var starting = false
    var busy: Bool { if case .writing = phase { true } else { isRecording } }

    /// The mic while recording; the waveform reads its loudness straight, without going through here.
    @ObservationIgnored private(set) var recorder: PhoneRecorder?
    @ObservationIgnored private var lastLine = Date.distantPast
    @ObservationIgnored private var notes: MeetingNotes?
    @ObservationIgnored private var audio: CallAudio?
    @ObservationIgnored private var cutAt = 0
    @ObservationIgnored private var pending: [Task<Void, Never>] = []
    @ObservationIgnored private var chunker: Task<Void, Never>?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var activity: Activity<RecordingAttributes>?
    /// What the Live Activity shows now, to say it again with a later stale date.
    @ObservationIgnored private var lastState = RecordingAttributes.ContentState()
    /// When the Live Activity was last told anything.
    @ObservationIgnored private var lastPush = Date.distantPast
    /// Logs what the system does with the Live Activity (stale, ended), to tell a missed update from a closed app.
    @ObservationIgnored private var activityWatch: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    private init() {}

    func start() async {
        guard !busy, !starting else { return }
        starting = true
        defer { starting = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            phase = .failed("Lapis can't hear the room. Allow the microphone in Settings → Apps → Lapis.")
            return
        }
        // The keyboard's mic would hear the room too: the meeting has it until it's over.
        KeyboardMic.shared.close()
        KeyLink.setBusy("Lapis is taking notes on a meeting")
        // The event on now names the note and its people; asked once, the first time.
        if Prefs.meetingCalendar { _ = await MeetingCalendar.requestAccess() }
        if Prefs.meetingLocation { _ = await MeetingPlace.shared.requestAccess() }
        let recorder = PhoneRecorder()
        do {
            try await recorder.start()
        } catch {
            recorder.stop()
            KeyLink.setBusy(nil)
            log.error("couldn't start in person on iPhone: \(error.localizedDescription, privacy: .public)")
            phase = .failed("Couldn't start the microphone: \(error.localizedDescription)")
            return
        }
        self.recorder = recorder
        let now = Date()
        started = now
        let event = MeetingCalendar.meeting(at: now, as: .inPerson)
        title = event?.title ?? "In person"
        place = event?.location
        let notes = MeetingNotes(title: title, bundleID: "", service: MeetingNotes.inPersonService, started: now,
                                 people: event?.people ?? [], companies: event?.companies ?? [],
                                 location: place)
        self.notes = notes
        typed = ""
        notes.liveVoice = { [captions] in captions.voice(from: $0, to: $1) }
        if place == nil, Prefs.meetingLocation {
            Task {
                if let p = await MeetingPlace.shared.current(), self.notes === notes {
                    notes.place(p)
                    place = p
                }
            }
        }
        // No Parakeet and no cloud service: Apple's offline speech, whose model may need fetching first.
        let language = Prefs.language == "auto" ? Prefs.offlineLanguage : Prefs.language
        if LocalModels.shared.state(.parakeet) != .ready, SpeechService.cloud == nil {
            AppleTranscriber.prepare(language)
        }
        captions.reset()
        captions.onDone = { [weak self] line in self?.showLine(line) }
        Task { await captions.start(recorder, languages: LiveCaptions.languages(Prefs.language)) }
        audio = CallAudio()
        cutAt = 0
        pending = []
        recent = []
        levels = []
        lastLine = .distantPast
        phase = .recording
        showActivity(title: title, started: now)
        // Where this recording and its note are, in case the app is closed before it stops.
        if let audio { UserDefaults.standard.set([audio.url.path, notes.file.path, title], forKey: Self.inProgressKey) }
        log.notice("taking notes in person on iPhone")
        BatteryLog.shared.begin()
        chunker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.isRecording else { return }
                self.cut(final: false)
            }
        }
        meter = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.isRecording, let r = self.recorder else { return }
                tick += 1
                // Still here: the keyboard stops believing "busy" if this stops (the app was ended), and the
                // Lock Screen card goes stale instead of saying "Listening" for ever. Timed by the clock, not by
                // ticks: in the background the sleeps can run long.
                if tick % 40 == 0 { KeyLink.refreshBusy() }
                BatteryLog.shared.tick()
                if Date().timeIntervalSince(self.lastPush) >= Self.pushEvery { self.updateActivity(self.lastState) }
                if self.paused == r.listening {
                    self.paused = !r.listening
                    self.updateActivity(.init(paused: self.paused))
                }
            }
        }
    }

    /// Stops listening and finishes the note: voices, names, recap. Keeps the app awake while it does.
    func stop() {
        guard isRecording, let recorder, let notes else { return }
        typedSave?.cancel()
        notes.typed = typed
        typed = ""
        chunker?.cancel()
        meter?.cancel()
        captions.stop()
        notes.liveTalkers = captions.talkers
        cut(final: true)
        recorder.stop()
        BatteryLog.shared.end()
        KeyLink.setBusy(nil)
        self.recorder = nil
        self.notes = nil
        paused = false
        let waiting = pending
        pending = []
        let audio = self.audio
        self.audio = nil
        let started = notes.startedAt
        phase = .writing("Finishing the transcript")
        updateActivity(.init(writing: "Finishing the transcript"))
        log.notice("stopped taking notes on iPhone")
        UIApplication.shared.isIdleTimerDisabled = true
        // If the phone is locked now, iOS gives a little time to finish; the rest waits until it's opened again.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Writing the notes")
        Task {
            for t in waiting { await t.value }
            let all = audio?.close()
            if let all {
                phase = .writing("Telling the voices apart")
                updateActivity(.init(writing: "Telling the voices apart"))
                await notes.tellVoicesApart(all)
                if Prefs.keepRecording { await MeetingRecording.save([all], started: started) }
            }
            notes.nameThem()
            // One voice all the way through: still a label Claude can put a name on.
            notes.nameUnlabelled("Person 1")
            audio?.delete()
            phase = .writing("Writing the recap")
            updateActivity(.init(writing: "Writing the recap"))
            let ok = await notes.finish()
            await LocalSpeech.shared.listen(for: [])
            log.notice("notes written on iPhone: \(ok)")
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(background)
            CloudFiles.shared.refresh()
            endActivity()
            UserDefaults.standard.removeObject(forKey: Self.inProgressKey)
            phase = .saved(notes.file)
        }
    }

    #if DEBUG
    /// -demoRecording recording|writing|failed: shows that screen with made-up lines, for checking its look
    /// without the mic.
    func demo(_ what: String) {
        title = "Planning the v2.2 launch"
        place = "Via Tortona 31, Milano"
        started = .now.addingTimeInterval(-754)
        recent = ["So the launch stays on Monday the fifteenth, that's settled.",
                  "Luca, can you check the new Groq limits by Thursday?",
                  "Yes, I'll run the import on a two-hour file and see where it stops.",
                  "And the ads budget: three hundred euros, all of it on Instagram."]
        heard = recent.count
        captions.demo([
            .init(voice: 1, text: "So the launch stays on Monday the fifteenth, that's settled. Luca, can you check the new Groq limits by Thursday?", live: false),
            .init(voice: 2, text: "Yes, I'll run the import on a two-hour file and see where it stops.", live: false),
            .init(voice: 1, text: "And the ads budget: three hundred euros, all of it on", live: true),
        ])
        levels = (0..<48).map { (i: Int) -> Float in
            let x = Double(i)
            let wave: Double = abs(sin(x * 0.55)) * x / 48
            return Float(0.15 + 0.6 * wave)
        }
        switch what {
        case "writing": phase = .writing("Telling the voices apart")
        case "failed": phase = .failed("Lapis can't hear the room. Allow the microphone in Settings → Apps → Lapis.")
        default: phase = .recording
        }
    }
    #endif

    /// Stops listening and throws it all away: no note, no recording.
    func cancel() {
        guard isRecording else { return }
        chunker?.cancel()
        meter?.cancel()
        for t in pending { t.cancel() }
        pending = []
        captions.stop()
        recorder?.stop()
        KeyLink.setBusy(nil)
        recorder = nil
        // The note was being written as it went: thrown away too, or it stays in the list half done.
        notes?.discard()
        notes = nil
        audio?.delete()
        audio = nil
        paused = false
        recent = []
        endActivity()
        UserDefaults.standard.removeObject(forKey: Self.inProgressKey)
        phase = .idle
        BatteryLog.shared.end()
        log.notice("recording in person cancelled on iPhone")
    }

    // MARK: Live Activity

    /// Ten minutes ahead, pushed on every half minute while recording. It used to be two minutes and every minute:
    /// one or two updates the system held back were enough for the card to say "Stopped" while it was recording
    /// (12 Dec 2026). Stale now only happens when the app is really gone, or nearly.
    private static var staleDate: Date { Date().addingTimeInterval(600) }
    private static let pushEvery: TimeInterval = 30

    private func showActivity(title: String, started: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            activity = try Activity.request(attributes: RecordingAttributes(title: title, started: started),
                                            content: .init(state: .init(), staleDate: Self.staleDate))
        } catch {
            log.error("no Live Activity: \(error.localizedDescription, privacy: .public)")
        }
        lastState = .init()
        lastPush = Date()
        watchActivity()
    }

    private func watchActivity() {
        activityWatch?.cancel()
        guard let activity else { return }
        nonisolated(unsafe) let a = activity
        let log = log
        activityWatch = Task { [weak self] in
            for await state in a.activityStateUpdates {
                let recording = self?.isRecording == true
                switch state {
                case .stale: log.error("Live Activity went stale (recording: \(recording, privacy: .public)); last push \(Int(Date().timeIntervalSince(self?.lastPush ?? .distantPast)), privacy: .public) s ago")
                case .dismissed, .ended: log.notice("Live Activity \(String(describing: state), privacy: .public) (recording: \(recording, privacy: .public))")
                default: break
                }
            }
        }
    }

    /// The newest thing said, on the Lock Screen and in the Dynamic Island, at most every few seconds.
    private func showLine(_ line: String) {
        guard isRecording, Date().timeIntervalSince(lastLine) > 4 else { return }
        lastLine = Date()
        updateActivity(.init(paused: paused, line: line))
    }

    private func updateActivity(_ state: RecordingAttributes.ContentState) {
        // Activity isn't Sendable, but its methods are safe from any thread.
        guard let activity else { return }
        nonisolated(unsafe) let a = activity
        var state = state
        // Different every time, so the system never takes a push for one it already has and drops it.
        state.beat = lastState.beat &+ 1
        lastState = state
        lastPush = Date()
        // While writing the notes the app is busy and awake, and it may take a while: no stale date then.
        let stale = state.writing == nil ? Self.staleDate : nil
        Task { await a.update(.init(state: state, staleDate: stale)) }
    }

    private func endActivity() {
        activityWatch?.cancel()
        activityWatch = nil
        guard let activity else { return }
        self.activity = nil
        nonisolated(unsafe) let a = activity
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// Any left on screen from a run that was closed while recording.
    static func endStaleActivities() {
        for activity in Activity<RecordingAttributes>.activities {
            nonisolated(unsafe) let a = activity
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    // MARK: Cut off

    private static let inProgressKey = "recordingInProgress"

    /// A meeting whose recording stopped because Lapis was closed (swiped away, or iOS ended it): what was
    /// heard is still on disk, next to a note that was never finished. Found at launch; Meetings offers to
    /// make the notes again from the audio.
    private(set) var cutOff: (url: URL, minutes: Int, note: URL?)?

    /// Keeps the recording that was cut off, if it's over half a minute, and deletes any other leftovers.
    func findCutOff() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        let recovered = tmp.appendingPathComponent("Cut off", isDirectory: true)
        try? fm.removeItem(at: recovered)
        let saved = UserDefaults.standard.stringArray(forKey: Self.inProgressKey) ?? []
        UserDefaults.standard.removeObject(forKey: Self.inProgressKey)
        let audio = saved.first.map { URL(fileURLWithPath: $0) }
        for f in (try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        where f.lastPathComponent.hasPrefix(CallAudio.prefix) && f.lastPathComponent != audio?.lastPathComponent {
            try? fm.removeItem(at: f)
        }
        guard let audio, saved.count == 3, fm.fileExists(atPath: audio.path) else { return }
        let note = URL(fileURLWithPath: saved[1])
        let bytes = (try? audio.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let seconds = Double(bytes) / (Clip.sampleRate * 4)
        guard seconds >= 30 else {
            try? fm.removeItem(at: audio)
            try? fm.removeItem(at: note)
            return
        }
        // Named like the note it was going to be; the import dates it from the file.
        let name = saved[2].replacingOccurrences(of: "/", with: "-")
        try? fm.createDirectory(at: recovered, withIntermediateDirectories: true)
        let url = recovered.appendingPathComponent(name + ".caf")
        do {
            try fm.moveItem(at: audio, to: url)
            cutOff = (url, max(1, Int(seconds / 60)), fm.fileExists(atPath: note.path) ? note : nil)
        } catch {
            try? fm.removeItem(at: audio)
        }
    }

    /// Makes the notes from the cut-off recording, or throws it away. Either way the half-written note goes.
    func recoverCutOff(_ keep: Bool) {
        guard let cutOff else { return }
        self.cutOff = nil
        if let note = cutOff.note { try? FileManager.default.removeItem(at: note) }
        CloudFiles.shared.refresh()
        if keep { MeetingImport.shared.add([cutOff.url]) } else { try? FileManager.default.removeItem(at: cutOff.url) }
    }

    /// Back to idle once the saved note or the error has been seen.
    func reset() {
        if !busy { phase = .idle }
    }

    /// Sends the mic off in pieces of about 25 s, cut at a pause, then frees it.
    private func cut(final: Bool) {
        guard let recorder, let notes else { return }
        let rate = Int(Clip.sampleRate)
        let count = recorder.sampleCount
        let available = count - cutAt
        var piece: (samples: [Float], end: Int)?
        if final {
            if available > rate / 2 { piece = (recorder.samples(from: cutAt, to: count), count) }
        } else if available >= 12 * rate {
            let all = recorder.samples(from: cutAt, to: count)
            // Shorter than on the Mac, so the words show up on screen every ten seconds or so: cut at a pause
            // in the last 5 s; past 20 s, cut anyway.
            if let p = Clip.pause(in: all, lookback: 5 * rate), p > 7 * rate {
                piece = (Array(all[..<p]), cutAt + p)
            } else if available >= 20 * rate {
                piece = (all, count)
            }
        }
        guard let piece else { return }
        let at = Double(cutAt) / Double(rate)
        cutAt = piece.end
        recorder.discard(upTo: piece.end)
        audio?.append(piece.samples)
        // In a room the mic hears everyone, you included: all of it gets told apart by voice.
        pending.append(Task {
            let before = notes.lines.count
            await notes.transcribe(piece.samples, at: at, them: true)
            let new = notes.lines.dropFirst(before).map(\.text)
            if !new.isEmpty {
                recent = Array((recent + new).suffix(30))
                heard += new.count
                captions.check(new.joined(separator: " "))
            }
        })
    }
}
