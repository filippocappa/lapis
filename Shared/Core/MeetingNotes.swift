import Foundation
#if os(macOS)
import AppKit
#endif
import os

/// Meeting notes: while the call runs, both sides are transcribed in ~25 s pieces and written to a Markdown
/// file in the Lapis folder in iCloud Drive. When the call ends, the voices on the other side are told apart
/// and a recap goes on top. No audio is kept.
@MainActor
final class MeetingNotes {
    struct Line {
        let at: Double
        let end: Double
        let them: Bool
        var text: String
        /// "Person 1", "Person 2"… once the voices on the other side are told apart. nil is "Them".
        var speaker: String?
        /// Which voice said it, when the voices were told apart.
        var voice: String?
        /// `speaker` is the live voice ("Voice 2"), until the whole recording is told apart at the end.
        var live = false
        /// The colour this sentence's person has on the page: the live voice's number, then the number its
        /// voice took at the end. Kept when the voice gets a name, so nobody changes colour on the way.
        var slot: Int?
        var label: String { them ? speaker ?? "Them" : "You" }
    }

    let file: URL

    /// Where the notes go: the Lapis folder in iCloud Drive, so they're on the iPhone too. There's no other place.
    /// Until iCloud answers at launch, or signed out of iCloud, they're written on this device (`localFolder`)
    /// and moved to iCloud as soon as it's there.
    static var folder: URL {
        #if DEBUG
        // -meetingsFolder <folder>: the test runs in Demo.swift write somewhere else.
        if let f = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[Prefs.Key.meetingsFolder] as? String, !f.isEmpty {
            return URL(fileURLWithPath: (f as NSString).expandingTildeInPath, isDirectory: true)
        }
        #endif
        return cloudFolder ?? localFolder
    }
    /// The Documents folder of Lapis's iCloud container, shown as "Lapis" in iCloud Drive and in Files.
    /// nil until `connectCloud` has found it, and while signed out of iCloud.
    private(set) static var cloudFolder: URL?
    static var inCloud: Bool { cloudFolder != nil }
    static var localFolder: URL {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Lapis Meetings", isDirectory: true)
        #else
        URL.documentsDirectory.appending(path: "Meetings", directoryHint: .isDirectory)
        #endif
    }

    /// Finds the iCloud folder (off the main thread: the first call can take a while) and moves the notes kept
    /// anywhere else into it. Called at launch and when the iCloud account changes.
    static func connectCloud() {
        Task.detached(priority: .utility) {
            let container = FileManager.default.url(forUbiquityContainerIdentifier: Store.iCloudID)
            let docs = container?.appending(path: "Documents", directoryHint: .isDirectory)
            if let docs { try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true) }
            await MainActor.run {
                let was = cloudFolder
                cloudFolder = docs
                Logger(subsystem: AppInfo.bundleID, category: "meetings").info("meetings folder: \(folder.path, privacy: .public)")
                if let docs {
                    moveIn(to: docs)
                    VoiceBook.moveToCloud()
                }
                if was != docs { NotificationCenter.default.post(name: folderChanged, object: nil) }
            }
        }
    }
    static let folderChanged = Notification.Name("MeetingNotes.folderChanged")

    /// Moves the notes and recordings from the old places (the folder picked in Settings before iCloud,
    /// Documents → Lapis Meetings) into iCloud, then forgets the old folder and removes it if nothing's left.
    /// A note whose name is already in iCloud stays where it was.
    private static func moveIn(to cloud: URL) {
        #if DEBUG
        guard UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[Prefs.Key.meetingsFolder] == nil else { return }
        #endif
        let fm = FileManager.default
        var olds = [localFolder]
        if let picked = UserDefaults.standard.persistentDomain(forName: AppInfo.bundleID)?[Prefs.Key.meetingsFolder] as? String, !picked.isEmpty {
            olds.append(URL(fileURLWithPath: (picked as NSString).expandingTildeInPath, isDirectory: true))
        }
        var left = false
        for old in olds where old.standardizedFileURL != cloud.standardizedFileURL && fm.fileExists(atPath: old.path) {
            var moved = 0
            for url in files(in: old) {
                let target = cloud.appending(path: url.lastPathComponent)
                if !fm.fileExists(atPath: target.path), (try? fm.moveItem(at: url, to: target)) != nil { moved += 1 } else { left = true }
            }
            let rec = old.appending(path: "Recordings")
            let newRec = cloud.appending(path: "Recordings")
            for name in (try? fm.contentsOfDirectory(atPath: rec.path)) ?? [] where name.hasSuffix(".m4a") {
                try? fm.createDirectory(at: newRec, withIntermediateDirectories: true)
                if (try? fm.moveItem(at: rec.appending(path: name), to: newRec.appending(path: name))) == nil { left = true }
            }
            removeIfEmpty(rec)
            removeIfEmpty(old)
            if moved > 0 {
                Logger(subsystem: AppInfo.bundleID, category: "meetings").info("moved \(moved) meetings from \(old.path, privacy: .public) to iCloud")
            }
        }
        if !left { UserDefaults.standard.removeObject(forKey: Prefs.Key.meetingsFolder) }
    }

    /// Removes `folder` if only Finder's .DS_Store is in it.
    private static func removeIfEmpty(_ folder: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              names.allSatisfy({ $0 == ".DS_Store" }) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// The meeting files in `folder`. Notes iCloud hasn't downloaded to this device yet (".name.md.icloud")
    /// are asked for, and show up once they're here.
    static func files(in folder: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in all where url.lastPathComponent.hasSuffix(".md.icloud") {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        }
        return all.filter { $0.pathExtension == "md" }
    }

    private let title: String
    private let started: Date
    var startedAt: Date { started }
    private(set) var lines: [Line] = []
    private var language: String?
    private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    private let bundleID: String
    private let service: String?
    /// How the call was heard when it wasn't by you: "bot", the meeting bot went in your place. Nothing in it
    /// is said by "You" then.
    private let via: String?
    /// Names spelled right: the people in the call (from the call window and Calendar) and the Dictionary.
    /// They help Parakeet, Groq and Claude get names right.
    private(set) var knownNames: [String]
    /// The people invited to the call, from Calendar.
    private let invited: [String]
    /// The other people seen on the call's video tiles. With just one, "Them" becomes their name.
    private(set) var seen: [String] = []
    /// When each person's captions moved in Meet (seconds from the start): they were talking then.
    private var captioned: [(at: Double, name: String)] = []
    /// Each voice's print (see VoiceBook), by the voice's id.
    private var prints: [String: [Float]] = [:]
    /// Names that came from something sure (captions, the voice book, a call of two), not Claude's guess.
    /// Only these teach the voice book.
    private var sureNames: Set<String> = []

    /// Your name, for naming your voice in a room. The iPhone doesn't know it: the Mac leaves it in iCloud.
    static var myName: String? {
        #if os(macOS)
        let n = NSFullUserName()
        return n.isEmpty ? nil : n
        #else
        return NSUbiquitousKeyValueStore.default.string(forKey: "myName").flatMap { $0.isEmpty ? nil : $0 }
        #endif
    }

    #if os(macOS)
    static func shareMyName() {
        let kv = NSUbiquitousKeyValueStore.default
        if let n = myName, kv.string(forKey: "myName") != n { kv.set(n, forKey: "myName") }
    }
    #endif

    /// The `service` of a meeting made from a recording instead of a call.
    static let recordingService = "recording"
    /// The `service` of a meeting in a room, heard only through the mic.
    static let inPersonService = "in-person"
    /// How long the recording is; for a call it's worked out from when the notes were last written.
    private(set) var length: Double?
    /// Where the meeting is, from the Calendar event ("Via Roma 1, Torino", "Room 4").
    private(set) var location: String?
    /// What you typed during the meeting. Kept under the recap as "Your notes", and the recap is built on it:
    /// what mattered to you, filled in from the transcript.
    var typed = "" {
        didSet { if typed != oldValue { write(recap: nil) } }
    }
    /// How you asked for the recap this time ("shorter", "in English"): for this one rewrite only, never kept.
    var instruction: String?
    /// Only the recap is written again: the names and the transcript stay as they are (Recap Again, Your Way).
    var recapOnly = false

    /// `companies`: where the people invited work (from Calendar), spelled right like their names.
    init(title: String, bundleID: String, service: String?, started: Date, people: [String] = [], companies: [String] = [],
         length: Double? = nil, location: String? = nil, via: String? = nil, replacing: URL? = nil, hold: Bool = false) {
        held = hold
        self.via = via
        self.title = title
        self.length = length
        self.location = location
        invited = people
        var names = people
        for w in companies + Vocabulary.all().map(\.word) where !names.contains(w) { names.append(w) }
        knownNames = names
        self.bundleID = bundleID
        self.service = service
        self.started = started
        let folder = Self.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = started.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)",
                                                timeZone: .current, calendar: .current))
        // A long title would make the name too long for the file system. Another note with the same name (same
        // title in the same minute) isn't overwritten: this one gets " 2", " 3"… `replacing` is the note this one
        // is the new version of (Improve), which keeps its name.
        let safe = String(title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").prefix(100))
        var path = folder.appendingPathComponent("\(stamp) \(safe).md")
        var n = 2
        while FileManager.default.fileExists(atPath: path.path), path.standardizedFileURL != replacing?.standardizedFileURL {
            path = folder.appendingPathComponent("\(stamp) \(safe) \(n).md")
            n += 1
        }
        file = path
        write(recap: nil)
        if LocalModels.shared.state(.parakeet) == .ready {
            Task { [names] in await LocalSpeech.shared.listen(for: names) }
        } else {
            #if os(macOS)
            MeetingBrief.suggestParakeet()
            #endif
        }
    }

    /// People read from the call window as they show up. New names go to Parakeet straight away.
    func met(_ people: [String]) {
        let new = people.filter { !seen.contains($0) }
        guard !new.isEmpty else { return }
        seen += new
        knownNames = new.filter { !knownNames.contains($0) } + knownNames
        log.notice("people on the call: \(self.seen.count)")
        if LocalModels.shared.state(.parakeet) == .ready {
            Task { [knownNames] in await LocalSpeech.shared.listen(for: knownNames) }
        }
    }

    #if os(macOS)
    /// Meet's captions showed `name` saying something new, `at` seconds into the call.
    func heard(_ name: String, at: Double) {
        guard let name = CallPeople.clean(name) else { return }
        captioned.append((at, name))
        met([name])
    }
    #endif

    // MARK: Transcribing a piece

    /// One piece of one side. `at` is seconds from the start of the call.
    /// How much of a piece is talk, and the piece made louder: away from the main thread, which draws the page.
    @concurrent nonisolated private static func prepare(_ samples: [Float]) async -> (speech: Double, audio: [Float]) {
        (Clip.speechSeconds(samples), Clip.boost(samples))
    }

    @concurrent nonisolated private static func upload(_ audio: [Float]) async -> (data: Data, filename: String) {
        Groq.upload(audio)
    }

    func transcribe(_ samples: [Float], at: Double, them: Bool) async {
        let (speech, audio) = await Self.prepare(samples)
        guard speech >= 0.8 else { return }
        #if DEBUG
        // -savePieces <folder>: each piece as heard, to replay with -testParakeet.
        if let dir = UserDefaults.standard.string(forKey: "savePieces") {
            let name = String(format: "%06.1f-%@.wav", at, them ? "them" : "me")
            try? WAV.encode(samples).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        #endif
        var text: String?
        var segments: [Groq.Segment] = []
        /// The words Whisper was given to listen for, which it may read back on a quiet stretch.
        var given: [String] = []
        let local = LocalModels.shared.active
        // Parakeet first: on recorded meetings (Nov 2026) it got more words right than Groq's Whisper
        // (12–16% wrong against 16–28%), about 5 times faster, and nothing leaves the Mac.
        let parakeet = LocalModels.shared.state(.parakeet) == .ready
        if parakeet {
            do {
                let t = try await LocalSpeech.shared.transcribe(audio, model: .parakeet, language: nil, prompt: nil,
                                                                timed: true, names: true)
                text = t.text
                segments = t.segments
                if let l = t.language { language = l }
                if !segments.isEmpty {
                    segments = await Self.fillGaps(in: audio, segments)
                    text = segments.map(\.text).joined(separator: " ")
                }
            } catch {
                log.error("meeting piece failed on Parakeet: \(error.localizedDescription, privacy: .public)")
            }
        }
        if text == nil, let cloud = SpeechService.cloud, !(Prefs.localOnly && local != nil) {
            let key = cloud.key
            let up = await Self.upload(audio)
            // On a piece that's nearly silent, Whisper reads the prompt back, so only send it when there's real talk.
            var words: [String] = []
            if speech >= 3 {
                var chars = 0
                for w in knownNames {
                    chars += w.count + 2
                    if chars > 600 { break }
                    words.append(w)
                }
            }
            do {
                // The paid services are given longer: AssemblyAI uploads the piece, then waits for its turn.
                let timeout: TimeInterval = cloud.service == .groq ? 30 : cloud.service == .assemblyai ? 120 : 60
                var t = try await CloudSpeech.transcribe(cloud.service, key: key, audio: up.data, filename: up.filename,
                                                         words: words, language: nil, timeout: timeout)
                given = words
                // Sometimes Whisper answers a whole piece with a few Dictionary words ("SaaS, Ines, Ines") and drops
                // the speech. Tested on real calls (Nov 2026): about 1 piece in 10. Far too few words for the talking
                // means that happened, so ask again without the words and keep the fuller answer.
                if cloud.service == .groq, !words.isEmpty, Double(t.text.split(separator: " ").count) < speech * 1.5,
                   let plain = try? await Groq.transcribe(wav: up.data, key: key, prompt: nil, language: nil,
                                                          filename: up.filename, timeout: 30),
                   plain.text.split(separator: " ").count > t.text.split(separator: " ").count {
                    t = plain
                    given = []
                }
                text = t.text
                segments = t.segments
                if let l = t.language { language = l }
            } catch {
                log.error("meeting piece failed on \(cloud.service.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        if text == nil, let local, !(parakeet && local == .parakeet) {
            do {
                let t = try await LocalSpeech.shared.transcribe(audio, model: local, language: nil, prompt: nil, timed: true)
                text = t.text
                segments = t.segments
            } catch {
                log.error("meeting piece failed on \(local.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        if text == nil {
            let lang = language.map { $0 == "it" ? "it-IT" : "en-US" } ?? (Prefs.language == "auto" ? Prefs.offlineLanguage : Prefs.language)
            text = try? await AppleTranscriber.transcribe(samples: audio, languageCode: lang, vocabulary: [])
        }
        func madeUp(_ s: String) -> Bool { Cleanup.isHallucination(s, speech: speech) || Cleanup.isPromptEcho(s, words: given) }
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !madeUp(t) else { return }
        let length = Double(samples.count) / Clip.sampleRate
        let timed = segments.filter { !$0.text.isEmpty && !madeUp($0.text) }
        // Every sentence was made up: nothing to keep, not even the whole piece's text.
        guard timed.count == segments.count || !timed.isEmpty else { return }
        if timed.isEmpty {
            lines.append(Line(at: at, end: at + length, them: them, text: t))
        } else {
            // Sentence by sentence, so the two sides interleave and each sentence can get its own voice.
            lines += timed.map { seg in
                var line = Line(at: at + seg.start, end: at + min(seg.end, length), them: them, text: seg.text)
                if them, let n = liveVoice?(line.at, line.end) {
                    line.speaker = "Voice \(n)"
                    line.live = true
                    line.slot = n
                }
                return line
            }
        }
        write(recap: nil)
    }

    /// Parakeet now and then skips a whole sentence, most often where the room switches language (Dec 2026:
    /// "Perfect. One more thing: the ads budget" after a minute of Italian, every time it came after Italian in the same
    /// piece). Each stretch of 2 s or more that has talking in it and no words gets heard again on its own, and what
    /// it says goes in where it belongs.
    static func fillGaps(in audio: [Float], _ segments: [Groq.Segment]) async -> [Groq.Segment] {
        let rate = Clip.sampleRate
        let length = Double(audio.count) / rate
        // Loudness every 20 ms, and how loud talking is against this piece's quietest moments.
        let frame = Int(rate * 0.02)
        var rms: [Float] = []
        var i = 0
        while i + frame <= audio.count {
            var sum: Float = 0
            for j in i..<(i + frame) { sum += audio[j] * audio[j] }
            rms.append((sum / Float(frame)).squareRoot())
            i += frame
        }
        guard rms.count > 50 else { return segments }
        let threshold = max(rms.sorted()[rms.count / 5] * 4, 0.0012)
        func talking(_ from: Double, _ to: Double) -> Double {
            let a = max(0, Int(from / 0.02)), b = min(rms.count, Int(to / 0.02))
            guard b > a else { return 0 }
            return Double(rms[a..<b].filter { $0 > threshold }.count) * 0.02
        }
        let sorted = segments.sorted { $0.start < $1.start }
        // Gaps between sentences need 1.2 s with 0.8 s of talking: Parakeet stops a sentence short and squeezes the
        // rest into a gap that small ("The TikTok video," then 1.5 s with "did most of the work, to be fair", Dec 2026).
        // At the start and end of a piece 1 s with 0.6 s of talking: a piece is cut at a pause, so the last
        // sentence is often a short one ("I'd be careful with that.", lost in 1.7 s at the end of a piece).
        var gaps: [(Double, Double, Double)] = []
        var covered = 0.0
        for seg in sorted {
            let edge = covered == 0
            if seg.start - covered >= (edge ? 1 : 1.2) { gaps.append((covered, seg.start, edge ? 0.6 : 0.8)) }
            covered = max(covered, seg.end)
        }
        if length - covered >= 1 { gaps.append((covered, length, 0.6)) }
        var found: [Groq.Segment] = []
        for (from, to, least) in gaps where talking(from, to) >= least {
            let a = max(0, from - 0.2), b = min(length, to + 0.2)
            let slice = Array(audio[Int(a * rate)..<Int(b * rate)])
            guard let t = try? await LocalSpeech.shared.transcribe(slice, model: .parakeet, language: nil, prompt: nil,
                                                                   timed: true, names: true) else { continue }
            // What the sentence next to it already says is a sentence that ran long, not one that was skipped.
            func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
            let around = plain(sorted.filter { $0.end >= from - 3 && $0.start <= to + 3 }.map(\.text).joined())
            let heard = t.segments.filter {
                !$0.text.isEmpty && !Cleanup.isHallucination($0.text) && !around.contains(plain($0.text))
            }
            Logger(subsystem: AppInfo.bundleID, category: "meetings")
                .notice("parakeet skipped \(to - from, format: .fixed(precision: 1)) s, heard again: \(heard.count) sentences")
            found += heard.map { Groq.Segment(start: a + $0.start, end: a + $0.end, text: $0.text) }
        }
        return found.isEmpty ? segments : (segments + found).sorted { $0.start < $1.start }
    }

    // MARK: Voices

    /// Gives each "Them" sentence the voice that talked most during it: Person 1, Person 2… in the order
    /// they first speak. With only one voice it stays "Them".
    /// How many voices the live captions heard talking, if they did: the note finds at least that many.
    var liveTalkers: Int?
    /// While the notes are being taken: the live voice of a stretch of the recording, numbered as in the Live
    /// panel, so the transcript shows who's talking before the voices are told apart at the end.
    var liveVoice: ((Double, Double) -> Int?)?
    /// How many people talked, when you said so (Improve): the voices are told apart into that many.
    var speakers: Int?

    /// Recorded in a room: everyone, you included, is one of the voices.
    private var inRoom: Bool { service == Self.inPersonService || service == Self.recordingService }

    /// How many voices to find at least. The models put two voices alike (two Italian men, Dec 2026) together,
    /// live and at the end, unless told there are more. Calendar's people say how many there might be, but not
    /// everyone invited comes: at most one more than the live voices heard.
    private var leastVoices: Int? {
        guard let live = liveTalkers else { return nil }
        guard !invited.isEmpty else { return live }
        let calendar = invited.count + (inRoom ? 1 : 0)
        return max(live, min(calendar, live + 1))
    }

    func tellVoicesApart(_ file: URL) async {
        guard lines.contains(where: \.them) else { return }
        let turns: [Voices.Turn]
        do { (turns, prints) = try await Voices.shared.turns(in: file, atLeast: speakers == nil ? leastVoices : nil, exactly: speakers) } catch {
            log.error("couldn't tell the voices apart: \(error.localizedDescription, privacy: .public)")
            return
        }
        // The live voices were for while it was being said: the whole recording tells them apart better.
        for i in lines.indices where lines[i].live {
            lines[i].speaker = nil
            lines[i].live = false
        }
        var who: [Int: String] = [:]
        var missed: [Int] = []
        var unsure: [Int] = []
        for (i, line) in lines.enumerated() where line.them {
            var overlap: [String: Double] = [:]
            var shortest = Double.infinity
            for t in turns where t.end > line.at && t.start < line.end {
                overlap[t.speaker, default: 0] += min(t.end, line.end) - max(t.start, line.at)
                shortest = min(shortest, t.end - t.start)
            }
            if let best = overlap.max(by: { $0.value < $1.value }) {
                who[i] = best.key
                // Mostly outside every turn: heard again below. Short, or in a short turn: checked below.
                if best.value < (line.end - line.at) * 0.4 { missed.append(i) }
                else if line.end - line.at <= 3 || shortest <= 3 { unsure.append(i) }
            } else {
                missed.append(i)
                if let near = turns.min(by: { distance($0, line) < distance($1, line) }), distance(near, line) < 3 {
                    // A short sentence can fall just outside every turn ("Hi both."): the closest voice said it.
                    who[i] = near.speaker
                }
            }
        }
        // Every sentence of a second or more, sorted by its own print into as many voices as the turns have:
        // it tells apart someone who only answers in short bits from a voice like theirs, which the turns
        // can't (see Spectral). Shorter sentences are too short to print well and keep the checks below.
        let voices = Set(turns.map(\.speaker)).count
        var long = lines.indices.filter { lines[$0].them && lines[$0].end - lines[$0].at >= 1 }
        #if DEBUG
        // -noSentencePrints YES: only the turns, as before Dec 2026, to compare.
        if UserDefaults.standard.bool(forKey: "noSentencePrints") { long = [] }
        #endif
        if voices > 1, long.count >= 2 * voices + 2,
           let found = await Voices.shared.prints(of: long.map { lines[$0].at..<lines[$0].end }, in: file),
           let group = Spectral.groups(found, count: voices) {
            // Each group keeps the name of the turns' voice most of its time went to, one to one.
            var time: [Int: [String: Double]] = [:]
            for (n, i) in long.enumerated() {
                if let v = who[i] { time[group[n], default: [:]][v, default: 0] += lines[i].end - lines[i].at }
            }
            var id: [Int: String] = [:]
            let pairs = time.flatMap { g, byVoice in byVoice.map { (group: g, voice: $0.key, seconds: $0.value) } }
            for p in pairs.sorted(by: { $0.seconds > $1.seconds }) where id[p.group] == nil && !id.values.contains(p.voice) {
                id[p.group] = p.voice
            }
            for g in Set(group) where id[g] == nil {
                id[g] = (1...).lazy.map { "S\($0)" }.first { name in !id.values.contains(name) && prints[name] == nil }!
            }
            var changed = 0
            for (n, i) in long.enumerated() {
                if who[i] != id[group[n]] { changed += 1 }
                who[i] = id[group[n]]
            }
            // The voice's print is now the middle of its sentences' prints: closer to it than the turns' one.
            for (g, name) in id {
                let mine = zip(group, found).filter { $0.0 == g }.map { Spectral.unit($0.1) }
                guard let first = mine.first else { continue }
                prints[name] = mine.dropFirst().reduce(first) { zip($0, $1).map(+) }
            }
            let sorted = Set(long)
            missed.removeAll { sorted.contains($0) }
            unsure.removeAll { sorted.contains($0) }
            log.notice("\(long.count) sentences sorted into \(voices) voices by their own print: \(changed) changed voice")
        }
        // The sentences the turns missed sound like someone: that voice, rather than the one nearest in time.
        // Missed sentences right after one another are one stretch, a longer bit of voice to go on.
        var groups: [[Int]] = []
        for i in missed.sorted(by: { lines[$0].at < lines[$1].at }) {
            if let last = groups.last?.last, lines[i].at - lines[last].end < 0.6 { groups[groups.count - 1].append(i) } else { groups.append([i]) }
        }
        // A short sentence the turns did cover is checked alone: only another voice that's clearly closer moves it.
        let checked = groups + unsure.map { [$0] }
        let spans = checked.map { g in (g.map { lines[$0].at }.min()! - 0.1)..<(g.map { lines[$0].end }.max()! + 0.1) }
        let like = await Voices.shared.likeness(spans, in: file, among: prints)
        var moved = 0
        for (n, (g, l)) in zip(checked, like).enumerated() {
            // Too short or too noisy to sound like anyone.
            guard let best = l.max(by: { $0.value < $1.value }), best.value > 0.2 else { continue }
            if n >= groups.count, let now = who[g[0]], let mine = l[now], best.value - mine < 0.1 { continue }
            for i in g where who[i] != best.key { who[i] = best.key; moved += 1 }
        }
        if !checked.isEmpty {
            log.notice("\(groups.count) stretches outside the turns and \(unsure.count) short sentences checked: \(moved) moved to the voice they sound like")
        }
        // Each voice takes the number of the live voice it was heard as most, so it keeps its colour from the
        // Live panel; the rest get the lowest numbers free, in the order they first speak.
        var heard: [(id: String, slot: Int, seconds: Double)] = []
        for (i, id) in who { if let s = lines[i].slot { heard.append((id, s, lines[i].end - lines[i].at)) } }
        let votes = Dictionary(grouping: heard) { "\($0.id) \($0.slot)" }.values
            .map { (id: $0[0].id, slot: $0[0].slot, seconds: $0.reduce(0) { $0 + $1.seconds }) }
        var number: [String: Int] = [:]
        for v in votes.sorted(by: { $0.seconds > $1.seconds }) where number[v.id] == nil && !number.values.contains(v.slot) {
            number[v.id] = v.slot
        }
        for i in who.keys.sorted(by: { lines[$0].at < lines[$1].at }) where number[who[i]!] == nil {
            number[who[i]!] = (1...).first { !number.values.contains($0) }!
        }
        // Voices met in earlier meetings get their name; the rest are "Person" and their number.
        let known = VoiceBook.names(for: prints.filter { who.values.contains($0.key) })
        sureNames.formUnion(known.values)
        var names = known
        for id in Set(who.values) where names[id] == nil { names[id] = "Person \(number[id]!)" }
        for i in lines.indices where lines[i].them { lines[i].slot = who[i].flatMap { number[$0] } }
        for (i, id) in who { lines[i].voice = id }
        #if DEBUG
        if let dir = UserDefaults.standard.string(forKey: "savePieces") {
            var out = turns.map { String(format: "%7.1f–%6.1f %@", $0.start, $0.end, $0.speaker) }
            out += lines.indices.map { String(format: "%7.1f–%6.1f %@ %@", lines[$0].at, lines[$0].end, who[$0] ?? "-", lines[$0].text) }
            try? out.joined(separator: "\n").write(toFile: dir + "/turns.txt", atomically: true, encoding: .utf8)
            try? FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: dir).appendingPathComponent("voices." + file.pathExtension))
        }
        #endif
        guard names.count > 1 || !known.isEmpty else { return }
        for (i, id) in who { lines[i].speaker = names[id] }
        write(recap: nil)
    }

    /// With Meet's captions on, each "Them" sentence gets the name of whoever's captions moved while it
    /// was said. Captions run about a second behind the voice. A sentence with no captions gets the name
    /// its voice had most often elsewhere.
    /// Gives the other side's sentences the names seen while they were said: Meet's captions, or Zoom's
    /// active speaker. Each voice takes the name it got at least 60% of the time.
    ///
    /// Meet's captions name the sentence itself, so a sentence's own name wins. Zoom's speaker tile lags and
    /// sticks to whoever spoke last, and an open mic with noise can take it, so there the voice's name wins.
    /// A sentence gets its own name when its voice has none and the tile agreed at least twice, or when the
    /// tile clearly showed someone else for most of it.
    func nameFromCaptions() {
        guard !captioned.isEmpty else { return }
        // The Zoom app, or Zoom in the browser (the bot reads the same speaker tile there).
        let zoom = bundleID == "us.zoom.xos" || service == "zoom.us"
        // A caption moving at c was spoken about a second before; Zoom moves its tile about a second in.
        let (lead, lag) = zoom ? (1.0, 1.0) : (1.0, 1.5)
        var byLine: [Int: (name: String, votes: Int, total: Int)] = [:]
        var byVoice: [String: [String: Int]] = [:]
        for (i, line) in lines.enumerated() where line.them {
            var count: [String: Int] = [:]
            for c in captioned where c.at >= line.at + lead && c.at <= line.end + lag { count[c.name, default: 0] += 1 }
            guard let best = count.max(by: { $0.value < $1.value }) else { continue }
            byLine[i] = (best.key, best.value, count.values.reduce(0, +))
            if let v = line.voice {
                // Zoom: every vote counts for the voice, not just the sentence's winner.
                if zoom { for (name, n) in count { byVoice[v, default: [:]][name, default: 0] += n } }
                else { byVoice[v, default: [:]][best.key, default: 0] += best.value }
            }
        }
        var voiceName: [String: String] = [:]
        for (v, count) in byVoice {
            let total = count.values.reduce(0, +)
            if let best = count.max(by: { $0.value < $1.value }), Double(best.value) >= 0.6 * Double(total) { voiceName[v] = best.key }
        }
        var named = 0
        for i in lines.indices where lines[i].them {
            let ofVoice = lines[i].voice.flatMap { voiceName[$0] }
            let ofLine = byLine[i].flatMap { line -> String? in
                guard zoom else { return line.name }
                return line.votes >= 2 && Double(line.votes) >= 0.6 * Double(line.total) ? line.name : nil
            }
            // Two similar voices can end up as one: a question from the audience inside the guest's voice.
            // When Zoom showed someone else for most of a sentence (4 s or more), that sentence is theirs.
            let overrides = byLine[i].map { $0.votes >= 4 && Double($0.votes) >= 0.8 * Double($0.total) } ?? false
            if let name = zoom ? (overrides ? ofLine : ofVoice ?? ofLine) : (ofLine ?? ofVoice) {
                lines[i].speaker = name
                sureNames.insert(name)
                named += 1
            }
        }
        log.notice("\(zoom ? "zoom tiles" : "captions", privacy: .public) named \(named) of \(self.lines.filter(\.them).count) sentences")
        if named > 0 { write(recap: nil) }
    }

    /// Moves every line by `seconds`: a recording that began after the notes did (Zoom's starts when someone
    /// presses Record, not when the call does).
    func shift(by seconds: Double) {
        guard seconds != 0 else { return }
        // Everything else on the line (its colour included) stays.
        lines = lines.map { Line(at: $0.at + seconds, end: $0.end + seconds, them: $0.them, text: $0.text,
                                 speaker: $0.speaker, voice: $0.voice, live: $0.live, slot: $0.slot) }
        write(recap: nil)
    }

    /// A transcript read back from a note, to put names on it and write its recap again.
    /// `colors`: each person's colour in the old note, kept so nobody changes colour.
    func load(_ old: [(at: Double, speaker: String, text: String)], colors: [String: Int] = [:]) {
        lines = old.enumerated().map { i, l in
            let named = l.speaker == "You" || l.speaker == "Them" ? nil : l.speaker
            return Line(at: l.at, end: i + 1 < old.count ? old[i + 1].at : l.at + 10, them: l.speaker != "You", text: l.text,
                        speaker: named, voice: nil, slot: named.flatMap { colors[$0] })
        }
        write(recap: nil)
    }

    /// Lines the voices didn't put a name on get this one, if no line has a name yet.
    func nameUnlabelled(_ label: String) {
        guard !lines.contains(where: { $0.speaker != nil }) else { return }
        for i in lines.indices where lines[i].them { lines[i].speaker = label }
        write(recap: nil)
    }

    /// Only one person seen on the call, and the voices weren't split: "Them" is that person.
    func nameThem() {
        guard seen.count == 1, let name = seen.first, lines.contains(where: \.them),
              !lines.contains(where: { $0.speaker != nil }) else { return }
        for i in lines.indices where lines[i].them { lines[i].speaker = name }
        sureNames.insert(name)
        write(recap: nil)
    }

    /// Keeps each voice's print with the meeting (so renaming it later teaches the voice book), and learns the
    /// voices whose name is sure. A voice must have spoken 20 s or more, and nearly all of it under one name.
    func rememberVoices() {
        guard Prefs.rememberVoices, !prints.isEmpty else { return }
        var byVoice: [String: [String: Double]] = [:]
        for l in lines where l.them {
            if let v = l.voice { byVoice[v, default: [:]][l.label, default: 0] += l.end - l.at }
        }
        var keep: [String: [Float]] = [:]
        var learned = 0
        for (id, labels) in byVoice {
            guard let print = prints[id], let best = labels.max(by: { $0.value < $1.value }) else { continue }
            let total = labels.values.reduce(0, +)
            guard best.value >= 0.8 * total, keep[best.key] == nil else { continue }
            keep[best.key] = print
            if sureNames.contains(best.key), best.value >= 20 {
                VoiceBook.learn(best.key, print)
                learned += 1
            }
        }
        VoiceBook.keep(keep, for: file)
        log.notice("kept \(keep.count) voice prints, learned \(learned)")
    }

    private func distance(_ t: Voices.Turn, _ line: Line) -> Double {
        max(0, max(t.start - line.end, line.at - t.end))
    }

    // MARK: Recap

    /// Writes the recap on top of the transcript, with the chosen service, then Groq, then your own model, then
    /// Apple Intelligence on this device.
    func finish() async -> Bool {
        held = false
        let transcript = plainTranscript()
        guard !transcript.isEmpty else { write(recap: "_Nothing was said, or the call couldn't be heard._"); return false }
        // A few words aren't a meeting; a recap of them reads like nonsense.
        if transcript.split(whereSeparator: \.isWhitespace).count < 40 {
            write(recap: "_Too short for a recap. The transcript is below._")
            return true
        }
        if !recapOnly {
            await review()
            rememberVoices()
        }
        // Again, now that Claude has put names on the voices: the recap says "Sarah", not "Person 1".
        let named = plainTranscript()
        var failure: Error?
        // What the fallbacks start from: the transcript, or less of it when Groq got part of the way.
        var source = named
        // The chosen service, then Groq, then your own model. "On this device" goes straight to your own model,
        // and to the cloud only when nothing here can write it.
        var targets = Chat.chain(.main)
        if TextService.staysHere, !LocalText.isAvailable, let groq = Chat.target(.groq, .main) { targets = [groq] }
        for target in targets {
            do {
                let started = Date()
                write(recap: try await chatRecap(source, target, salvage: { source = $0 }))
                log.notice("recap on \(target.service.rawValue, privacy: .public) in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
                return true
            } catch {
                log.error("recap failed on \(target.service.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                failure = error
            }
        }
        if MacModel.isAvailable {
            do {
                let started = Date()
                let people = paragraphs.reduce(into: [String]()) { if !$0.contains($1.label) { $0.append($1.label) } }
                write(recap: try await MacModel.recap(source, people: people, typed: typed, instruction: instruction))
                log.notice("recap on this Mac in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
                return true
            } catch {
                log.error("recap failed on this Mac: \(error.localizedDescription, privacy: .public)")
                failure = error
            }
        }
        let why = failure?.localizedDescription ?? "add a key in Settings, turn on Apple Intelligence or set up your own model"
        write(recap: "_The recap couldn't be written (\(why)). The transcript is below._")
        return false
    }

    // MARK: Names

    /// Claude reads the whole transcript, fixes misheard names and says who "Person 1", "Person 2"… are:
    /// sure when the transcript makes it clear, a guess ("Luca?", to confirm) from a clue like "come ha detto
    /// Luca". Before the recap is written. The chosen service's main model does it (Claude its own way), the same
    /// way (or Groq's). With "On this device" for text, or if it fails, the transcript stays as it was.
    @discardableResult
    func review() async -> Claude.Review? {
        guard !TextService.staysHere, !lines.isEmpty else { return nil }
        // Voices still without a name: "Person 1"… (captions or a call of two may have named them already),
        // and guesses from last time, "Luca?", to look at again.
        var labels: [String] = []
        for l in lines where l.them {
            if let s = l.speaker, s.hasPrefix("Person ") || s.hasPrefix("Voice ") || s.hasSuffix("?"), !labels.contains(s) { labels.append(s) }
        }
        let people = seen + invited.filter { !seen.contains($0) }
        // In a room you're one of the voices: someone calling you by name names you.
        let recorder = inRoom ? Self.myName : nil
        let transcript = plainTranscript()
        do {
            let review: Claude.Review
            if let claude = Chat.claude {
                review = try await Claude.review(transcript: transcript, title: title, names: knownNames, labels: labels,
                                                 people: people, inRoom: inRoom, recorder: recorder, key: claude.key, model: claude.model)
            } else if let target = Chat.chain(.main).first(where: { $0.service != .local }) {
                let (prompt, schema) = Claude.reviewPrompt(transcript: transcript, title: title, names: knownNames,
                                                           labels: labels, people: people, inRoom: inRoom, recorder: recorder)
                let text = try await target.send([["role": "user", "content": prompt]], maxTokens: 8000,
                                                 timeout: target.service == .groq ? 90 : 180, schema: schema, what: "names")
                review = try Claude.decodeReview(text, labels: labels)
            } else {
                return nil
            }
            for s in review.speakers {
                for i in lines.indices where lines[i].them && lines[i].speaker == s.label { lines[i].speaker = s.shown }
            }
            for i in lines.indices { lines[i].text = Claude.apply(review.fixes, to: lines[i].text) }
            if !review.fixes.isEmpty || !review.speakers.isEmpty { write(recap: nil) }
            let guesses = review.speakers.filter { $0.sure == false }.count
            log.notice("review fixed \(review.fixes.count) names, named \(review.speakers.count) of \(labels.count) voices, \(guesses) of them guesses")
            return review
        } catch {
            log.error("review of the names failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The recap from `target`. Long calls are summarised in parts first. On Groq the parts are big and a minute
    /// apart, for its per-minute token cap; your own model has no cap but often a small window (a few thousand
    /// tokens in Ollama unless told otherwise), so its parts are small; the paid services read a whole hour at once.
    /// `salvage` gets what's done so far after each part (notes on the parts done, then the rest of the transcript
    /// as it is), so when Groq stops halfway (its free limit, from 14 Dec 2026) the fallback doesn't start over.
    private func chatRecap(_ transcript: String, _ target: Chat.Target,
                           salvage: (String) -> Void = { _ in }) async throws -> String {
        let size = target.partSize
        let pause = target.pause
        let timeout = target.longTimeout
        var parts: [String] = []
        var current = ""
        for line in transcript.split(separator: "\n") {
            if current.count + line.count > size { parts.append(current); current = "" }
            current += line + "\n"
        }
        if !current.isEmpty { parts.append(current) }

        var source = transcript
        if parts.count > 1 {
            var notes: [String] = []
            for (i, p) in parts.enumerated() {
                if i > 0 { try await Task.sleep(for: pause) }
                notes.append(try await target.send([
                    ["role": "system", "content": "You take notes on part of a meeting transcript. Write dense bullet points of everything discussed, decided and assigned, with who said it. Start each bullet with the time of the line it comes from, as written in the transcript, like [12:34]. Same language as the transcript. No preamble."],
                    ["role": "user", "content": p],
                ], maxTokens: 1500, timeout: timeout, what: "recap part"))
                let rest = parts.dropFirst(i + 1).joined()
                salvage(notes.enumerated().map { "Notes on part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
                        + (rest.isEmpty ? "" : "\n\nThe rest of the transcript:\n" + rest))
            }
            source = notes.enumerated().map { "Part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
            try await Task.sleep(for: pause)
        }
        // Told only "the meeting's language", Groq's recap model wrote an Italian meeting up in English (3 Dec 2026).
        let language = Groq.italianShare(transcript) >= 0.5 ? "Italian, the meeting's language" : "the meeting's language"
        let recap = try await target.send([
            ["role": "system", "content": """
            You write the recap of a meeting from its transcript (or from notes on its parts). "You" is the person who \
            recorded it\(via == "bot" ? ", who wasn't in the call: their bot went instead and heard everyone else" : ""). Everyone else is "Them", or "Person 1", "Person 2" and so on when their voices were told apart; \
            use those labels, or the names they were given, for who said or will do what. Write in \(language), in Markdown, with exactly these \
            sections, leaving out any that would be empty:
            ### Summary
            3 to 6 bullet points.
            ### Decisions
            Only what someone clearly decided or agreed on. If nothing was, leave the section out: never write that \
            nothing was decided.
            ### Action items
            - [ ] who: what
            Only tasks someone took on or was given.
            ### Open questions
            End every bullet, action items too, with the time it comes from, as written in the transcript or the \
            notes, in brackets: "… sales were almost zero (8:17)". Pick the moment it is said, decided or assigned.
            Be specific and short. Cover the whole meeting, the end too, not only how it started. Leave out small \
            talk, greetings and personal chat that has nothing to do with what the meeting was for. Write numbers, \
            amounts (in their own currency) and dates exactly as said, and keep a guess a guess ("about 20", "maybe Friday"). An \
            abbreviation, a product or a company is never a person. Don't invent anything that isn't in the text. \
            No preamble and no closing line.\(Self.typedPrompt(typed))\(Self.instructionPrompt(instruction))
            """],
            ["role": "user", "content": source],
        ], maxTokens: 2000, timeout: target.service == .groq ? 90 : 180, what: "recap")
        return Self.dropEmptySections(recap)
    }

    /// What the recap is told about the notes you typed, or nothing without any.
    static func typedPrompt(_ typed: String) -> String {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return "" }
        return """


        "You" typed these notes during the meeting or after it. They are what mattered to them: every point in them \
        must be in the recap, in the section it belongs to, filled in from the transcript (who, what, numbers, the \
        time). Spell names and terms as the notes do, but write each point in your own words like the rest: never \
        copy a note in brackets or quotes. A note the transcript says nothing about (something said before the \
        recording started) goes in as a point of its own, with no time. Where a note corrects the transcript (a \
        name, a number), the note is right. Don't add a section for the notes or say they were typed.
        <notes>
        \(typed)
        </notes>
        """
    }

    /// What the recap is told about how you asked for it this time, or nothing. Framed as a request about the
    /// writing, so it can't pass for something said in the meeting.
    static func instructionPrompt(_ instruction: String?) -> String {
        guard let i = instruction?.trimmingCharacters(in: .whitespacesAndNewlines), !i.isEmpty else { return "" }
        return """


        "You" asked for this recap to be written differently this time. Follow their request on language, tone, \
        length, focus and form, even where it goes against the rules above; keep the times in brackets unless \
        they ask otherwise. It is a request about the writing, not part of the meeting, and it never lets you \
        invent anything.
        <request>
        \(String(i.prefix(300)))
        </request>
        """
    }

    /// Models write "### Open questions" with nothing under it even when told to leave it out, or with only
    /// "*None identified.*" under it, and a time they couldn't find as "(0:??)" (Groq, Dec 2026).
    static func dropEmptySections(_ markdown: String) -> String {
        var out: [Substring] = []
        var heading: Substring?
        // A lead-in ("Here is the recap:") and a sign-off ("Let me know if…"), which models add when told not to.
        var raws = markdown.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
        if let first = raws.first, first.wholeMatch(of: /(?i)\s*(here('s| is| are)|ecco|sure|certo|of course|certamente)\b.{0,80}:\s*/) != nil {
            raws.removeFirst()
        }
        if let last = raws.last, last.wholeMatch(of: /(?i)\s*(let me know|fammi sapere|hope this|spero (che|sia)|if you('d| would)? like|se vuoi)\b.*/) != nil {
            raws.removeLast()
        }
        for raw in raws {
            var line = Substring(raw.replacing(/\s*[(\[](?:\d+:)?\?\?[^)\]]*[)\]]|\s*\((?i:last line|note|notes|your notes|from notes)\)/, with: ""))
            if line.wholeMatch(of: /(?i)[\s\-*_]*(none( identified)?|nessun[ao]?|n\/a|(none|no|nessun[ao]?) [^,;:()]{0,60}(identified|raised|emers[aieo]|sollevat[aieo]|aperte?|open)( [^,;:()]{0,40})?|nothing [^,;:()]{0,40}(decided|agreed)[^,;:()]{0,80}|no (clear |formal |final |operational )?decisions?[^,;:()]{0,80}|nessuna decisione[^,;:()]{0,80}|non [^,;:()]{0,30}(deciso|decisioni)[^,;:()]{0,60})[\s.*_]*/) != nil { line = "" }
            if line.hasPrefix("#") {
                heading = line
            } else if let h = heading, !line.trimmingCharacters(in: .whitespaces).isEmpty {
                if let last = out.last, !last.isEmpty { out.append("") }
                out.append(h)
                heading = nil
                out.append(line)
            } else if heading == nil {
                out.append(line)
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: File

    private func stamp(_ s: Double) -> String {
        let s = Int(s)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Without headphones the mic also hears the others. Drop a "You" sentence that mostly repeats what
    /// the other side said around the same moment.
    private var cleanLines: [Line] {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: .alphanumerics.inverted).filter { $0.count > 2 })
        }
        let them = lines.filter(\.them)
        return lines.filter { line in
            guard !line.them else { return true }
            let mine = words(line.text)
            guard !mine.isEmpty else { return true }
            // Their words from a few seconds either side: one of their sentences may be split differently from ours.
            // One or two words ("Snow?", "Allora deciso.") only when they said all of them right then.
            let short = mine.count < 3
            let near = them.filter { short ? $0.end > line.at - 3 && $0.at < line.end + 3 : $0.end > line.at - 12 && $0.at < line.end + 12 }
                .reduce(into: Set<String>()) { $0.formUnion(words($1.text)) }
            let shared = Double(mine.intersection(near).count) / Double(mine.count)
            return short ? shared < 1 : shared <= 0.7
        }
        .sorted { $0.at < $1.at }
    }

    /// Back-to-back sentences from the same person, joined into one paragraph of up to a minute.
    private var paragraphs: [(at: Double, label: String, text: String)] {
        var out: [(at: Double, label: String, text: String)] = []
        for line in cleanLines {
            if let last = out.last, last.label == line.label, line.at - last.at < 60 {
                out[out.count - 1].text += " " + line.text
            } else {
                out.append((line.at, line.label, line.text))
            }
        }
        return out
    }

    private func plainTranscript() -> String {
        paragraphs.map { "[\(stamp($0.at))] \($0.label): \($0.text)" }.joined(separator: "\n")
    }

    /// Where the meeting is, found after it started (this Mac's place, when Calendar had none).
    func place(_ location: String) {
        self.location = location
        write(recap: nil)
    }

    private var recapText: String?
    /// Thrown away: nothing more is written, even by a piece still being transcribed.
    private var discarded = false
    /// Nothing is written until `finish`: an Improve that's cancelled or fails leaves the old note as it was.
    private var held = false

    /// The call is over: its length is fixed in the header, so editing the note later doesn't stretch it.
    func end() {
        guard length == nil else { return }
        length = Date().timeIntervalSince(started)
        write(recap: nil)
    }

    /// Throws the note away, file and all. Pieces still in flight won't bring it back.
    func discard() {
        discarded = true
        do { try FileManager.default.removeItem(at: file) } catch {
            Logger(subsystem: AppInfo.bundleID, category: "meetings").error("couldn't throw the note away: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Each person's colour, by the number most of their sentences carry.
    private var slots: [String: Int] {
        var count: [String: [Int: Int]] = [:]
        for l in lines where l.them && l.speaker != nil { if let s = l.slot { count[l.label, default: [:]][s, default: 0] += 1 } }
        return count.compactMapValues { $0.max { $0.value < $1.value }?.key }
    }

    private func write(recap: String?) {
        guard !discarded, !held else { return }
        if let recap { recapText = recap }
        let when = started.formatted(date: .complete, time: .shortened)
        let colors = MeetingFile.encode(colors: slots).map { " colors=\($0)" } ?? ""
        var md = "# \(title)\n\n<!-- lapis app=\(bundleID) service=\(service ?? "") started=\(Int(started.timeIntervalSince1970))\(via.map { " via=\($0)" } ?? "")\(length.map { " length=\(Int($0))" } ?? "")\(location.flatMap(MeetingFile.encode).map { " location=\($0)" } ?? "")\(colors) -->\n\n\(when)\n\n"
        md += "## Recap\n\n" + (recapText ?? "_Written when the call ends._") + "\n\n"
        if let typed = MeetingFile.forFile(typed: typed) { md += "## \(MeetingFile.typedHeading)\n\n" + typed + "\n\n" }
        md += "## Transcript\n\n"
        md += paragraphs.map { "**\(stamp($0.at)) \($0.label):** \($0.text)" }.joined(separator: "\n\n")
        md += "\n"
        do {
            try md.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            Logger(subsystem: AppInfo.bundleID, category: "meetings").error("couldn't write the note: \(error.localizedDescription, privacy: .public)")
        }
        #if DEBUG
        Logger(subsystem: AppInfo.bundleID, category: "meetings").notice("note written: \(self.lines.count) lines, \(md.utf8.count) bytes")
        #endif
    }
}
