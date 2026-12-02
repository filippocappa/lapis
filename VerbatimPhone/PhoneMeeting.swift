import AVFoundation
import Observation
import UIKit
import os

/// Notes for a meeting in the room, taken on the iPhone: the mic is cut into ~25 s pieces and transcribed as it
/// goes, and when it stops the voices are told apart, named and a recap goes on top, like "In person" on the Mac.
/// The note is written to the Verbatim folder in iCloud, so the Mac has it too.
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
    /// The last few seconds of loudness, newest last, for the waveform.
    private(set) var levels: [Float] = Array(repeating: 0, count: 48)
    /// The newest lines of the transcript, as they come in.
    private(set) var recent: [String] = []
    /// A phone call has the mic.
    private(set) var paused = false
    var isRecording: Bool { phase == .recording }
    var busy: Bool { if case .writing = phase { true } else { isRecording } }

    @ObservationIgnored private var recorder: PhoneRecorder?
    @ObservationIgnored private var notes: MeetingNotes?
    @ObservationIgnored private var audio: CallAudio?
    @ObservationIgnored private var cutAt = 0
    @ObservationIgnored private var pending: [Task<Void, Never>] = []
    @ObservationIgnored private var chunker: Task<Void, Never>?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    private init() {}

    func start() async {
        guard !busy else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            phase = .failed("Verbatim can't hear the room. Allow the microphone in Settings → Apps → Verbatim.")
            return
        }
        // The event on now names the note and its people; asked once, the first time.
        if Prefs.meetingCalendar { _ = await MeetingCalendar.requestAccess() }
        if Prefs.meetingLocation { _ = await MeetingPlace.shared.requestAccess() }
        let recorder = PhoneRecorder()
        do {
            try recorder.start()
        } catch {
            recorder.stop()
            log.error("couldn't start in person on iPhone: \(error.localizedDescription, privacy: .public)")
            phase = .failed("Couldn't start the microphone: \(error.localizedDescription)")
            return
        }
        self.recorder = recorder
        let now = Date()
        started = now
        title = MeetingCalendar.title(at: now) ?? "In person"
        place = MeetingCalendar.location(at: now)
        let notes = MeetingNotes(title: title, bundleID: "", service: MeetingNotes.inPersonService, started: now,
                                 people: MeetingCalendar.attendees(at: now), location: place)
        self.notes = notes
        if place == nil, Prefs.meetingLocation {
            Task {
                if let p = await MeetingPlace.shared.current(), self.notes === notes {
                    notes.place(p)
                    place = p
                }
            }
        }
        // No Parakeet and no Groq: Apple's offline speech, whose model may need fetching first.
        if LocalModels.shared.state(.parakeet) != .ready, Keychain.groqKey == nil {
            AppleTranscriber.prepare(Prefs.language == "auto" ? Prefs.offlineLanguage : Prefs.language)
        }
        audio = CallAudio()
        cutAt = 0
        pending = []
        recent = []
        levels = Array(repeating: 0, count: levels.count)
        phase = .recording
        log.notice("taking notes in person on iPhone")
        chunker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.isRecording else { return }
                self.cut(final: false)
            }
        }
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, self.isRecording, let r = self.recorder else { return }
                self.levels.removeFirst()
                self.levels.append(r.listening ? r.currentLevel : 0)
                if self.paused == r.listening { self.paused = !r.listening }
            }
        }
    }

    /// Stops listening and finishes the note: voices, names, recap. Keeps the app awake while it does.
    func stop() {
        guard isRecording, let recorder, let notes else { return }
        chunker?.cancel()
        meter?.cancel()
        cut(final: true)
        recorder.stop()
        self.recorder = nil
        self.notes = nil
        paused = false
        let waiting = pending
        pending = []
        let audio = self.audio
        self.audio = nil
        let started = notes.startedAt
        phase = .writing("Finishing the transcript")
        log.notice("stopped taking notes on iPhone")
        UIApplication.shared.isIdleTimerDisabled = true
        // If the phone is locked now, iOS gives a little time to finish; the rest waits until it's opened again.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Writing the notes")
        Task {
            for t in waiting { await t.value }
            let all = audio?.close()
            if let all {
                phase = .writing("Telling the voices apart")
                await notes.tellVoicesApart(all)
                if Prefs.keepRecording { await MeetingRecording.save([all], started: started) }
            }
            notes.nameThem()
            // One voice all the way through: still a label Claude can put a name on.
            notes.nameUnlabelled("Person 1")
            audio?.delete()
            phase = .writing("Writing the recap")
            let ok = await notes.finish()
            await LocalSpeech.shared.listen(for: [])
            log.notice("notes written on iPhone: \(ok)")
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(background)
            CloudFiles.shared.refresh()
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
        levels = (0..<48).map { (i: Int) -> Float in
            let x = Double(i)
            let wave: Double = abs(sin(x * 0.55)) * x / 48
            return Float(0.15 + 0.6 * wave)
        }
        switch what {
        case "writing": phase = .writing("Telling the voices apart")
        case "failed": phase = .failed("Verbatim can't hear the room. Allow the microphone in Settings → Apps → Verbatim.")
        default: phase = .recording
        }
    }
    #endif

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
        } else if available >= 25 * rate {
            let all = recorder.samples(from: cutAt, to: count)
            // Cut at a pause in the last 10 s; past 40 s, cut anyway.
            if let p = Clip.pause(in: all, lookback: 10 * rate), p > 15 * rate {
                piece = (Array(all[..<p]), cutAt + p)
            } else if available >= 40 * rate {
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
            if !new.isEmpty { recent = Array((recent + new).suffix(4)) }
        })
    }
}
