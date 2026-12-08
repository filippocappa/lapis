import AVFoundation
import NaturalLanguage
import Observation
import Speech
import os

/// What's being said, word by word as it's said, a block for each person: Apple's on-device speech for the
/// words and FluidAudio's live voices for who says them, both fed the same audio as the recording. Only for
/// the screen; the note's transcript still comes from the pieces, and its voices from the whole recording.
/// With the meeting language on Automatic it listens for Italian and English at once and keeps, for each
/// turn, the one that heard it more surely. A language whose speech model isn't on the device yet is fetched
/// for next time, and the screen shows the pieces' lines instead.
@MainActor @Observable
final class LiveCaptions {
    struct Block: Equatable {
        /// The voice, numbered from 1 in the order they first spoke; nil until voices are told apart.
        let voice: Int?
        let text: String
        /// Still being said: its last words may change.
        let live: Bool
        /// When it started, in seconds from the start of the recording.
        var at: Double = 0
    }

    /// The newest turns, oldest first (the last 30).
    private(set) var blocks: [Block] = []
    /// Whether it's running, so the screen knows to show it rather than the pieces.
    private(set) var on = false

    /// A word heard, with when it was said, in seconds from the start of the recording.
    private struct Word {
        var text: String
        let start: Double
        let end: Double
        let confidence: Double
        let language: String
    }

    /// The listener's name on the recording, so two captions (the Mac's mic and the call) don't clash.
    @ObservationIgnored private let name: String
    @ObservationIgnored private weak var source: LiveSource?
    /// The languages it's listening for, "it" and/or "en".
    @ObservationIgnored private(set) var languages: [String] = []
    /// Checked once against the first piece's transcript.
    @ObservationIgnored private var checked = false
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var feeder: Feeder?
    @ObservationIgnored private var readers: [Task<Void, Never>] = []
    @ObservationIgnored private var voices: LiveVoices?
    /// Whether anything shows the words. When nothing does (the Mac's window closed or covered, the panel
    /// hidden) Apple's speech model rests, since the words are only for the screen; the voices go on, the note
    /// needs them (`talkers`, `voice(from:to:)`). The iPhone shows them on the Live Activity: always on there.
    @ObservationIgnored private var shown: Bool
    /// Between start and stop.
    @ObservationIgnored private var running = false
    /// The languages asked for, to start the words again when they show.
    @ObservationIgnored private var wanted: [String] = []
    /// Bumped each time the words start or stop, so a start still loading knows it's been overtaken.
    @ObservationIgnored private var round = 0
    /// How many voices talked for 8 s or more, counted when it stopped: at least that many for the note.
    @ObservationIgnored private(set) var talkers: Int?
    @ObservationIgnored private var words: [Word] = []
    @ObservationIgnored private var volatile: [String: [Word]] = [:]
    /// Voice slots from the model onto the numbers shown, in the order they first spoke.
    @ObservationIgnored private var numbers: [Int8: Int] = [:]
    /// The language each voice spoke last, in a finished turn.
    @ObservationIgnored private var spoken: [Int8: String] = [:]
    @ObservationIgnored private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")
    /// Called with the newest finished words, for the Live Activity.
    @ObservationIgnored var onDone: ((String) -> Void)?

    init(name: String = "captions", shown: Bool = true) {
        self.name = name
        self.shown = shown
    }

    /// What to listen for: both languages on Automatic (the one the last room spoke first), else the one set.
    static func languages(_ setting: String) -> [String] {
        guard setting == "auto" else { return [setting] }
        let last = UserDefaults.standard.string(forKey: lastKey) ?? Prefs.offlineLanguage
        return last == "en" ? ["en", "it"] : ["it", "en"]
    }

    /// Starts listening to `source` in `languages`, for those whose speech model is on the device, and telling
    /// the voices apart when `voices` is on. Returns whether the words started, or will once they show.
    @discardableResult
    func start(_ source: LiveSource, languages wanted: [String], voices: Bool = true) async -> Bool {
        self.source = source
        self.wanted = wanted
        running = true
        if voices { startVoices(source) }
        guard shown else {
            stopWords()
            on = true
            return true
        }
        return await startWords()
    }

    /// Whether the words are on screen now: they start when they show, and stop when they don't.
    func show(_ yes: Bool) {
        guard yes != shown else { return }
        shown = yes
        guard running else { return }
        if yes {
            Task { await startWords() }
        } else {
            stopWords()
            // What was said before doesn't come back on: the line starts again at "Listening…".
            words = []
            blocks = []
            pending?.cancel()
            pending = nil
        }
    }

    @discardableResult
    private func startWords() async -> Bool {
        stopWords()
        guard let source else { return false }
        let wanted = self.wanted
        let round = self.round
        var transcribers: [(String, SpeechTranscriber)] = []
        for language in wanted {
            let locale = Locale(identifier: language == "it" ? "it-IT" : language == "en" ? "en-US" : language)
            guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { continue }
            let preset = SpeechTranscriber.Preset.progressiveTranscription
            let transcriber = SpeechTranscriber(locale: supported,
                                                transcriptionOptions: preset.transcriptionOptions,
                                                reportingOptions: preset.reportingOptions,
                                                attributeOptions: preset.attributeOptions.union([.audioTimeRange, .transcriptionConfidence]))
            let status = await AssetInventory.status(forModules: [transcriber])
            guard status == .installed else {
                log.notice("live captions: \(supported.identifier, privacy: .public) model not here (\(String(describing: status), privacy: .public)), fetching it")
                AppleTranscriber.prepare(language)
                continue
            }
            transcribers.append((language, transcriber))
        }
        guard !transcribers.isEmpty,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: transcribers.map(\.1)),
              let feeder = Feeder(to: format)
        else {
            if round == self.round { on = false }
            return false
        }
        let analyzer = SpeechAnalyzer(modules: transcribers.map(\.1))
        do {
            try await analyzer.start(inputSequence: feeder.stream)
        } catch {
            log.error("live captions didn't start: \(error.localizedDescription, privacy: .public)")
            if round == self.round { on = false }
            return false
        }
        // Hidden, stopped or started again while it loaded.
        guard round == self.round else {
            feeder.finish()
            await analyzer.cancelAndFinishNow()
            return false
        }
        self.analyzer = analyzer
        self.feeder = feeder
        languages = transcribers.map(\.0)
        on = true
        for (language, transcriber) in transcribers {
            readers.append(Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        guard let self else { return }
                        self.take(result, language: language, origin: feeder.origin)
                    }
                } catch {
                    self?.log.error("live captions stopped: \(error.localizedDescription, privacy: .public)")
                }
            })
        }
        source.listen(name) { buffer, position in feeder.push(buffer, at: position) }
        log.notice("live captions on, \(self.languages.joined(separator: "+"), privacy: .public), \(format, privacy: .public)")
        return true
    }

    /// Tells the voices apart as they speak. The model takes a while to load (and is fetched the first time,
    /// 100 MB): until then the captions run without it, and it catches up on what it missed.
    private func startVoices(_ source: LiveSource) {
        guard self.voices == nil else { return }
        let voices = LiveVoices { [weak self] in self?.rebuildSoon() }
        self.voices = voices
        source.listen(name + ".voices", voices.listener)
    }

    private func take(_ result: SpeechTranscriber.Result, language: String, origin: Double) {
        var heard: [Word] = []
        for run in result.text.runs {
            let piece = String(result.text[run.range].characters)
            if let range = run.audioTimeRange, range.duration.seconds > 0 || heard.isEmpty {
                heard.append(Word(text: piece, start: range.start.seconds + origin, end: range.end.seconds + origin,
                                  confidence: run.transcriptionConfidence ?? 0.5, language: language))
            } else if !heard.isEmpty {
                heard[heard.count - 1].text += piece
            }
        }
        if result.isFinal {
            #if DEBUG
            log.notice("caption final \(language, privacy: .public): \(String(result.text.characters), privacy: .public)")
            #endif
            words += heard
            if words.count > 3000 { words.removeFirst(words.count - 2000) }
            volatile[language] = []
        } else {
            volatile[language] = heard
        }
        // A rough result comes several times a second: the turns are worked out again at most 5 times a second.
        if result.isFinal { rebuild() } else { rebuildSoon() }
        if result.isFinal, let last = blocks.last(where: { !$0.text.isEmpty }) {
            onDone?(String(last.text.suffix(140)))
        }
    }

    /// Splits the words heard into turns, one for each voice, and for each turn keeps the language that heard
    /// it more surely.
    @ObservationIgnored private var pending: Task<Void, Never>?

    /// `rebuild` in a moment, once for everything that came in meanwhile. Each one goes through all the words
    /// heard, on the main thread, so in a long meeting doing it for every bit made the page stutter.
    private func rebuildSoon() {
        guard shown, pending == nil else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.rebuild()
        }
    }

    private func rebuild() {
        pending?.cancel()
        pending = nil
        var all = (words + volatile.values.joined()).sorted { $0.start < $1.start }
        guard let first = all.first else { return }
        var starts = turns(from: first.start, words: all)
        // Only the newest turns are shown.
        if starts.count > 40 {
            starts.removeFirst(starts.count - 40)
            let from = starts[0].start
            all.removeAll { ($0.start + $0.end) / 2 < from }
            starts[0].start = -.infinity
        }
        snap(&starts, to: all)
        // Each turn's words, for each language.
        var heard = Array(repeating: [String: [Word]](), count: starts.count)
        var live = Set<Int>()
        let unsure = Set(volatile.values.joined().map(\.start))
        var t = 0
        for word in all {
            let middle = (word.start + word.end) / 2
            while t + 1 < starts.count, starts[t + 1].start <= middle { t += 1 }
            heard[t][word.language, default: []].append(word)
            if unsure.contains(word.start) { live.insert(t) }
        }
        var built: [Block] = []
        var lastWord: Word?
        for (i, turn) in starts.enumerated() {
            var best = heard[i].max { a, b in
                Self.sureness(a.value) < Self.sureness(b.value)
            }
            // While a turn is still being said the words are rough and both languages sound sure: keep the one
            // this voice spoke last, unless the other is clearly surer.
            if let slot = turn.voice, let spoke = spoken[slot] {
                if live.contains(i), let usual = heard[i].first(where: { $0.key == spoke }), let b = best,
                   Self.sureness(b.value) - Self.sureness(usual.value) < 0.1 {
                    best = usual
                } else if !live.contains(i), let b = best {
                    spoken[slot] = b.key
                }
            } else if let slot = turn.voice, !live.contains(i), let b = best {
                spoken[slot] = b.key
            }
            guard let best else { continue }
            let picked = Self.mixed(heard[i], usual: best.key, after: lastWord)
            if let word = picked.last { lastWord = word }
            let text = String(Self.joined(picked).drop { $0.isPunctuation || $0.isWhitespace })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            var voice: Int?
            if let slot = turn.voice {
                if numbers[slot] == nil { numbers[slot] = numbers.count + 1 }
                voice = numbers[slot]
            }
            if let last = built.last, last.voice == voice, voice != nil {
                built[built.count - 1] = Block(voice: voice, text: last.text + " " + text, live: last.live || live.contains(i), at: last.at)
            } else {
                built.append(Block(voice: voice, text: text, live: live.contains(i), at: best.value.first?.start ?? 0))
            }
        }
        built = Array(built.suffix(30))
        if built != blocks { blocks = built }
    }

    /// The voices are told apart a beat late and a little loosely: moves each change of voice to the nearest
    /// pause or full stop, so "…as Luca said. The peak" doesn't leave "The" with the voice before.
    private func snap(_ starts: inout [(start: Double, voice: Int8?)], to words: [Word]) {
        let languages = Dictionary(grouping: words, by: \.language).values
        for k in starts.indices.dropFirst() where starts[k].voice != nil && starts[k].start.isFinite {
            let t = starts[k].start
            var best: (score: Double, at: Double)?
            for list in languages {
                // The words are in order: only those around t, not the whole meeting for every turn (a word is
                // never 10 s long, so one ending after t - 1.4 starts after t - 11.4).
                var lo = 0, hi = list.count
                while lo < hi { let mid = (lo + hi) / 2; if list[mid].start <= t - 11.4 { lo = mid + 1 } else { hi = mid } }
                var stop = lo
                while stop < list.count, list[stop].start < t + 0.8 { stop += 1 }
                guard stop - lo >= 1 else { continue }
                let near = list[lo..<min(stop + 1, list.count)]
                for (a, b) in zip(near, near.dropFirst()) where a.end > t - 1.4 && a.end < t + 0.8 {
                    // A pause only if no language heard anything there: English hears nothing of an Italian
                    // "No Tom", and its gap put the cut after those words, in the turn before.
                    let next = Self.firstStart(in: words, after: a.end, before: b.start)
                    let at = (a.end + next) / 2
                    let stop = a.text.trimmingCharacters(in: .whitespaces).last.map { ".?!".contains($0) } ?? false
                    let score = max(0, next - a.end) + (stop ? 0.5 : 0) - abs(at - t) * 0.2
                    if score > 0.15, score > best?.score ?? 0 { best = (score, at) }
                }
            }
            let low = starts[k - 1].start, high = k + 1 < starts.count ? starts[k + 1].start : .infinity
            if let best, best.at > low, best.at < high { starts[k].start = best.at }
        }
    }

    /// Where the first word of any language heard after `time` starts, `limit` if none starts before it; `time`
    /// itself if a word is still being said then. `words` are in order of start.
    private static func firstStart(in words: [Word], after time: Double, before limit: Double) -> Double {
        var lo = 0, hi = words.count
        while lo < hi { let mid = (lo + hi) / 2; if words[mid].start < time - 10 { lo = mid + 1 } else { hi = mid } }
        var first = limit
        for word in words[lo...] {
            if word.start >= limit { break }
            if word.start < time - 0.05, word.end > time + 0.05 { return time }
            if word.start >= time - 0.05 { first = min(first, max(word.start, time)) }
        }
        return first
    }

    /// A turn's words, a stretch between pauses at a time, each stretch in the language that heard it more surely.
    /// One language for the whole turn turned the start of every reply in the other language into nonsense when
    /// the live voices hadn't yet told the two people apart ("Lauencleer è Elena" for "Loud and clear, Elena").
    private static func mixed(_ heard: [String: [Word]], usual: String, after previous: Word? = nil) -> [Word] {
        // Stretches end at a pause or where either language heard a sentence end: Apple's words run into each
        // other with no gap, even from one person to the next. A pause is a gap in every language's words at once.
        let all = heard.values.joined().sorted { $0.start < $1.start }
        var cuts: [(at: Double, language: String?)] = []
        var end = -Double.infinity
        for word in all {
            if end > -.infinity, word.start - end >= 0.25 { cuts.append(((end + word.start) / 2, nil)) }
            end = max(end, word.end)
            if let last = word.text.trimmingCharacters(in: .whitespaces).last, ".?!".contains(last) { cuts.append((word.end, word.language)) }
        }
        // The two languages place the same sentence end up to half a second apart, so each keeps its own: with one
        // cut for both, the first word after it in the earlier language ("Hi everyone") stayed with the sentence before.
        var bounds: [[String: Double]] = []
        var cluster: [(at: Double, language: String?)] = []
        func close() {
            guard let latest = cluster.map(\.at).max() else { return }
            var at = Dictionary(uniqueKeysWithValues: heard.keys.map { ($0, cluster.first { $0.language == nil }?.at ?? latest) })
            if !cluster.contains(where: { $0.language == nil }) {
                for cut in cluster { if let language = cut.language { at[language] = cut.at } }
            }
            bounds.append(at)
            cluster = []
        }
        for cut in cuts.sorted(by: { $0.at < $1.at }) {
            // Two sentence ends in one language are two cuts, however close ("store. Got it.").
            if let first = cluster.first, cut.at - first.at >= 0.6 || (cut.language != nil && cluster.contains { $0.language == cut.language }) { close() }
            cluster.append(cut)
        }
        close()
        func plain(_ w: Word) -> String { w.text.lowercased().filter { $0.isLetter || $0.isNumber } }
        var out: [Word] = []
        var from: [String: Double] = [:]
        for to in bounds + [[:]] {
            // By where a word starts: by its middle, a sentence's last word heard a little later in the other
            // language fell into the next stretch and came out twice ("everyone. everyone.").
            var stretch: [String: [Word]] = [:]
            for (language, words) in heard {
                let lo = from[language] ?? -.infinity, hi = to[language] ?? .infinity
                stretch[language] = words.filter { $0.start >= lo && $0.start < hi }
            }
            var pick = stretch[usual] ?? []
            let usualSure = sureness(pick)
            for (language, words) in stretch where language != usual && !words.isEmpty && sureness(words) > usualSure + 0.05 {
                pick = words
            }
            // A word both languages heard either side of the cut ("now? now.") once.
            // Also across turns: the other language can hear a turn's last word ending after the cut.
            if let last = out.last ?? previous, let first = pick.first, plain(first) == plain(last), first.start - last.end < 1 { pick.removeFirst() }
            out += pick
            from = to
        }
        return out
    }

    /// Words back into text, with a space where two languages' words meet.
    private static func joined(_ words: [Word]) -> String {
        var text = ""
        for (i, word) in words.enumerated() {
            if i > 0, word.language != words[i - 1].language, !(text.last?.isWhitespace ?? true), !(word.text.first?.isWhitespace ?? true) {
                text += " "
            }
            text += word.text
        }
        return text
    }

    /// How surely a language heard a stretch: its words' average confidence, a little more for more words.
    private static func sureness(_ words: [Word]) -> Double {
        guard !words.isEmpty else { return 0 }
        return words.map(\.confidence).reduce(0, +) / Double(words.count) + Double(min(words.count, 10)) * 0.005
    }

    /// Where each turn starts and whose it is. With the live voices: a turn wherever the voice changes, short
    /// blips folded into the turn around them. Before them (they load a few seconds in): a turn at every pause
    /// of a second or more, nobody's.
    private func turns(from start: Double, words: [Word]) -> [(start: Double, voice: Int8?)] {
        let timeline = voices?.frames(from: start)
        let voiced = timeline?.voices.isEmpty == false ? timeline : nil
        let cutoff = voiced?.start ?? .infinity
        var turns: [(start: Double, voice: Int8?)] = [(-.infinity, nil)]
        var end = -Double.infinity
        for word in words where word.start < cutoff - 0.3 {
            if end > -.infinity, word.start - end >= 1 { turns.append(((end + word.start) / 2, nil)) }
            end = max(end, word.end)
        }
        guard let voiced else { return turns }
        let early = end > -.infinity
        // Runs of the same voice, silence counting as whoever spoke before it.
        var runs: [(start: Int, voice: Int8, length: Int, afterPause: Bool)] = []
        var quiet = 0
        for (i, v) in voiced.voices.enumerated() {
            if v < 0 || runs.last?.voice == v {
                if !runs.isEmpty { runs[runs.count - 1].length += 1 }
            } else {
                runs.append((i, v, 1, quiet >= 2))
            }
            quiet = v < 0 ? quiet + 1 : 0
        }
        // Under half a second is a blip (a laugh, a "yes"), not a turn. Nor is under a second straight on from
        // someone else, with no pause: while it doesn't know a voice yet the model flips it between two others
        // every half second ("That's / great. / What about / retention", four blocks for one sentence).
        var kept: [(start: Int, voice: Int8, length: Int, afterPause: Bool)] = []
        for run in runs {
            if run.length < 6 || (run.length < 12 && !run.afterPause), var last = kept.popLast() {
                last.length += run.length
                kept.append(last)
            } else if let last = kept.last, last.voice == run.voice {
                kept[kept.count - 1].length += run.length
            } else {
                kept.append(run)
            }
        }
        if !early { turns = [] }
        for (i, run) in kept.enumerated() {
            // Words just before the first voice heard go with it.
            // The model hears a new voice about half a second after it starts.
            let at = i == 0 && !early ? -.infinity : voiced.start + Double(run.start) * LiveVoices.frame - 0.4
            turns.append((at, run.voice))
        }
        return turns.isEmpty ? [(-.infinity, nil)] : turns
    }

    /// The voice that talked most between two moments (seconds from the start of the recording), numbered as on
    /// screen: the note's lines get it while the notes are being taken, so they don't all run together as "Them".
    func voice(from: Double, to: Double) -> Int? {
        guard let voices else { return nil }
        // The model hears a voice about 0.4 s after it's said.
        let lag = 0.4
        let timeline = voices.frames(from: from + lag)
        var frames: [Int8: Int] = [:]
        for (i, v) in timeline.voices.enumerated() {
            if timeline.start + Double(i) * LiveVoices.frame > to + lag { break }
            if v >= 0 { frames[v, default: 0] += 1 }
        }
        guard let slot = frames.max(by: { $0.value < $1.value })?.key else { return nil }
        if numbers[slot] == nil { numbers[slot] = numbers.count + 1 }
        return numbers[slot]
    }

    /// The meeting's first lines, from the pieces: if they're in a language it isn't listening for, listen for
    /// that one instead. The device's own language is only a guess at what's spoken in the room.
    func check(_ text: String) {
        guard !checked, text.count > 40, let source else { return }
        checked = true
        let found: String? = switch NLLanguageRecognizer.dominantLanguage(for: text) {
        case .italian: "it"
        case .english: "en"
        default: nil
        }
        guard let found else { return }
        // Next time, start with the language the room spoke last.
        UserDefaults.standard.set(found, forKey: Self.lastKey)
        // Not showing, so not listening: what it would listen for.
        guard !(analyzer == nil ? wanted : languages).contains(found) else { return }
        log.notice("live captions: the room speaks \(found, privacy: .public), switching")
        Task { await start(source, languages: [found], voices: voices != nil) }
    }

    private static let lastKey = "roomLanguage"

    /// Ready for a new meeting.
    func reset() {
        stop()
        blocks = []
        words = []
        numbers = [:]
        spoken = [:]
        checked = false
        talkers = nil
    }

    func stop() {
        #if DEBUG
        for block in blocks {
            log.notice("live block \(block.voice.map { "voice \($0)" } ?? "nobody", privacy: .public): \(block.text, privacy: .public)")
        }
        #endif
        running = false
        stopWords()
        source?.listen(name + ".voices", nil)
        if let voices { talkers = voices.talkers(atLeast: 8) }
        voices?.stop()
        voices = nil
        on = false
    }

    /// Stops the speech model, keeping what it heard and the voices.
    private func stopWords() {
        round += 1
        feeder?.finish()
        feeder = nil
        for reader in readers { reader.cancel() }
        readers = []
        source?.listen(name, nil)
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        volatile = [:]
    }

    #if DEBUG
    /// Every word each language heard between two moments, with its time and confidence.
    func dump(from: Double, to: Double) -> String {
        words.filter { $0.start >= from && $0.start < to }.sorted { ($0.language, $0.start) < ($1.language, $1.start) }
            .map { String(format: "%@ %6.2f-%6.2f %.2f %@", $0.language, $0.start, $0.end, $0.confidence, $0.text) }
            .joined(separator: "\n") + "\n" + voiceRuns(from: from, to: to)
    }

    /// The live voices' raw runs in a span: start, slot, length (frames of 0.08 s).
    func voiceRuns(from: Double, to: Double) -> String {
        guard let t = voices?.frames(from: from) else { return "no voices" }
        var runs: [String] = []
        var i = 0
        while i < t.voices.count, t.start + Double(i) * LiveVoices.frame < to {
            var j = i
            while j < t.voices.count, t.voices[j] == t.voices[i] { j += 1 }
            runs.append(String(format: "%.2f:%d×%d", t.start + Double(i) * LiveVoices.frame, t.voices[i], j - i))
            i = j
        }
        return "voices " + runs.joined(separator: " ")
    }

    func demo(_ blocks: [Block]) {
        self.blocks = blocks
        on = true
    }
    #endif

    /// Turns the 16 kHz Float32 into what the speech model wants, on the audio thread, and notes where in the
    /// recording its first bit was, which is where the model's times start.
    private nonisolated final class Feeder: @unchecked Sendable {
        let stream: AsyncStream<AnalyzerInput>
        private let continuation: AsyncStream<AnalyzerInput>.Continuation
        private let converter: AVAudioConverter?
        private let format: AVAudioFormat
        private let lock = NSLock()
        private var first: Int?

        /// Seconds into the recording where the model's time 0 is.
        var origin: Double { lock.withLock { Double(first ?? 0) / Clip.sampleRate } }

        init?(to format: AVAudioFormat) {
            let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate, channels: 1, interleaved: false)!
            self.format = format
            if format == from {
                converter = nil
            } else {
                guard let c = AVAudioConverter(from: from, to: format) else { return nil }
                converter = c
            }
            (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        }

        func push(_ buffer: AVAudioPCMBuffer, at position: Int) {
            lock.withLock { if first == nil { first = position } }
            guard let converter else {
                continuation.yield(AnalyzerInput(buffer: buffer))
                return
            }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate + 32)
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, out.frameLength > 0 {
                continuation.yield(AnalyzerInput(buffer: out))
            } else {
                Logger(subsystem: "com.fcappa.Verbatim", category: "meetings").error("live captions: convert failed \(error?.localizedDescription ?? "empty", privacy: .public)")
            }
        }

        func finish() { continuation.finish() }
    }
}
