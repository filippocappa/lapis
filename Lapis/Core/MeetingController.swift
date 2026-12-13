import AppKit
import Observation
import os

/// Meeting notes: notices calls, offers to take notes, and records both sides while it does.
@MainActor
@Observable
final class MeetingController {
    static let shared = MeetingController()

    enum State: Equatable {
        case idle
        case recording(MeetingWatcher.Call, started: Date)
    }

    private(set) var state: State = .idle {
        didSet { if isRecording != (oldValue != .idle) { onRecordingChange?(isRecording) } }
    }
    /// Notes started or stopped: the floating panel shows or goes.
    @ObservationIgnored var onRecordingChange: ((Bool) -> Void)?
    /// Seconds since notes started, ticking once a second for the menu bar.
    private(set) var elapsed = 0
    @ObservationIgnored private var ticker: Task<Void, Never>?
    var isRecording: Bool { if case .recording = state { true } else { false } }

    @ObservationIgnored private let watcher = MeetingWatcher()
    /// The call's other side: the Mac's call audio, or what the bot hears when it went instead of you.
    @ObservationIgnored private var them: (any CallSound)?
    /// The mic. None when the bot is in the call for you.
    @ObservationIgnored private var you: AudioRecorder?
    /// A meeting in a room: only the mic, and everyone it hears is told apart like the other side of a call.
    @ObservationIgnored private var inPerson = false
    /// The call already offered, so ignoring the offer doesn't bring it back every 2 s.
    @ObservationIgnored private var offered: MeetingWatcher.Call?
    @ObservationIgnored private var hearingCheck: Task<Void, Never>?
    @ObservationIgnored private var notes: MeetingNotes?
    /// The other side, kept in a temp file until the voices are told apart.
    @ObservationIgnored private var callAudio: CallAudio?
    /// Your side of a call, kept to make the recording with the other side. Not in a room: there the mic is
    /// all of it, in `callAudio`.
    @ObservationIgnored private var youAudio: CallAudio?
    @ObservationIgnored private var chunker: Task<Void, Never>?
    /// Reads the names on the call's video tiles every 10 s.
    @ObservationIgnored private var peopleReader: Task<Void, Never>?
    /// Reads Meet's captions every second, when they're on, to know who's talking.
    @ObservationIgnored private var captionReader: Task<Void, Never>?
    /// Pieces still being transcribed, so the recap waits for them.
    @ObservationIgnored private var pending: [Task<Void, Never>] = []
    /// Where each side has been cut up to.
    @ObservationIgnored private var cutThem = 0
    @ObservationIgnored private var cutYou = 0
    /// The call's level every 20 ms since the start, and how far into its samples that goes: to tell your voice
    /// in the mic from the call coming out of the speakers.
    @ObservationIgnored private var callLevels: [Float] = []
    @ObservationIgnored private var callLevelsEnd = 0
    /// When someone, on the call or at the mic, was last heard: a call whose window closed isn't over while people talk.
    @ObservationIgnored private var heardAt = Date()
    /// How loud the speakers come through the mic, in dB against the call (learned piece by piece).
    @ObservationIgnored private var echoCoupling: Float?
    /// The notes file being written, or the last one.
    private(set) var lastFile: URL?
    /// The note whose voices, names and recap are still being written after Stop. The page keeps it read-only
    /// until then: an edit made now would be written over when the notes are saved.
    private(set) var finishing: URL?
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    /// What you're typing on the meeting being recorded. Saved to the note a second after you stop typing, and
    /// the recap is built on it.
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
    /// What's being said now, word by word: the mic (you, or the whole room in person), and the call's other
    /// side, each voice told apart. The words only while something shows them (`liveShown`).
    let mineLive = LiveCaptions(shown: false)
    let theirsLive = LiveCaptions(shown: false)
    /// What shows the live words now: the meeting's page, the floating panel.
    @ObservationIgnored private var liveViewers: Set<String> = []

    /// `viewer` is on screen or not. With none, Apple's speech model rests: during a call with Lapis's
    /// window closed it was using about a sixth of a core for words nobody saw (Dec 2026).
    func liveShown(_ viewer: String, _ visible: Bool) {
        if visible { liveViewers.insert(viewer) } else { liveViewers.remove(viewer) }
        mineLive.show(!liveViewers.isEmpty)
        theirsLive.show(!liveViewers.isEmpty)
    }
    @ObservationIgnored private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    func startWatching() {
        watcher.onChange = { [weak self] call in self?.callChanged(call) }
        watcher.isQuiet = { [weak self] in
            guard let self, self.isRecording else { return true }
            return Date().timeIntervalSince(self.heardAt) > 8
        }
        watcher.start()
        watchBotBookings()
        CallAudio.deleteLeftovers()
        for domain in MeetingWatcher.serviceDomains { ServiceLogos.shared.load(domain) }
    }

    private func callChanged(_ call: MeetingWatcher.Call?) {
        if let call {
            log.notice("call started: \(call.title, privacy: .public)")
            // The bot is on a call for you: one call at a time.
            guard !isRecording, bot == nil, offered != call else { return }
            // A phone or FaceTime call is personal: never taken by itself, always asked (an iPhone call on the
            // Mac can show up as either, both go through avconferenced).
            let personal = call.app == MeetingWatcher.phone || call.app.bundleID == "com.apple.FaceTime"
            if Prefs.meetingAutoStart, !personal {
                offered = call
                start(call)
                if Prefs.sounds { NSSound(named: "Tink")?.play() }
                return
            }
            guard Prefs.meetingOffer || Prefs.meetingAutoStart else { return }
            offered = call
            log.notice("offering notes, pill was: \(String(describing: DictationController.shared.phase), privacy: .public)")
            DictationController.shared.showMeeting(.offer(app: call.app.name, title: call.title, bundleID: call.app.bundleID, service: call.service))
            if Prefs.sounds { NSSound(named: "Tink")?.play() }
        } else {
            log.notice("call ended")
            offered = nil
            DictationController.shared.dismissMeetingOffer()
            // The bot's call isn't the one on this Mac: it ends when the bot sees it end.
            if isRecording, !inPerson, bot == nil { stop() }
        }
    }

    /// From the pill's "Take notes", the menu bar, or the Meetings page. With no call noticed it listens to the whole Mac.
    func start(_ call: MeetingWatcher.Call? = nil) {
        log.notice("take notes pressed")
        guard !isRecording else { return }
        guard bot == nil else { return DictationController.shared.showMeeting(.failed("The bot is taking notes on a call")) }
        let call = call ?? watcher.current ?? watcher.detect()
            ?? MeetingWatcher.Call(app: MeetingWatcher.App(name: "Mac", bundleID: "", prefixes: [], isBrowser: false), title: "Meeting")
        let them = SystemAudio()
        let you = AudioRecorder()
        do {
            try them.start(prefixes: call.app.prefixes)
            // The mic the call app records from. Not the system default: with AirPods connected that's usually
            // their mic, and opening it switches them to call mode (24 kHz, worse sound) even when the call uses
            // the Mac's mic. Before the app opens a mic, the dictation choice, which keeps away from Bluetooth.
            try you.start(device: callMic(call) ?? Microphone.choose(Prefs.microphone))
        } catch {
            them.stop()
            _ = you.stop()
            log.error("couldn't start: \(error.localizedDescription, privacy: .public)")
            DictationController.shared.showMeeting(.failed(error.localizedDescription))
            return
        }
        self.them = them
        self.you = you
        let log = self.log
        them.onRebuild = { log.notice("\($0, privacy: .public)") }
        // A speaker or mic change that couldn't be followed leaves one side silent: say so.
        them.onLost = { _ in Task { @MainActor in DictationController.shared.showMeeting(.failed("Lost the call audio, trying again")) } }
        you.onLost = { _ in Task { @MainActor in DictationController.shared.showMeeting(.failed("Lost the microphone, trying again")) } }
        log.notice("mic: \(Microphone.device(id: you.deviceID)?.name ?? "?", privacy: .public), call audio at \(Int(them.inputRate)) Hz")
        driftReported = []
        let startDate = Date()
        state = .recording(call, started: startDate)
        // The calendar event of this call names the notes ("Weekly with Marco", not "Zoom call"): only an event
        // with a link to a call on the same service, not whatever is on now. Not a phone call: one that comes in
        // during a meeting isn't that meeting.
        let phone = call.app == MeetingWatcher.phone
        let event = phone ? nil : MeetingCalendar.meeting(at: startDate, as: .of(bundleID: call.app.bundleID, service: call.service))
        let title = event?.title ?? call.title
        let notes = MeetingNotes(title: title,
                                 bundleID: call.app.bundleID, service: call.service, started: startDate,
                                 people: event?.people ?? [], companies: event?.companies ?? [],
                                 location: event?.location)
        self.notes = notes
        typed = ""
        notes.liveVoice = { [theirsLive] in theirsLive.voice(from: $0, to: $1) }
        findPlace(notes)
        lastFile = notes.file
        cutThem = 0; cutYou = 0; pending = []
        callLevels = []; callLevelsEnd = 0; echoCoupling = nil; heardAt = Date()
        callAudio = CallAudio()
        youAudio = Prefs.keepRecording ? CallAudio() : nil
        chunker = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.isRecording else { return }
                // Which mic the call uses, every 10 s: it reads every process that has used audio.
                ticks += 1
                if ticks % 2 == 0 { self.followCallMic(call) }
                self.checkDrift(since: startDate)
                self.cut(final: false)
            }
        }
        peopleReader = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isRecording, let notes = self.notes else { return }
                notes.met(CallPeople.names(in: call))
                try? await Task.sleep(for: .seconds(10))
            }
        }
        if call.service == "meet.google.com" { readCaptions(call, started: startDate) }
        if CallPeople.isZoom(call) { readZoomSpeaker(call, started: startDate) }
        log.notice("taking notes: \(them.tapped.joined(separator: ", "), privacy: .public)")
        DictationController.shared.showMeeting(.started(title: title, bundleID: call.app.bundleID, service: call.service))
        watchHearing(them)
        startLive(mine: you, theirs: them)
        startClock(from: Date())
    }

    private func startClock(from started: Date) {
        elapsed = 0
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.elapsed = Int(Date().timeIntervalSince(started))
            }
        }
    }

    /// No place in the Calendar event: where this Mac is, when that's on.
    private func findPlace(_ notes: MeetingNotes) {
        guard notes.location == nil, Prefs.meetingLocation else { return }
        Task { if let place = await MeetingPlace.shared.current() { notes.place(place) } }
    }

    /// Notes for a meeting in the room, not on this Mac: a talk, a meeting at the office. Only the mic is heard,
    /// and the voices are told apart at the end (Person 1, Person 2…, or the names of voices met before),
    /// the same way as a recording dropped on Meetings.
    func startInPerson() {
        log.notice("in person pressed")
        guard !isRecording else { return }
        guard bot == nil else { return DictationController.shared.showMeeting(.failed("The bot is taking notes on a call")) }
        let you = AudioRecorder()
        do {
            // The dictation mic: with AirPods in, "automatic" picks the Mac's own mic, which hears the room.
            try you.start(device: Microphone.choose(Prefs.microphone))
        } catch {
            _ = you.stop()
            log.error("couldn't start in person: \(error.localizedDescription, privacy: .public)")
            DictationController.shared.showMeeting(.failed(error.localizedDescription))
            return
        }
        let call = MeetingWatcher.Call(app: MeetingWatcher.App(name: "In person", bundleID: "", prefixes: [], isBrowser: false),
                                       title: "In person", service: MeetingNotes.inPersonService)
        self.you = you
        inPerson = true
        let startDate = Date()
        state = .recording(call, started: startDate)
        let event = MeetingCalendar.meeting(at: startDate, as: .inPerson)
        let title = event?.title ?? "In person"
        let notes = MeetingNotes(title: title, bundleID: "",
                                 service: MeetingNotes.inPersonService, started: startDate,
                                 people: event?.people ?? [], companies: event?.companies ?? [],
                                 location: event?.location)
        self.notes = notes
        typed = ""
        notes.liveVoice = { [mineLive] in mineLive.voice(from: $0, to: $1) }
        findPlace(notes)
        lastFile = notes.file
        cutThem = 0; cutYou = 0; pending = []
        callLevels = []; callLevelsEnd = 0; echoCoupling = nil; heardAt = Date()
        callAudio = CallAudio()
        chunker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.isRecording else { return }
                self.cut(final: false)
            }
        }
        startLive(mine: you, theirs: nil)
        log.notice("taking notes in person")
        DictationController.shared.showMeeting(.started(title: title))
        startClock(from: startDate)
    }

    /// The notes are written after this returns; the task finishes once they're saved.
    @discardableResult
    func stop() -> Task<Void, Never>? {
        guard isRecording else { return nil }
        hearingCheck?.cancel()
        ticker?.cancel()
        chunker?.cancel()
        peopleReader?.cancel()
        captionReader?.cancel()
        cut(final: true)
        mineLive.stop()
        theirsLive.stop()
        // In a room the mic's live voices are everyone's; in a call the other side's are.
        notes?.liveTalkers = inPerson ? mineLive.talkers : theirsLive.talkers
        (them as? SystemAudio)?.stop()
        _ = you?.stop()
        them = nil
        you = nil
        if let bot {
            bot.leave()
            MeetingWatcher.ignored = []
            self.bot = nil
            botEvent = nil
        }
        state = .idle
        log.notice("stopped taking notes")
        guard let notes else { DictationController.shared.showMeeting(.stopped); return nil }
        typedSave?.cancel()
        notes.typed = typed
        typed = ""
        // A call has no length in its header: fix it now, so later edits don't stretch it.
        notes.end()
        self.notes = nil
        let room = inPerson
        inPerson = false
        let waiting = pending
        pending = []
        let audio = callAudio
        callAudio = nil
        let mine = youAudio
        youAudio = nil
        let started = notes.startedAt
        DictationController.shared.showMeeting(.writingNotes)
        finishing = notes.file
        let task = Task {
            defer { self.finishing = nil }
            for t in waiting { await t.value }
            let theirs = audio?.close()
            if let theirs { await notes.tellVoicesApart(theirs) }
            if Prefs.keepRecording {
                await MeetingRecording.save([theirs, mine?.close()].compactMap { $0 }, started: started)
            }
            mine?.delete()
            notes.nameFromCaptions()
            notes.nameThem()
            // One voice all the way through: still a label Claude can put a name on.
            if room { notes.nameUnlabelled("Person 1") }
            audio?.delete()
            let ok = await notes.finish()
            await LocalSpeech.shared.listen(for: [])
            self.log.notice("notes written: \(ok)")
            DictationController.shared.showMeeting(.saved(notes.file))
        }
        finishTask = task
        return task
    }

    /// Quitting: stops the meeting if it's recording, then waits until its notes are written.
    func finishBeforeQuit() async {
        // A bot still waiting to be let in leaves too, or its Chrome would stay behind.
        if !isRecording, let bot { bot.leave(); try? await Task.sleep(for: .seconds(1.5)) }
        let task = isRecording ? stop() : finishTask
        await task?.value
    }

    /// The live captions: in a room the mic's voices are told apart; on a call yours is just you, and theirs
    /// are told apart.
    private func startLive(mine: AudioRecorder?, theirs: (any CallSound)?) {
        mineLive.reset()
        theirsLive.reset()
        let languages = LiveCaptions.languages(Prefs.language)
        Task {
            if let mine { await mineLive.start(mine, languages: languages, voices: theirs == nil) }
            if let theirs { await theirsLive.start(theirs, languages: languages) }
        }
    }

    // MARK: The bot

    /// The bot sent to a call in your place, from when it's sent until it's out of the call. While it's on a
    /// call, that's the call being recorded: nothing else is offered or started.
    private(set) var bot: MeetingBot?
    /// The Calendar meeting the bot went to: the notes take its title and its people.
    private(set) var botEvent: MeetingCalendar.Upcoming?
    /// Calendar meetings the bot goes to by itself when they start, by event id. Kept across launches.
    private(set) var botBooked: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "botBooked") ?? []) {
        didSet { UserDefaults.standard.set(Array(botBooked), forKey: "botBooked") }
    }
    @ObservationIgnored private var botClock: Task<Void, Never>?

    /// "Send the bot" on a Calendar meeting: now if it's on or about to start, else when it starts.
    func sendBot(to event: MeetingCalendar.Upcoming) {
        guard let link = event.link else { return }
        if event.start.timeIntervalSinceNow < 2 * 60 { sendBot(to: link, event: event) } else { botBooked.insert(event.id) }
    }

    func unbookBot(_ event: MeetingCalendar.Upcoming) { botBooked.remove(event.id) }

    /// Every 20 s: a booked meeting starting in the next minute gets the bot. Ids of meetings gone from the
    /// Calendar or over are dropped.
    private func watchBotBookings() {
        botClock = Task { [weak self] in
            while !Task.isCancelled {
                self?.checkBotBookings()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private func checkBotBookings() {
        guard !botBooked.isEmpty, Prefs.meetingCalendar else { return }
        let all = MeetingCalendar.upcoming(days: 7)
        let known = Set(all.map(\.id))
        let gone = botBooked.subtracting(known)
        if !gone.isEmpty { botBooked.subtract(gone) }
        guard let due = all.first(where: { botBooked.contains($0.id) && $0.start.timeIntervalSinceNow < 60 }) else { return }
        botBooked.remove(due.id)
        guard let link = due.link else { return }
        if bot != nil || isRecording {
            log.notice("booked bot skipped: already on a call")
            return DictationController.shared.showMeeting(.bot(.out("The bot didn't go to \(due.title): already on a call")))
        }
        sendBot(to: link, event: due)
    }

    /// Sends the bot to `link` instead of you: its own Chrome joins with the mic and camera off and waits to
    /// be let in; the notes start once it's in and are written like any call's when it comes out.
    func sendBot(to link: URL, event: MeetingCalendar.Upcoming? = nil) {
        let pill = DictationController.shared
        guard bot == nil else { return pill.showMeeting(.failed("The bot is already on a call")) }
        guard !isRecording else { return pill.showMeeting(.failed("Already taking notes on a call")) }
        guard ChromeDevTools.chromeApp != nil else { return pill.showMeeting(.failed("The bot needs Google Chrome")) }
        guard let bot = MeetingBot(link: link, name: Prefs.botName, chatMessage: Prefs.botChat) else {
            return pill.showMeeting(.failed("The bot goes into Google Meet, Zoom and Teams calls"))
        }
        self.bot = bot
        // A pasted link: the Calendar meeting with the same call, if there's one today, names the notes. Not just
        // whatever's on now, which may be another meeting.
        botEvent = event ?? MeetingCalendar.upcoming(days: 0).first { $0.link.map { Self.sameCall($0, link) } ?? false }
        log.notice("sending the bot")
        bot.onState = { [weak self, weak bot] state in
            guard let self, let bot, self.bot === bot else { return }
            self.botChanged(bot, state)
        }
        // Times on the bot's audio clock, which is the notes' clock: time 0 is when it was let in.
        bot.onHeard = { [weak self] name, at in self?.notes?.heard(name, at: at) }
        pill.showMeeting(.bot(.joining))
        Task { await bot.run(visible: Prefs.botWindow) }
    }

    #if DEBUG
    /// -testBotNotes: notes from a bot that never went to a call; the test hands it the audio and the names.
    func testBotNotes(_ bot: MeetingBot) {
        self.bot = bot
        bot.onHeard = { [weak self] name, at in self?.notes?.heard(name, at: at) }
        startBotNotes(bot)
    }
    #endif

    /// Two links to the same call: same host and room, whatever else is on them (?authuser=, ?hl=).
    /// Zoom's company hosts (us02web.zoom.us) count as zoom.us.
    private static func sameCall(_ a: URL, _ b: URL) -> Bool {
        func host(_ u: URL) -> String {
            let h = u.host?.lowercased() ?? ""
            return h.hasSuffix(".zoom.us") ? "zoom.us" : h
        }
        return host(a) == host(b) && a.path.lowercased() == b.path.lowercased()
    }

    /// Calls the bot back: out of the waiting room, or out of the call with the notes heard so far.
    func recallBot() {
        guard let bot else { return }
        log.notice("calling the bot back")
        if isRecording { stop() } else { bot.leave() }
    }

    private func botChanged(_ bot: MeetingBot, _ state: MeetingBot.State) {
        let pill = DictationController.shared
        switch state {
        case .starting:
            break
        case .joining:
            // Its Chrome shows the call in a window titled "Meet - …": not a call of yours to offer notes for.
            if let pid = bot.chromePID { MeetingWatcher.ignored = [pid] }
            pill.showMeeting(.bot(.joining))
        case .waiting:
            pill.showMeeting(.bot(.waiting))
        case .inCall:
            startBotNotes(bot)
        case let .done(reason):
            log.notice("bot out: \(reason, privacy: .public)")
            if isRecording { stop(); return }
            MeetingWatcher.ignored = []
            self.bot = nil
            botEvent = nil
            pill.showMeeting(.bot(.out(reason)))
        }
    }

    /// The bot is in: notes like a call's, with only the other side (you're not there), named from the
    /// call's own captions and the names on its tiles.
    private func startBotNotes(_ bot: MeetingBot) {
        guard !isRecording else { return }
        let event = botEvent
        let startDate = bot.joinedAt ?? Date()
        let service = bot.platform.service
        let call = MeetingWatcher.Call(app: MeetingWatcher.App(name: "Bot", bundleID: "", prefixes: [], isBrowser: true),
                                       title: bot.platform.name, service: service)
        them = bot.audio
        you = nil
        state = .recording(call, started: startDate)
        // Not the meeting on now in Calendar: the bot went to a link that isn't in it, so it's another call.
        let title = event?.title ?? bot.platform.name
        let notes = MeetingNotes(title: title, bundleID: "", service: service, started: startDate,
                                 people: event?.people ?? [], companies: event?.companies ?? [],
                                 location: event?.location, via: "bot")
        self.notes = notes
        typed = ""
        notes.liveVoice = { [theirsLive] in theirsLive.voice(from: $0, to: $1) }
        lastFile = notes.file
        cutThem = 0; cutYou = 0; pending = []
        callLevels = []; callLevelsEnd = 0; echoCoupling = nil; heardAt = Date()
        callAudio = CallAudio()
        youAudio = nil
        chunker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.isRecording else { return }
                self.cut(final: false)
            }
        }
        peopleReader = Task { [weak self, weak bot] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, let bot, self.isRecording, let notes = self.notes else { return }
                notes.met(bot.people.sorted())
            }
        }
        log.notice("the bot is taking notes")
        DictationController.shared.showMeeting(.bot(.inCall(title)))
        startLive(mine: nil, theirs: bot.audio)
        startClock(from: startDate)
    }

    /// Zoom's active speaker, every second: who's talking, for naming the voices at the end.
    private func readZoomSpeaker(_ call: MeetingWatcher.Call, started: Date) {
        captionReader = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isRecording, let notes = self.notes else { return }
                // Muted means the tile is only pinned or left over: nobody's talking from it.
                if let tile = CallPeople.zoomSpeaker(in: call), tile.unmuted {
                    notes.heard(tile.name, at: Date().timeIntervalSince(started))
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Only what changed is noted: a person's captions growing means they're talking now. The box is looked
    /// for again every 10 s while it's missing or empty (captions turned on later, or the page redrawn).
    private func readCaptions(_ call: MeetingWatcher.Call, started: Date) {
        captionReader = Task { [weak self] in
            var box: AXUIElement?
            var lookedAt = Date.distantPast
            var last: [String: String] = [:]
            while !Task.isCancelled {
                guard let self, self.isRecording, let notes = self.notes else { return }
                if box == nil, Date().timeIntervalSince(lookedAt) > 10 {
                    box = CallPeople.captionsBox(in: call)
                    lookedAt = Date()
                }
                if let b = box {
                    if let said = CallPeople.captions(b), !said.isEmpty {
                        for (name, text) in said where last[name] != text && !text.isEmpty {
                            last[name] = text
                            notes.heard(name, at: Date().timeIntervalSince(started))
                        }
                    } else if Date().timeIntervalSince(lookedAt) > 10 {
                        box = nil
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Sends each side's audio off in pieces of about 25 s, cut at a pause, then frees it.
    private func cut(final: Bool) {
        guard let notes, isRecording else { return }
        let rate = Int(Clip.sampleRate)
        func piece(_ count: Int, _ from: Int, _ read: (Int, Int) -> [Float]) -> (samples: [Float], end: Int)? {
            let available = count - from
            if final { return available > rate / 2 ? (read(from, count), count) : nil }
            guard available >= 25 * rate else { return nil }
            let all = read(from, count)
            // Cut at a pause in the last 10 s; past 40 s, cut anyway.
            if let p = Clip.pause(in: all, lookback: 10 * rate), p > 15 * rate { return (Array(all[..<p]), from + p) }
            return available >= 40 * rate ? (all, count) : nil
        }
        // Your last 5 s, before they're cut and freed: anyone talking at the mic.
        if let you {
            let n = you.sampleCount, from = max(cutYou, n - 5 * rate)
            if n - from > rate, Clip.speechSeconds(you.samples(from: from, to: n)) > 0.5 { heardAt = Date() }
        }
        if let them {
            // Before the call's samples are freed: their level, to take its echo out of the mic.
            let frame = Int(Clip.sampleRate * 0.02)
            let count = (them.sampleCount - callLevelsEnd) / frame
            if count > 0 {
                // Samples already freed (a cut a few samples past the last level read) count as silence.
                var read = them.samples(from: callLevelsEnd, to: callLevelsEnd + count * frame)
                if read.count < count * frame { read = [Float](repeating: 0, count: count * frame - read.count) + read }
                let new = Clip.levels(read, from: 0, count: count)
                // A call that ended plays nothing; 0.2 s of sound in the new part is someone still there.
                if new.filter({ $0 > 0.002 }).count >= 10 { heardAt = Date() }
                callLevels += new
                callLevelsEnd += count * frame
            }
        }
        if let them, let p = piece(them.sampleCount, cutThem, them.samples(from:to:)) {
            let at = Double(cutThem) / Double(rate)
            cutThem = p.end
            them.discard(upTo: p.end)
            callAudio?.append(p.samples)
            pending.append(Task { await notes.transcribe(p.samples, at: at, them: true) })
        }
        if let you, let p = piece(you.sampleCount, cutYou, you.samples(from:to:)) {
            let at = Double(cutYou) / Double(rate)
            cutYou = p.end
            you.discard(upTo: p.end)
            // In a room the mic hears everyone, you included: all of it gets told apart by voice.
            let room = inPerson
            if room { callAudio?.append(p.samples) } else { youAudio?.append(p.samples) }
            var samples = p.samples
            if !room {
                let clean = Clip.withoutEcho(samples, at: Int(at * Clip.sampleRate), call: callLevels, coupling: echoCoupling)
                samples = clean.audio
                echoCoupling = clean.coupling
                if clean.dropped > 0 {
                    log.notice("echo: \(String(format: "%.1f", clean.dropped), privacy: .public) s of the call taken out of the mic at \(Int(at), privacy: .public) s (speakers at \(clean.coupling.map { String(format: "%.0f", $0) } ?? "?", privacy: .public) dB)")
                }
            }
            pending.append(Task { await notes.transcribe(samples, at: at, them: room) })
        }
    }

    /// The mic `call` is recording from, when it has one open.
    private func callMic(_ call: MeetingWatcher.Call) -> Microphone.Device? {
        SystemAudio.inputDevice(prefixes: call.app.prefixes).flatMap { Microphone.device(id: $0) }
    }

    /// The call app opens its mic a moment after the call starts, and can change it mid-call: record from the same one.
    private func followCallMic(_ call: MeetingWatcher.Call) {
        guard let you, let mic = callMic(call), mic.id != you.deviceID else { return }
        do {
            try you.switchDevice(to: mic.id)
            log.notice("mic: now \(mic.name, privacy: .public), like the call")
        } catch {
            log.error("couldn't switch mic to \(mic.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    @ObservationIgnored private var driftReported: Set<String> = []

    /// Each side should hold as many seconds of audio as have passed. Off by more than 10% means the audio
    /// is read at the wrong rate (it happened with AirPods in call mode: the other side came out half as long).
    private func checkDrift(since start: Date) {
        let elapsed = Date().timeIntervalSince(start)
        guard elapsed >= 30 else { return }
        let sides: [(String, Int?)] = [("call", them?.sampleCount), ("mic", you?.sampleCount)]
        for case let (side, count?) in sides where !driftReported.contains(side) {
            let heard = Double(count) / Clip.sampleRate
            guard abs(heard - elapsed) / elapsed > 0.1 else { continue }
            driftReported.insert(side)
            log.error("call audio drift: \(side, privacy: .public) has \(Int(heard)) s after \(Int(elapsed)) s")
        }
    }

    /// A refused System Audio Recording permission gives silence, not an error. If the call stays silent
    /// for 20 s while the other side should be talking, say so.
    private func watchHearing(_ them: any CallSound) {
        hearingCheck?.cancel()
        hearingCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self, self.isRecording else { return }
            if them.peakRMS < 0.0005 { DictationController.shared.showMeeting(.cantHear) }
        }
    }
}

extension MeetingCalendar.Upcoming {
    /// A call the meeting bot can go to.
    var botCanJoin: Bool { link.map(MeetingBot.canJoin) ?? false }
}
