import Foundation
#if os(macOS)
import AppKit
#endif
import Observation
import os
import UniformTypeIdentifiers

/// A recording dropped on Meetings, or picked with Transcribe a Recording…, made into a meeting the same way
/// a call is: transcript in pieces, voices told apart, Claude's review, recap. One file at a time.
@Observable
final class MeetingImport {
    static let shared = MeetingImport()
    static let types: [UTType] = [.audio, .movie, .audiovisualContent]

    /// The notes being written now, and how far along.
    private(set) var file: URL?
    private(set) var status = ""
    var lastError: String?
    @ObservationIgnored private(set) var lastFile: URL?
    /// What Improve changed, shown on the note it made until closed.
    var improved: (url: URL, before: String, after: String)?

    @ObservationIgnored private var queue: [URL] = []
    @ObservationIgnored private(set) var running = false
    @ObservationIgnored private var job: Task<Void, Never>?
    private let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    private init() {}

    #if os(macOS)
    func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.types
        panel.allowsMultipleSelection = true
        panel.message = "Pick a recording of a meeting, a voice memo or a video. \(AppInfo.name) writes the transcript and a recap."
        panel.prompt = "Transcribe"
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }
    #endif

    func add(_ urls: [URL]) {
        let usable = urls.filter { url in Self.types.contains { UTType(filenameExtension: url.pathExtension)?.conforms(to: $0) == true } }
        lastError = usable.isEmpty && !urls.isEmpty ? "That isn't an audio or video file." : nil
        queue += usable
        guard !running else { return }
        running = true
        job = Task {
            while !queue.isEmpty { await run(queue.removeFirst()) }
            running = false
        }
    }

    /// Without Parakeet the pieces go to Groq, which takes 10 requests a minute on the free plan from 14 Dec 2026
    /// (20 before). A call sends one every 25 s; a recording would send them back to back, so they're spaced:
    /// 7 s a piece keeps under 9 a minute, with room for the odd piece Whisper is asked twice. The paid services
    /// have no such limit.
    private static var groqPaced: Bool {
        LocalModels.shared.state(.parakeet) != .ready && SpeechService.cloud?.service == .groq && !Prefs.localOnly
    }
    private static let groqPace: Duration = .seconds(7)

    func cancel() {
        queue = []
        job?.cancel()
    }

    private func run(_ url: URL) async {
        let name = url.deletingPathExtension().lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        status = "Opening"
        let samples: [Float]
        do {
            samples = try await Task.detached { try await AudioFile.load16k(url) }.value
        } catch {
            fail("Couldn't open “\(name)”: \(error.localizedDescription)")
            return
        }
        let rate = Clip.sampleRate
        guard Clip.speechSeconds(samples) >= 1 else { fail("Nothing is said in “\(name)”."); return }
        let seconds = Double(samples.count) / rate
        let started = await AudioFile.recordedAt(url)
        // Who was invited to what was on at the time, for putting names on the voices.
        let notes = MeetingNotes(title: name, bundleID: "", service: MeetingNotes.recordingService,
                                 started: started, people: MeetingCalendar.attendees(at: started), length: seconds)
        file = notes.file
        log.notice("transcribing a recording: \(Int(seconds)) s")

        let paced = Self.groqPaced
        let audio = CallAudio()
        for r in Self.pieces(samples) {
            let start = r.lowerBound
            if Task.isCancelled { break }
            status = "Transcribing, \(Int(Double(start) / Double(samples.count) * 100))%"
            let began = ContinuousClock.now
            let p = Array(samples[r])
            audio.append(p)
            await notes.transcribe(p, at: Double(start) / rate, them: true)
            if paced, !GroqLimits.speechResting { try? await Task.sleep(until: began + Self.groqPace) }
        }
        status = "Telling voices apart"
        if let f = audio.close() { await notes.tellVoicesApart(f) }
        audio.delete()
        // One voice all the way through: still give it a label Claude can put a name on.
        notes.nameUnlabelled("Person 1")
        status = "Writing the recap"
        let ok = await notes.finish()
        await LocalSpeech.shared.listen(for: [])
        log.notice("recording transcribed, recap written: \(ok)")
        file = nil
        status = ""
        lastFile = notes.file
        #if os(macOS)
        DictationController.shared.showMeeting(.saved(notes.file))
        #endif
    }

    /// The recording in pieces of about 25 s, cut at a pause as during a call. Cutting every 25 s on the dot
    /// split words in two, and lost a short last piece (under 0.8 s of talk is skipped), so the end goes with
    /// the piece before it.
    static func pieces(_ samples: [Float]) -> [Range<Int>] {
        let rate = Int(Clip.sampleRate)
        var out: [Range<Int>] = []
        var from = 0
        while from < samples.count {
            let left = samples.count - from
            if left <= 35 * rate { out.append(from..<samples.count); break }
            let window = Array(samples[from..<(from + 30 * rate)])
            // A pause between 18 and 30 s in; with none (fast talkers), the quietest moment there, between words.
            let cut = Clip.pause(in: window, lookback: 12 * rate).flatMap { $0 > 15 * rate ? $0 : nil }
                ?? quietest(window, after: 18 * rate)
            out.append(from..<(from + cut))
            from += cut
        }
        return out
    }

    /// The middle of the quietest 0.2 s after `start`, as an index into `samples`.
    private static func quietest(_ samples: [Float], after start: Int) -> Int {
        let frame = Int(Clip.sampleRate * 0.02), span = 10
        let energy = stride(from: start, to: samples.count - frame, by: frame).map { i in
            samples[i..<(i + frame)].reduce(Float(0)) { $0 + $1 * $1 }
        }
        guard energy.count > span else { return samples.count }
        var sum = energy[0..<span].reduce(0, +), best = sum, at = 0
        for i in span..<energy.count {
            sum += energy[i] - energy[i - span]
            if sum < best { best = sum; at = i - span + 1 }
        }
        return start + (at + span / 2) * frame
    }

    // MARK: Improve

    /// Asks for a better recording of a meeting already in the notes (the call's video from Zoom, say) and
    /// makes its notes again from it.
    #if os(macOS)
    func pickImprove(_ meeting: MeetingFile) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.types
        panel.message = "Pick a recording of “\(meeting.title)”, like the call's video. \(AppInfo.name) transcribes it again and keeps the names."
        panel.prompt = "Improve"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        improve(meeting, with: url)
    }
    #endif

    /// Makes a meeting's notes again. With a recording: transcribed from scratch, voices told apart, the old
    /// note's names offered to Claude, and the times lined up with the old note's. Without one: the names and
    /// the recap done again on the transcript as it is. The note as it was goes to the Trash first.
    /// `people`: how many talked, you included, when you said so: the voices are told apart into that many.
    /// `instruction`: only the recap is written again, the way you asked ("shorter", "in English"); the names
    /// and the transcript stay as they are.
    func improve(_ meeting: MeetingFile, with recording: URL?, people: Int? = nil, instruction: String? = nil) {
        guard !running else { lastError = "Wait for the recording being transcribed now to finish."; return }
        running = true
        job = Task {
            await redo(meeting, from: recording, people: people, instruction: instruction)
            running = false
        }
    }

    private func redo(_ m: MeetingFile, from recording: URL?, people: Int? = nil, instruction: String? = nil) async {
        let old = Self.transcript(of: m.text)
        guard recording != nil || !old.isEmpty else { fail("This meeting has no transcript to work from."); return }
        guard keepCopy(of: m) else { fail("Couldn't put a copy of the note in the Trash, so it was left as it was."); return }
        file = m.url
        status = "Opening"
        var samples: [Float] = []
        if let recording {
            let scoped = recording.startAccessingSecurityScopedResource()
            defer { if scoped { recording.stopAccessingSecurityScopedResource() } }
            do {
                samples = try await Task.detached { try await AudioFile.load16k(recording) }.value
            } catch {
                fail("Couldn't open “\(recording.lastPathComponent)”: \(error.localizedDescription)")
                return
            }
            guard Clip.speechSeconds(samples) >= 1 else { fail("Nothing is said in “\(recording.lastPathComponent)”."); return }
        }
        let rate = Clip.sampleRate
        let names = old.map(\.speaker).reduce(into: [String]()) { out, s in
            if s != "You", s != "Them", !SpeakerColors.unnamed(s), !s.hasSuffix("?"), !out.contains(s) { out.append(s) }
        }
        // A call's header has no length (older notes): its last line says about how long it was. Not the file's
        // time, which any edit moves.
        let length = max(m.seconds ?? old.last.map { $0.at + 10 } ?? 0, Double(samples.count) / rate)
        // Nothing is written until the new note is ready (`hold`), and it keeps the old note's file name.
        let notes = MeetingNotes(title: m.title, bundleID: m.bundleID ?? "", service: m.service, started: m.started,
                                 people: names, length: length > 0 ? length : nil, location: m.location,
                                 via: m.via, replacing: m.url, hold: true)
        notes.speakers = people
        notes.typed = m.typed
        if let instruction, recording == nil {
            notes.instruction = instruction
            notes.recapOnly = true
        }
        if samples.isEmpty {
            notes.load(old, colors: m.colors)
        } else {
            log.notice("improving a meeting from a recording: \(samples.count / Int(rate)) s, \(names.count) names kept")
            let paced = Self.groqPaced
            let audio = CallAudio()
            for r in Self.pieces(samples) {
                let start = r.lowerBound
                if Task.isCancelled { break }
                status = "Transcribing again, \(Int(Double(start) / Double(samples.count) * 100))%"
                let began = ContinuousClock.now
                let p = Array(samples[r])
                audio.append(p)
                await notes.transcribe(p, at: Double(start) / rate, them: true)
                if paced, !GroqLimits.speechResting { try? await Task.sleep(until: began + Self.groqPace) }
            }
            status = "Telling voices apart"
            if let f = audio.close() { await notes.tellVoicesApart(f) }
            audio.delete()
            notes.nameUnlabelled("Person 1")
            let offset = Self.offset(of: notes.lines, against: old)
            log.notice("recording lined up with the old note: \(Int(offset)) s")
            notes.shift(by: offset)
        }
        status = "Writing the recap"
        let ok = await notes.finish()
        await LocalSpeech.shared.listen(for: [])
        // A note renamed by hand gets a new file from the title and time: the old one is in the Trash already.
        if notes.file.standardizedFileURL != m.url.standardizedFileURL { try? FileManager.default.removeItem(at: m.url) }
        log.notice("meeting improved, recap written: \(ok)")
        let new = (try? String(contentsOf: notes.file, encoding: .utf8)).map(Self.transcript(of:)) ?? []
        // Only the recap changed: the transcript's numbers would read the same before and after.
        if !notes.recapOnly { improved = (notes.file, Self.describe(old), Self.describe(new)) }
        file = nil
        status = ""
        lastFile = notes.file
        #if os(macOS)
        DictationController.shared.showMeeting(.saved(notes.file))
        #endif
    }

    /// A copy of the note in the Trash, "… (before Improve)", so nothing is lost if the new one is worse.
    private func keepCopy(of m: MeetingFile) -> Bool {
        #if os(iOS)
        // No Trash on the iPhone: the copy goes in the app's own folder instead.
        do {
            let dir = URL.applicationSupportDirectory.appending(path: "Before Improve")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appending(path: m.url.deletingPathExtension().lastPathComponent + " (before Improve).md")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: m.url, to: copy)
            return true
        } catch {
            log.error("couldn't keep a copy of the note: \(error.localizedDescription, privacy: .public)")
            return false
        }
        #else
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let copy = dir.appending(path: m.url.deletingPathExtension().lastPathComponent + " (before Improve).md")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: m.url, to: copy)
            try FileManager.default.trashItem(at: copy, resultingItemURL: nil)
            try? FileManager.default.removeItem(at: dir)
            return true
        } catch {
            log.error("couldn't trash a copy of the note: \(error.localizedDescription, privacy: .public)")
            return false
        }
        #endif
    }

    /// "4 voices, 2 without a name, 312 lines": to see what Improve changed.
    static func describe(_ lines: [(at: Double, speaker: String, text: String)]) -> String {
        guard !lines.isEmpty else { return "no transcript" }
        let voices = Set(lines.map(\.speaker).filter { $0 != "You" })
        let unnamed = voices.filter { $0 == "Them" || $0.hasPrefix("Person ") }.count
        var out = voices.count == 1 ? "1 voice" : "\(voices.count) voices"
        if voices.count > 0 {
            out += unnamed == 0 ? (voices.count == 1 ? ", named" : ", all named")
                : unnamed == voices.count ? (unnamed == 1 ? ", no name" : ", none named") : ", \(unnamed) without a name"
        }
        let words = lines.reduce(0) { $0 + $1.text.split(separator: " ").count }
        return out + " · \(lines.count) lines · \(Format.number(words)) words"
    }

    /// The transcript lines of a note: "**12:34 Name:** text".
    static func transcript(of text: String) -> [(at: Double, speaker: String, text: String)] {
        let pattern = /^\*\*(\d+(?::\d+){1,2}) ([^*]+?):\*\* (.*)$/
        return text.split(separator: "\n").compactMap { line in
            guard let m = try? pattern.wholeMatch(in: String(line)) else { return nil }
            let at = m.1.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            return (at, String(m.2), String(m.3))
        }
    }

    /// How many seconds into the old note the recording began. Each new sentence that reads like an old
    /// paragraph says the offset is between that paragraph's start and the next one's; the offset most
    /// sentences agree on wins. 0 when too little matches.
    static func offset(of new: [MeetingNotes.Line], against old: [(at: Double, speaker: String, text: String)]) -> Double {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: .alphanumerics.inverted).filter { $0.count > 3 })
        }
        let olds = old.map { words($0.text) }
        var ranges: [ClosedRange<Double>] = []
        for line in new {
            let w = words(line.text)
            guard w.count >= 5 else { continue }
            var best = (score: 0.0, i: -1)
            for (i, o) in olds.enumerated() {
                let score = Double(w.intersection(o).count) / Double(w.count)
                if score > best.score { best = (score, i) }
            }
            guard best.score >= 0.6 else { continue }
            let from = old[best.i].at - line.at
            let to = (best.i + 1 < old.count ? old[best.i + 1].at : old[best.i].at + 60) - line.at
            ranges.append(from...max(from, to))
        }
        guard ranges.count >= 3,
              let lo = ranges.map(\.lowerBound).min(), let hi = ranges.map(\.upperBound).max() else { return 0 }
        var bestCount = 0, bestStart = 0.0, bestEnd = 0.0
        var t = lo
        while t <= hi {
            let c = ranges.filter { $0.contains(t) }.count
            if c > bestCount { bestCount = c; bestStart = t; bestEnd = t }
            else if c == bestCount && bestEnd == t - 1 { bestEnd = t }
            t += 1
        }
        return bestCount >= 3 ? ((bestStart + bestEnd) / 2).rounded() : 0
    }

    private func fail(_ message: String) {
        log.error("\(message, privacy: .public)")
        lastError = message
        file = nil
        status = ""
    }
}

extension MeetingFile {
    /// How long the meeting was, from the note's header.
    var seconds: Double? {
        let header = text.prefix(600)
        guard let r = header.range(of: #"length=(\d+)"#, options: .regularExpression) else { return nil }
        return Double(header[r].dropFirst("length=".count))
    }
}
