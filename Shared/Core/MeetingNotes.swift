import Foundation
#if os(macOS)
import AppKit
#endif
import os

/// Meeting notes: while the call runs, both sides are transcribed in ~25 s pieces and written to a Markdown
/// file in the meetings folder (Settings → Meetings). When the call ends, the voices on the other side are told apart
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
        var label: String { them ? speaker ?? "Them" : "You" }
    }

    let file: URL

    /// Where the notes go: Documents → Verbatim Meetings unless another folder is picked in Settings → Meetings
    /// (an Obsidian vault, iCloud Drive…, so the notes sync and are searchable there).
    static var folder: URL {
        if let f = UserDefaults.standard.string(forKey: Prefs.Key.meetingsFolder), !f.isEmpty {
            return URL(fileURLWithPath: (f as NSString).expandingTildeInPath, isDirectory: true)
        }
        return defaultFolder
    }
    static var defaultFolder: URL {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Verbatim Meetings", isDirectory: true)
        #else
        URL.documentsDirectory.appending(path: "Meetings", directoryHint: .isDirectory)
        #endif
    }

    /// The meeting files in `folder`.
    static func files(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }
    }

    /// Points the notes at `new`, moving the meetings already written there when `move` is set.
    /// A file with the same name already in the new folder is left where it was. Returns how many moved.
    @discardableResult
    static func changeFolder(to new: URL, move: Bool) -> Int {
        let old = folder
        var moved = 0
        if move, old.standardizedFileURL != new.standardizedFileURL {
            try? FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
            for url in files(in: old) {
                let target = new.appending(path: url.lastPathComponent)
                guard !FileManager.default.fileExists(atPath: target.path) else { continue }
                if (try? FileManager.default.moveItem(at: url, to: target)) != nil { moved += 1 }
            }
            // The kept recordings go with them.
            let rec = old.appending(path: "Recordings")
            let newRec = new.appending(path: "Recordings")
            for name in (try? FileManager.default.contentsOfDirectory(atPath: rec.path)) ?? [] where name.hasSuffix(".m4a") {
                try? FileManager.default.createDirectory(at: newRec, withIntermediateDirectories: true)
                try? FileManager.default.moveItem(at: rec.appending(path: name), to: newRec.appending(path: name))
            }
        }
        #if os(macOS)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #else
        let home = NSHomeDirectory()
        #endif
        let path = new.path.hasPrefix(home + "/") ? "~" + new.path.dropFirst(home.count) : new.path
        if new.standardizedFileURL == defaultFolder.standardizedFileURL {
            UserDefaults.standard.removeObject(forKey: Prefs.Key.meetingsFolder)
        } else {
            UserDefaults.standard.set(path, forKey: Prefs.Key.meetingsFolder)
        }
        return moved
    }
    private let title: String
    private let started: Date
    var startedAt: Date { started }
    private(set) var lines: [Line] = []
    private var language: String?
    private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    private let bundleID: String
    private let service: String?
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

    /// The `service` of a meeting made from a recording instead of a call.
    static let recordingService = "recording"
    /// The `service` of a meeting in a room, heard only through the mic.
    static let inPersonService = "in-person"
    /// How long the recording is; for a call it's worked out from when the notes were last written.
    private let length: Double?
    /// Where the meeting is, from the Calendar event ("Via Roma 1, Torino", "Room 4").
    private(set) var location: String?

    init(title: String, bundleID: String, service: String?, started: Date, people: [String] = [], length: Double? = nil,
         location: String? = nil) {
        self.title = title
        self.length = length
        self.location = location
        invited = people
        var names = people
        for w in Vocabulary.all().map(\.word) where !names.contains(w) { names.append(w) }
        knownNames = names
        self.bundleID = bundleID
        self.service = service
        self.started = started
        let folder = Self.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = started.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)",
                                                timeZone: .current, calendar: .current))
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        file = folder.appendingPathComponent("\(stamp) \(safe).md")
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
    func transcribe(_ samples: [Float], at: Double, them: Bool) async {
        let speech = Clip.speechSeconds(samples)
        guard speech >= 0.8 else { return }
        let audio = Clip.boost(samples)
        var text: String?
        var segments: [Groq.Segment] = []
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
            } catch {
                log.error("meeting piece failed on Parakeet: \(error.localizedDescription, privacy: .public)")
            }
        }
        if text == nil, let key = Keychain.groqKey, !(Prefs.localOnly && local != nil), !GroqLimits.speechResting {
            let up = Groq.upload(audio)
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
                var t = try await Groq.transcribe(wav: up.data, key: key, prompt: words.joined(separator: ", "),
                                                  language: nil, filename: up.filename, timeout: 30)
                // Sometimes Whisper answers a whole piece with a few Dictionary words ("SaaS, Pia, Pia") and drops
                // the speech. Tested on real calls (Nov 2026): about 1 piece in 10. Far too few words for the talking
                // means that happened, so ask again without the words and keep the fuller answer.
                if !words.isEmpty, Double(t.text.split(separator: " ").count) < speech * 1.5,
                   let plain = try? await Groq.transcribe(wav: up.data, key: key, prompt: nil, language: nil,
                                                          filename: up.filename, timeout: 30),
                   plain.text.split(separator: " ").count > t.text.split(separator: " ").count {
                    t = plain
                }
                text = t.text
                segments = t.segments
                if let l = t.language { language = l }
            } catch {
                log.error("meeting piece failed on Groq: \(error.localizedDescription, privacy: .public)")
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
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !Cleanup.isHallucination(t) else { return }
        let length = Double(samples.count) / Clip.sampleRate
        let timed = segments.filter { !$0.text.isEmpty && !Cleanup.isHallucination($0.text) }
        if timed.isEmpty {
            lines.append(Line(at: at, end: at + length, them: them, text: t))
        } else {
            // Sentence by sentence, so the two sides interleave and each sentence can get its own voice.
            lines += timed.map { Line(at: at + $0.start, end: at + min($0.end, length), them: them, text: $0.text) }
        }
        write(recap: nil)
    }

    // MARK: Voices

    /// Gives each "Them" sentence the voice that talked most during it: Person 1, Person 2… in the order
    /// they first speak. With only one voice it stays "Them".
    func tellVoicesApart(_ file: URL) async {
        guard lines.contains(where: \.them) else { return }
        let turns: [Voices.Turn]
        do { (turns, prints) = try await Voices.shared.turns(in: file) } catch {
            log.error("couldn't tell the voices apart: \(error.localizedDescription, privacy: .public)")
            return
        }
        var who: [Int: String] = [:]
        for (i, line) in lines.enumerated() where line.them {
            var overlap: [String: Double] = [:]
            for t in turns where t.end > line.at && t.start < line.end {
                overlap[t.speaker, default: 0] += min(t.end, line.end) - max(t.start, line.at)
            }
            if let best = overlap.max(by: { $0.value < $1.value })?.key {
                who[i] = best
            } else if let near = turns.min(by: { distance($0, line) < distance($1, line) }), distance(near, line) < 3 {
                // A short sentence can fall just outside every turn ("Hi both."): the closest voice said it.
                who[i] = near.speaker
            }
        }
        // Voices met in earlier meetings get their name; the rest are numbered in the order they first speak.
        let known = VoiceBook.names(for: prints.filter { who.values.contains($0.key) })
        sureNames.formUnion(known.values)
        var names = known
        var numbered = 0
        for i in who.keys.sorted(by: { lines[$0].at < lines[$1].at }) where names[who[i]!] == nil {
            numbered += 1
            names[who[i]!] = "Person \(numbered)"
        }
        for (i, id) in who { lines[i].voice = id }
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
        let zoom = bundleID == "us.zoom.xos"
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
        lines = lines.map { Line(at: $0.at + seconds, end: $0.end + seconds, them: $0.them, text: $0.text,
                                 speaker: $0.speaker, voice: $0.voice) }
        write(recap: nil)
    }

    /// A transcript read back from a note, to put names on it and write its recap again.
    func load(_ old: [(at: Double, speaker: String, text: String)]) {
        lines = old.enumerated().map { i, l in
            Line(at: l.at, end: i + 1 < old.count ? old[i + 1].at : l.at + 10, them: l.speaker != "You", text: l.text,
                 speaker: l.speaker == "You" || l.speaker == "Them" ? nil : l.speaker, voice: nil)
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

    /// Writes the recap on top of the transcript, with Groq or, for "Only this Mac" or when Groq fails,
    /// with Apple Intelligence on this Mac.
    func finish() async -> Bool {
        let transcript = plainTranscript()
        guard !transcript.isEmpty else { write(recap: "_Nothing was said, or the call couldn't be heard._"); return false }
        // A few words aren't a meeting; a recap of them reads like nonsense.
        if transcript.split(whereSeparator: \.isWhitespace).count < 40 {
            write(recap: "_Too short for a recap. The transcript is below._")
            return true
        }
        await review()
        rememberVoices()
        // Again, now that Claude has put names on the voices: the recap says "Sarah", not "Person 1".
        let named = plainTranscript()
        let key = Keychain.groqKey
        var failure: Error?
        // What the fallbacks start from: the transcript, or less of it when Groq got part of the way.
        var source = named
        if let key, !(Prefs.localOnly && LocalText.isAvailable) {
            do {
                write(recap: try await chatRecap(named, key: key, model: Prefs.recapModel, salvage: { source = $0 }))
                return true
            } catch {
                log.error("recap failed on Groq: \(error.localizedDescription, privacy: .public)")
                failure = error
            }
        }
        if LocalText.usesServer, let url = LocalServer.url {
            do {
                let started = Date()
                write(recap: try await chatRecap(source, key: LocalServer.key, model: LocalServer.model, server: url))
                log.notice("recap on your own model in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
                return true
            } catch {
                log.error("recap failed on your own model: \(error.localizedDescription, privacy: .public)")
                failure = error
            }
        }
        if MacModel.isAvailable {
            do {
                let started = Date()
                let people = paragraphs.reduce(into: [String]()) { if !$0.contains($1.label) { $0.append($1.label) } }
                write(recap: try await MacModel.recap(source, people: people))
                log.notice("recap on this Mac in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
                return true
            } catch {
                log.error("recap failed on this Mac: \(error.localizedDescription, privacy: .public)")
                failure = error
            }
        }
        let why = failure?.localizedDescription ?? "add a Groq key, turn on Apple Intelligence or set up your own model"
        write(recap: "_The recap couldn't be written (\(why)). The transcript is below._")
        return false
    }

    // MARK: Names

    /// Claude reads the whole transcript, fixes misheard names and says who "Person 1", "Person 2"… are
    /// when the transcript makes it clear. Before the recap is written.
    /// Without a Claude key, with "Only this Mac", or if it fails, the transcript stays as it was.
    @discardableResult
    func review() async -> Claude.Review? {
        guard let key = Keychain.claudeKey, !Prefs.localOnly, !lines.isEmpty else { return nil }
        // Voices still without a name: "Person 1"… (captions or a call of two may have named them already).
        var labels: [String] = []
        for l in lines where l.them {
            if let s = l.speaker, s.hasPrefix("Person "), !labels.contains(s) { labels.append(s) }
        }
        let people = seen + invited.filter { !seen.contains($0) }
        do {
            // In a room you're one of the voices: Claude can name you when someone calls you by name.
            let recorder = service == Self.inPersonService ? (NSFullUserName().isEmpty ? nil : NSFullUserName()) : nil
            let review = try await Claude.review(transcript: plainTranscript(), title: title, names: knownNames,
                                                 labels: labels, people: people, recorder: recorder, key: key)
            for s in review.speakers {
                for i in lines.indices where lines[i].them && lines[i].speaker == s.label { lines[i].speaker = s.name }
            }
            for i in lines.indices { lines[i].text = Claude.apply(review.fixes, to: lines[i].text) }
            if !review.fixes.isEmpty || !review.speakers.isEmpty { write(recap: nil) }
            log.notice("claude fixed \(review.fixes.count) names, named \(review.speakers.count) of \(labels.count) voices")
            return review
        } catch {
            log.error("claude review failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The recap from Groq, or from your own model when `server` is set. Long calls are summarised in parts
    /// first. On Groq the parts are big and a minute apart, for its per-minute token cap; your own model has no
    /// cap but often a small window (a few thousand tokens in Ollama unless told otherwise), so its parts are small.
    /// `salvage` gets what's done so far after each part (notes on the parts done, then the rest of the transcript
    /// as it is), so when Groq stops halfway (its free limit, from 14 Dec 2026) the fallback doesn't start over.
    private func chatRecap(_ transcript: String, key: String, model: String, server: URL? = nil,
                           salvage: (String) -> Void = { _ in }) async throws -> String {
        let size = server == nil ? 14_000 : 6_000
        let pause: Duration = server == nil ? .seconds(62) : .zero
        let timeout: TimeInterval = server == nil ? 60 : 180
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
                notes.append(try await Groq.chat([
                    ["role": "system", "content": "You take notes on part of a meeting transcript. Write dense bullet points of everything discussed, decided and assigned, with who said it. Start each bullet with the time of the line it comes from, as written in the transcript, like [12:34]. Same language as the transcript. No preamble."],
                    ["role": "user", "content": p],
                ], key: key, model: model, maxTokens: 1500, timeout: timeout, server: server))
                let rest = parts.dropFirst(i + 1).joined()
                salvage(notes.enumerated().map { "Notes on part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
                        + (rest.isEmpty ? "" : "\n\nThe rest of the transcript:\n" + rest))
            }
            source = notes.enumerated().map { "Part \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
            try await Task.sleep(for: pause)
        }
        let recap = try await Groq.chat([
            ["role": "system", "content": """
            You write the recap of a meeting from its transcript (or from notes on its parts). "You" is the person who \
            recorded it. Everyone else is "Them", or "Person 1", "Person 2" and so on when their voices were told apart; \
            use those labels, or the names they were given, for who said or will do what. Write in the meeting's language, in Markdown, with exactly these \
            sections, leaving out any that would be empty:
            ### Summary
            3 to 6 bullet points.
            ### Decisions
            ### Action items
            - [ ] who: what
            ### Open questions
            End every bullet, action items too, with the time it comes from, as written in the transcript or the \
            notes, in brackets: "… sales were almost zero (8:17)". Pick the moment it is said, decided or assigned.
            Be specific and short. Don't invent anything that isn't in the text. No preamble.
            """],
            ["role": "user", "content": source],
        ], key: key, model: model, maxTokens: 2000, timeout: server == nil ? 90 : 180, server: server)
        return Self.dropEmptySections(recap)
    }

    /// Models write "### Open questions" with nothing under it even when told to leave it out.
    static func dropEmptySections(_ markdown: String) -> String {
        var out: [Substring] = []
        var heading: Substring?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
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
            guard mine.count >= 3 else { return true }
            // Their words from a few seconds either side: one of their sentences may be split differently from ours.
            let near = them.filter { $0.end > line.at - 12 && $0.at < line.end + 12 }
                .reduce(into: Set<String>()) { $0.formUnion(words($1.text)) }
            return Double(mine.intersection(near).count) / Double(mine.count) <= 0.7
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

    private func write(recap: String?) {
        if let recap { recapText = recap }
        let when = started.formatted(date: .complete, time: .shortened)
        var md = "# \(title)\n\n<!-- verbatim app=\(bundleID) service=\(service ?? "") started=\(Int(started.timeIntervalSince1970))\(length.map { " length=\(Int($0))" } ?? "")\(location.flatMap(MeetingFile.encode).map { " location=\($0)" } ?? "") -->\n\n\(when)\n\n"
        md += "## Recap\n\n" + (recapText ?? "_Written when the call ends._") + "\n\n"
        md += "## Transcript\n\n"
        md += paragraphs.map { "**\(stamp($0.at)) \($0.label):** \($0.text)" }.joined(separator: "\n\n")
        md += "\n"
        try? md.write(to: file, atomically: true, encoding: .utf8)
    }
}
