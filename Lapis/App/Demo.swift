#if DEBUG
import AppKit
import SwiftUI
import AVFoundation
import SwiftData
import ScreenCaptureKit

/// Debug-only helpers for screenshots: `-demoPhase listening` holds the pill in one state,
/// `-demoData YES` fills the library with sample dictations, `-openMain YES` opens the main window.
/// Audio from a file, handed to the live captions as if it came from a call.
nonisolated final class FileLiveSource: LiveSource, @unchecked Sendable {
    private let lock = NSLock()
    private var hearers: [String: Clip.Listener] = [:]
    func listen(_ name: String, _ listener: Clip.Listener?) { lock.withLock { hearers[name] = listener } }
    func send(_ samples: [Float], at position: Int) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        for hear in lock.withLock({ Array(hearers.values) }) { hear(buffer, position) }
    }
}

enum Demo {
    /// -testBotNotes: the notes side of the bot without a call. The audio goes in as if from the page, in 0.25 s
    /// pieces at -botSpeed times real time (4), and each line's speaker as Meet's captions would name them (0.8 s
    /// after they start talking, then every second while they do). Then Stop, and the note is printed.
    @MainActor
    static func testBotNotes(_ path: String) async {
        let d = UserDefaults.standard
        let audio = load16k(URL(fileURLWithPath: path))
        func lines(_ key: String) -> [String] {
            (d.string(forKey: key).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "")
                .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let spans = lines("botSpans").map { $0.split(separator: " ").compactMap { Double($0) } }
        let who = lines("botWho")
        var events: [(at: Double, name: String)] = []
        for (span, name) in zip(spans, who) where span.count == 2 {
            var t = span[0] + 0.8
            while t < span[1] + 0.5 { events.append((t, name)); t += 1 }
        }
        events.sort { $0.at < $1.at }
        print("audio: \(audio.count / 16000) s, \(events.count) caption updates from \(Set(who).count) people")
        // -botLink: another service's link, to see its notes (Zoom names voices from tiles, not captions).
        let link = d.string(forKey: "botLink") ?? "https://meet.google.com/abc-defg-hij"
        guard let url = URL(string: link), let bot = MeetingBot(link: url, name: "Lapis") else { print("the bot can't go to \(link)"); return }
        let c = MeetingController.shared
        c.testBotNotes(bot)
        guard c.isRecording, let file = c.lastFile else { print("notes didn't start"); return }
        let speed = d.double(forKey: "botSpeed") > 0 ? d.double(forKey: "botSpeed") : 4
        var i = 0
        while i < audio.count {
            let piece = Array(audio[i..<min(i + 4000, audio.count)])
            bot.audio.add(piece, at: i)
            i += piece.count
            let now = Double(i) / Clip.sampleRate
            while let e = events.first, e.at <= now { bot.onHeard?(e.name, e.at); events.removeFirst() }
            try? await Task.sleep(for: .seconds(0.25 / speed))
        }
        print("fed, stopping")
        await c.stop()?.value
        print("=== NOTE \(file.path)")
        print((try? String(contentsOf: file, encoding: .utf8)) ?? "(no note)")
    }

    /// -testBot: the bot alone, without notes. Prints each state and each person heard as it happens.
    @MainActor
    static func testBot(_ link: String) async {
        let d = UserDefaults.standard
        guard let url = URL(string: link) else { print("not a link: \(link)"); return }
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: ".")
        let out = d.string(forKey: "botOut").map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appending(path: "Lapis bot \(stamp)")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let bot = MeetingBot(link: url, name: d.string(forKey: "botName") ?? "Lapis", chatMessage: d.string(forKey: "botChat")) else {
            print("the bot goes to Google Meet, Zoom and Teams links: \(link)"); return
        }
        bot.debugFolder = out
        var heard: [(Double, String)] = []
        bot.onHeard = { name, at in
            heard.append((at, name))
            print(String(format: "%7.2f  %@", at, name))
        }
        bot.onState = { print("state: \($0)") }
        let seconds = d.double(forKey: "botSeconds")
        if seconds > 0 {
            Task {
                // Counted from when the bot is let in.
                while bot.joinedAt == nil, !bot.state.isOver { try? await Task.sleep(for: .seconds(1)) }
                try? await Task.sleep(for: .seconds(seconds))
                bot.leave()
            }
        }
        print("bot → \(url.absoluteString)\nwriting to \(out.path)")
        await bot.run(visible: d.bool(forKey: "botVisible"), headless: d.bool(forKey: "botHeadless"))
        let samples = bot.audio.samples(from: 0, to: bot.audio.sampleCount)
        try? WAV.encode(samples).write(to: out.appending(path: "bot.wav"))
        let tsv = heard.map { String(format: "%.2f\t%@", $0.0, $0.1) }.joined(separator: "\n")
        try? tsv.write(to: out.appending(path: "speakers.tsv"), atomically: true, encoding: .utf8)
        try? bot.people.sorted().joined(separator: "\n").write(to: out.appending(path: "people.txt"), atomically: true, encoding: .utf8)
        print(String(format: "done: %@\n%.1f s of audio (loudest %.3f), %d caption changes, people: %@",
                     String(describing: bot.state), Double(samples.count) / Clip.sampleRate, bot.audio.peakRMS,
                     heard.count, bot.people.sorted().joined(separator: ", ")))
        print(out.path)
    }

    @MainActor
    static func testBotAudio(_ page: String) async {
        let chrome = ChromeDevTools(profile: FileManager.default.temporaryDirectory.appending(path: "Lapis bot audio test"))
        let audio = BotAudio()
        var chunks = 0
        chrome.onEvent = { method, params in
            guard method == "Runtime.bindingCalled", let payload = params["payload"] as? String,
                  let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return }
            if json["t"] as? String == "log" { print("page:", json["m"] as? String ?? "") }
            if json["t"] as? String == "audio", let frame = json["frame"] as? Int, let b64 = json["data"] as? String,
               let samples = MeetingBot.samples(base64: b64) {
                chunks += 1
                audio.add(samples, at: frame)
            }
        }
        do {
            try await chrome.launch(visible: false, muted: true)
            guard let url = Bundle.main.url(forResource: "bot-common", withExtension: "js") else { print("no script"); return }
            try await chrome.prepare(script: try String(contentsOf: url, encoding: .utf8), binding: "__lapisBot")
            try await chrome.navigate(URL(fileURLWithPath: page))
            try await Task.sleep(for: .seconds(2))
            print("tracks seen:", try await chrome.evaluate("__vb.tracks()") ?? "?")
            _ = try await chrome.evaluate("__vb.startCapture()")
            try await Task.sleep(for: .seconds(8))
            print("tracks seen:", try await chrome.evaluate("__vb.tracks()") ?? "?")
        } catch { print("failed:", error.localizedDescription) }
        chrome.close()
        let s = audio.samples(from: 0, to: audio.sampleCount)
        // Zero crossings per second ≈ twice the tone's pitch.
        let tail = s.suffix(16_000)
        var crossings = 0
        for (a, b) in zip(tail, tail.dropFirst()) where (a < 0) != (b < 0) { crossings += 1 }
        print(String(format: "%d chunks, %.2f s of audio, loudest %.3f, about %d Hz in the last second",
                     chunks, Double(s.count) / Clip.sampleRate, audio.peakRMS, crossings / 2))
        try? WAV.encode(s).write(to: FileManager.default.temporaryDirectory.appending(path: "bot-audio-test.wav"))
    }

    @MainActor
    static func testMeeting(_ folder: URL) async {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["aiff", "wav", "m4a", "caf"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var all: [Float] = []
        var spans: [(start: Double, end: Double)] = []
        for f in files {
            let start = Double(all.count) / Clip.sampleRate
            all += load16k(f)
            spans.append((start, Double(all.count) / Clip.sampleRate))
            all += [Float](repeating: 0, count: 6_400)
        }
        print("audio: \(files.count) files, \(Int(Double(all.count) / Clip.sampleRate)) s")
        // -meetingNames "Ann Lee|Acme": stands in for the people Calendar would give.
        let people = (UserDefaults.standard.string(forKey: "meetingNames") ?? "").split(separator: "|").map(String.init)
        // -fakeZoom <tsv> -fakeZoomStart <epoch>: Zoom's active speaker from a log of "epoch<TAB>first tile<TAB>unmuted; names",
        // one line per change, with the audio starting at that epoch. The notes act as a Zoom call's.
        let zoomLog = UserDefaults.standard.string(forKey: "fakeZoom")
        let notes = MeetingNotes(title: UserDefaults.standard.string(forKey: "meetingTitle") ?? "Test meeting",
                                 bundleID: zoomLog == nil ? "" : "us.zoom.xos", service: nil, started: Date(), people: people)
        if let zoomLog, let text = try? String(contentsOfFile: zoomLog, encoding: .utf8) {
            let start = UserDefaults.standard.double(forKey: "fakeZoomStart")
            let rows = text.split(separator: "\n").compactMap { row -> (at: Double, name: String, unmuted: Bool)? in
                let f = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 2, let epoch = Double(f[0]) else { return nil }
                let on = f.count > 2 ? f[2].components(separatedBy: "; ").contains(f[1]) : true
                return (epoch - start, f[1], on)
            }
            let end = Double(all.count) / Clip.sampleRate
            var votes = 0
            for (i, r) in rows.enumerated() where r.unmuted {
                let until = i + 1 < rows.count ? rows[i + 1].at : end
                for t in stride(from: max(r.at, 0), to: min(until, end), by: 1) { notes.heard(r.name, at: t); votes += 1 }
            }
            print("zoom speaker log: \(rows.count) changes, \(votes) seconds with a name")
        }
        // -people N: how many talked, as Improve's "N people" says.
        if UserDefaults.standard.integer(forKey: "people") > 0 { notes.speakers = UserDefaults.standard.integer(forKey: "people") }
        // A real call has 25 s before the first piece for this to load; here it has none.
        if LocalModels.shared.state(.parakeet) == .ready { await LocalSpeech.shared.listen(for: notes.knownNames) }
        // -fakeCaptions "Ann|Bob|Ann…": who says each file, as Meet's captions would show it: their captions
        // move every second while they talk, 1.5 s behind.
        let captions = (UserDefaults.standard.string(forKey: "fakeCaptions") ?? "").split(separator: "|").map(String.init)
        for (name, span) in zip(captions, spans) {
            for t in stride(from: span.start + 1.5, through: span.end + 1.5, by: 1) { notes.heard(name, at: t) }
        }
        let audio = CallAudio()
        let piece = 25 * Int(Clip.sampleRate)
        let began = Date()
        for start in stride(from: 0, to: all.count, by: piece) {
            let p = Array(all[start..<min(start + piece, all.count)])
            audio.append(p)
            await notes.transcribe(p, at: Double(start) / Clip.sampleRate, them: true)
            // -pieceDelay 3: a real call sends a piece every 25 s; this keeps tests under Groq's 20 a minute.
            let delay = UserDefaults.standard.double(forKey: "pieceDelay")
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        }
        var t = Date()
        if let file = audio.close() { await notes.tellVoicesApart(file) }
        audio.delete()
        print("voices: \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
        notes.nameFromCaptions()
        notes.nameThem()
        // -speechOnly YES: print the transcript lines and stop, to compare speech engines.
        if UserDefaults.standard.bool(forKey: "speechOnly") {
            print("transcribed in \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
            // -fixNames YES: the Claude pass too (needs a Claude key).
            if UserDefaults.standard.bool(forKey: "fixNames") {
                t = Date()
                let review = await notes.review()
                print("claude: \(review?.fixes.count ?? 0) fixes in \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
                for f in review?.fixes ?? [] { print("  \(f.heard) → \(f.correct)") }
                for s in review?.speakers ?? [] { print("  \(s.label) is \(s.name)") }
            }
            print("=== LINES")
            for l in notes.lines { print(String(format: "%.2f\t%.2f\t%@\t%@", l.at, l.end, l.label, l.text)) }
            try? FileManager.default.removeItem(at: notes.file)
            return
        }
        t = Date()
        _ = await notes.finish()
        print("recap: \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
        print((try? String(contentsOf: notes.file, encoding: .utf8)) ?? "")
        try? FileManager.default.removeItem(at: notes.file)
    }

    private static func load16k(_ url: URL) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Clip.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: input)) != nil else { return [] }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * Clip.sampleRate / file.processingFormat.sampleRate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var done = false
        converter.convert(to: out, error: nil) { _, status in
            if done { status.pointee = .endOfStream; return nil }
            done = true
            status.pointee = .haveData
            return input
        }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }

    static func runIfRequested(_ controller: DictationController) {
        let d = UserDefaults.standard
        if d.bool(forKey: "demoData") { seed() }
        if let look = d.string(forKey: "demoAppearance") {
            NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua)
        }
        // -shots <folder> [-pages home,stats]: renders main window pages offscreen into PNGs for the README,
        // then quits. Nothing is put on screen. Use with -demoData YES and -meetingsFolder.
        if let dir = d.string(forKey: "shots") {
            let pages = (d.string(forKey: "pages") ?? "home,stats,meetings,style").split(separator: ",").compactMap { Page(rawValue: String($0)) }
            Task { await shots(pages, to: URL(fileURLWithPath: dir), controller: controller); exit(0) }
            return
        }
        if let bundle = d.string(forKey: "testLearning") {
            Task { await testLearning(in: bundle, text: d.string(forKey: "learnText"), editByHand: !d.bool(forKey: "learnWait")); exit(0) }
            return
        }
        // -testLiveVoices <file> [-liveModel efficient]: the live voices alone, as fast as they go. Prints each
        // frame's voice (to score against the truth), how many talked for 8 s or more, and the CPU time taken.
        if let path = d.string(forKey: "testLiveVoices") {
            let all = load16k(URL(fileURLWithPath: path))
            Task.detached {
                func cpu() -> Double {
                    var u = rusage()
                    getrusage(RUSAGE_SELF, &u)
                    return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
                }
                let source = FileLiveSource()
                let voices = LiveVoices {}
                while !voices.isReady { try? await Task.sleep(for: .milliseconds(200)) }
                source.listen("voices", voices.listener)
                let (cpu0, wall0) = (cpu(), Date())
                var at = 0
                let piece = 1600
                while at < all.count {
                    source.send(Array(all[at..<min(at + piece, all.count)]), at: at)
                    at += piece
                }
                // Silence at the end, so the last frames settle.
                for _ in 0..<40 { source.send([Float](repeating: 0, count: piece), at: at); at += piece }
                while !voices.isIdle { try? await Task.sleep(for: .milliseconds(100)) }
                let seconds = Double(all.count) / Clip.sampleRate
                let t = voices.frames(from: 0)
                print("model \(LiveVoices.config.modelVariant.map { "\($0)" } ?? "?")")
                print(String(format: "audio %.0f s, wall %.1f s, cpu %.1f s (%.1f%% of a core in real time)",
                             seconds, Date().timeIntervalSince(wall0), cpu() - cpu0, (cpu() - cpu0) / seconds * 100))
                print("talkers \(voices.talkers(atLeast: 8))")
                print("frames \(t.start) " + t.voices.map(String.init).joined(separator: " "))
                exit(0)
            }
            return
        }
        // -testCaptions <file> [-speed 4]: plays the file into the live captions as a call's other side, faster
        // than real time, and prints the blocks they end with: to try the live line without a call.
        if let path = d.string(forKey: "testCaptions") {
            Task {
                let all = load16k(URL(fileURLWithPath: path))
                let source = FileLiveSource()
                let captions = LiveCaptions()
                guard await captions.start(source, languages: ["it", "en"]) else { print("no captions"); exit(1) }
                let speed = d.double(forKey: "speed") > 0 ? d.double(forKey: "speed") : 4
                var at = 0
                // -hide 20-40: the words off screen between those seconds, as with Lapis's window closed.
                let hide = (d.string(forKey: "hide") ?? "").split(separator: "-").compactMap { Double($0) }
                while at < all.count {
                    if hide.count == 2 { captions.show(!(Double(at) / Clip.sampleRate >= hide[0] && Double(at) / Clip.sampleRate < hide[1])) }
                    source.send(Array(all[at..<min(at + 1600, all.count)]), at: at)
                    at += 1600
                    try? await Task.sleep(for: .seconds(0.1 / speed))
                }
                // A little silence, so the last words are final.
                for _ in 0..<20 { source.send([Float](repeating: 0, count: 1600), at: at); at += 1600 }
                try? await Task.sleep(for: .seconds(10))
                for range in (d.string(forKey: "dump") ?? "").split(separator: ",") {
                    let r = range.split(separator: "-").compactMap { Double($0) }
                    if r.count == 2 { print(captions.dump(from: r[0], to: r[1])) }
                }
                for b in captions.blocks { print("\(String(format: "%6.1f", b.at)) \(b.voice.map { "voice \($0)" } ?? "nobody"): \(b.text)") }
                exit(0)
            }
            return
        }
        // -testBot <Meet link> [-botName "Lapis"] [-botChat "…"] [-botVisible YES] [-botHeadless YES] [-botSeconds 120] [-botOut <folder>]:
        // sends the bot into the call and writes what it got: bot.caf (the call as it heard it), speakers.tsv (who
        // was talking when, from the captions), people.txt. Stops when the call ends or after -botSeconds.
        // -testBotAudio <page.html>: the bot's Chrome and page script on a page of your own (say, one that sends
        // itself a tone over WebRTC), hearing for 8 s: does audio come out of the page, and how loud.
        if let page = d.string(forKey: "testBotAudio") {
            Task { await testBotAudio(page); exit(0) }
            return
        }
        // -botSignIn YES: opens the bot's Chrome on Google's sign-in page, to link the bot's Google account once.
        if d.bool(forKey: "botSignIn") {
            do { try ChromeDevTools.openForSignIn() } catch { print(error.localizedDescription) }
            exit(0)
        }
        // -testBotNotes <16 kHz wav> -botSpans <file of "start end" lines> -botWho <file of names, one a line>
        // [-botSpeed 4]: the bot's notes without a call (see testBotNotes).
        if let path = d.string(forKey: "testBotNotes") {
            Task { await testBotNotes(path); exit(0) }
            return
        }
        if let link = d.string(forKey: "testBot") {
            Task { await testBot(link); exit(0) }
            return
        }
        // -testMeeting <folder>: plays the audio files in it, in name order, as the other side of a call,
        // through the meeting pipeline (pieces, voices, recap), then prints the notes.
        if let folder = d.string(forKey: "testMeeting") {
            Task { await testMeeting(URL(fileURLWithPath: folder)); exit(0) }
            return
        }
        // -testInPerson 60 -meetingsFolder <folder>: takes notes in person for that many seconds with the real mic,
        // stops, waits for the notes, prints them. Play a conversation near the Mac meanwhile.
        let inPerson = d.double(forKey: "testInPerson")
        if inPerson > 0 {
            Task {
                MeetingController.shared.startInPerson()
                print("recording in person for \(Int(inPerson)) s")
                try? await Task.sleep(for: .seconds(inPerson))
                let t = Date()
                await MeetingController.shared.stop()?.value
                print("notes: \(String(format: "%.1f", Date().timeIntervalSince(t))) s after stop")
                if let f = MeetingController.shared.lastFile { print((try? String(contentsOf: f, encoding: .utf8)) ?? "no file") }
                exit(0)
            }
            return
        }
        // -testCallPeople YES: prints the names read from a Meet window that's open now.
        if d.bool(forKey: "testCallPeople") {
            let app = MeetingWatcher.apps.first { $0.name == (d.string(forKey: "callApp") ?? "Safari") }!
            let call = MeetingWatcher.Call(app: app, title: "test", service: "meet.google.com")
            let started = Date()
            let names = CallPeople.names(in: call)
            print("people:", names, String(format: "%.2f s", Date().timeIntervalSince(started)))
            exit(0)
        }
        // -testZoomAX YES: prints Zoom's meeting window as an Accessibility tree, to see how a layout names
        // the tiles and who's talking (speaker view, gallery, sharing, minimized, Italian…). Reads only.
        if d.bool(forKey: "testZoomAX") {
            func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
                var v: AnyObject?
                return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
            }
            var budget = 3000
            func dump(_ e: AXUIElement, _ depth: Int) {
                budget -= 1
                guard budget > 0, depth < 12 else { return }
                let role = attr(e, kAXRoleAttribute) as? String ?? "?"
                let bits = [attr(e, kAXTitleAttribute), attr(e, kAXDescriptionAttribute), attr(e, kAXValueAttribute),
                            attr(e, kAXIdentifierAttribute)].compactMap { $0 as? String }.filter { !$0.isEmpty }
                print(String(repeating: "  ", count: depth) + role + (bits.isEmpty ? "" : "  " + bits.map { "\"\($0)\"" }.joined(separator: " ")))
                for c in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { dump(c, depth + 1) }
            }
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: "us.zoom.xos") {
                let app = AXUIElementCreateApplication(running.processIdentifier)
                for w in attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                    print("== window", attr(w, kAXTitleAttribute) as? String ?? "?")
                    dump(w, 0)
                }
            }
            let call = MeetingWatcher.Call(app: MeetingWatcher.apps.first { $0.bundleID == "us.zoom.xos" }!, title: "test")
            print("people:", CallPeople.names(in: call))
            print("speaking:", CallPeople.zoomSpeaker(in: call).map { "\($0.name)\($0.unmuted ? "" : " (muted)")" } ?? "none")
            exit(0)
        }
        // -testPieces <file> -at 350,550: sends those 25 s pieces to Groq with and without the Dictionary prompt.
        // -testParakeet <file> -at 0,44: Parakeet on 25 s from each start, its text and then its sentences.
        if let path = d.string(forKey: "testParakeet") {
            Task {
                let all = load16k(URL(fileURLWithPath: path))
                let rate = Int(Clip.sampleRate)
                try? await LocalSpeech.shared.warm(.parakeet)
                // -names "Sara,Liam": listens for these, as in a meeting.
                if let names = d.string(forKey: "names") { await LocalSpeech.shared.listen(for: names.components(separatedBy: ",")) }
                let len = d.double(forKey: "len") > 0 ? d.double(forKey: "len") : 27
                for at in (d.string(forKey: "at") ?? "0").split(separator: ",").compactMap({ Double($0) }) {
                    let p = Array(all[Int(at * Double(rate))..<min(Int((at + len) * Double(rate)), all.count)])
                    let t = try? await LocalSpeech.shared.transcribe(Clip.boost(p), model: .parakeet, language: nil, prompt: nil, timed: true, names: d.string(forKey: "names") != nil)
                    print("[\(at) s] TEXT: \(t?.text ?? "failed")")
                    let filled = await MeetingNotes.fillGaps(in: Clip.boost(p), t?.segments ?? [])
                    for seg in filled { print(String(format: "   %5.1f–%5.1f ", seg.start, seg.end) + seg.text) }
                }
                exit(0)
            }
            return
        }
        if let path = d.string(forKey: "testPieces") {
            Task {
                let all = load16k(URL(fileURLWithPath: path))
                let rate = Int(Clip.sampleRate)
                for at in (d.string(forKey: "at") ?? "0").split(separator: ",").compactMap({ Int($0) }) {
                    let p = Array(all[(at * rate)..<min((at + 25) * rate, all.count)])
                    let up = Groq.upload(Clip.boost(p))
                    let words = Vocabulary.promptWords(Vocabulary.all()).joined(separator: ", ")
                    for (name, prompt) in [("with prompt", words), ("no prompt", "")] {
                        guard let key = Keychain.groqKey else { print("no key"); exit(1) }
                        let t = try? await Groq.transcribe(wav: up.data, key: key, prompt: prompt, language: nil, filename: up.filename, timeout: 30)
                        print("[\(at) s, \(name)] \(t?.text.split(separator: " ").count ?? -1) words: \(t?.text ?? "failed")")
                        try? await Task.sleep(for: .seconds(3))
                    }
                }
                exit(0)
            }
            return
        }
        // -testBackup <zip>: backs up, then restores the same zip (nothing should be added).
        if let path = d.string(forKey: "testBackup") {
            do {
                let made = try Backup.make(to: URL(fileURLWithPath: path))
                print("backed up:", made.text)
                let added = try Backup.restore(from: URL(fileURLWithPath: path))
                print("restore added:", added.text)
            } catch { print("failed:", error.localizedDescription) }
            exit(0)
        }
        // -testExport <folder>: the newest meeting, saved there in every format.
        if let folder = d.string(forKey: "testExport") {
            let from = d.string(forKey: "exportFrom").flatMap { MeetingFile(url: URL(fileURLWithPath: $0)) }
            guard let m = from ?? MeetingFile.all().first else { print("no meetings"); exit(1) }
            for f in MeetingExport.Format.allCases {
                let url = URL(fileURLWithPath: folder).appending(path: "export." + (f == .pdf ? "pdf" : f == .text ? "txt" : "md"))
                do { try MeetingExport.write(m, as: f, to: url); print("saved", url.lastPathComponent) } catch { print(f, error) }
            }
            exit(0)
        }
        // -testFormat "a|b": Groq's cleanup plus the spoken formatting, as a dictation would get it.
        if let text = d.string(forKey: "testFormat") {
            Task {
                for t in text.components(separatedBy: "|") {
                    let (said, send) = SpokenFormat.takeSend(t)
                    let (lead, heard) = SpokenFormat.leadingBreak(said)
                    var out = heard
                    if let key = Keychain.groqKey,
                       let c = try? await Groq.cleanup(heard, key: key, model: Prefs.cleanupModel, style: .clean,
                                                       vocabulary: [], appName: "Slack"),
                       let ok = Cleanup.accept(c, raw: heard) {
                        out = SpokenFormat.safetyNet(ok)
                    } else {
                        out = SpokenFormat.apply(heard)
                    }
                    print("IN ", t)
                    out = lead + out
                    print("OUT", out.replacingOccurrences(of: "\n", with: "⏎"), send ? "[Return]" : "")
                }
                exit(0)
            }
            return
        }
        // -testImport <file>: transcribes a recording into a meeting, prints the notes, then deletes them.
        if let path = d.string(forKey: "testImport") {
            Task {
                let started = Date()
                MeetingImport.shared.add([URL(fileURLWithPath: path)])
                var last = ""
                while MeetingImport.shared.running {
                    if MeetingImport.shared.status != last { last = MeetingImport.shared.status; print("·", last) }
                    try? await Task.sleep(for: .milliseconds(200))
                }
                print("took \(Int(Date().timeIntervalSince(started))) s", MeetingImport.shared.lastError ?? "")
                if let f = MeetingImport.shared.lastFile {
                    print((try? String(contentsOf: f, encoding: .utf8)) ?? "")
                    try? FileManager.default.removeItem(at: f)
                }
                exit(0)
            }
            return
        }
        // -testFilters YES: companies from addresses, and the made-up line checks, on fixed examples.
        if d.bool(forKey: "testFilters") {
            for e in ["anna@nordwind.com", "luca@mail.acme-studio.co.uk", "x@gmail.com", "y@icloud.com", "z@polimi.it",
                      "p@mail.polimi.it", "q@outlook.it", "r@calendar-resource.example.com", "s@123.com", "t@studio-legale-rossi.it"] {
                print("company", e, "→", MeetingCalendar.company(of: e) ?? "nil")
            }
            let words = ["Nordwind", "SaaS", "Ines", "Marco Rossi", "Bellandi"]
            for t in ["Nordwind, SaaS, Ines.", "SaaS.", "Marco Rossi", "Nordwind is a SaaS for runners.", "Ìnes, Nordwind!", "Ok, Ines."] {
                print("echo", "\"\(t)\"", "→", Cleanup.isPromptEcho(t, words: words))
            }
            for (n, l) in [(0.9, -1.2), (0.9, -0.5), (0.3, -1.5), (0.61, -1.0)] {
                print("silence", n, l, "→", Cleanup.isSilence(noSpeech: n, logprob: l))
            }
            let md = "Here is the recap of the meeting:\n### Summary\n- A (1:00)\n### Decisions\n- Nothing was decided.\n- Nessuna decisione operativa è stata formalmente presa durante la sessione.\n### Action items\n- [ ] Marco: send the deck (2:00)\nLet me know if you need anything else."
            print("tidy:\n" + MeetingNotes.dropEmptySections(md))
            exit(0)
        }
        // -testRecap <note.md> [-testTyped "line|line"] [-testInstruction "shorter"] -meetingsFolder <tmp>: the recap of
        // that note written again, with those typed notes (or the note's own), printed down to the transcript; the copy
        // is deleted. With an instruction, only the recap, as Recap Again, Your Way does.
        // -testSameVoices "a.m4a|b.m4a": the voices of two recordings, and which of b's are a's by their prints, as
        // joining matches them (VoiceBook.sameVoices), with each voice's talk time and best likeness.
        if let pair = d.string(forKey: "testSameVoices") {
            Task {
                let files = pair.split(separator: "|").map { URL(fileURLWithPath: String($0)) }
                guard files.count == 2 else { print("give two files"); exit(1) }
                var found: [(talk: [String: Double], prints: [String: [Float]])] = []
                for f in files {
                    guard let r = try? await Voices.shared.turns(in: f) else { print("no voices in", f.lastPathComponent); exit(1) }
                    var talk: [String: Double] = [:]
                    for t in r.turns { talk[t.speaker, default: 0] += t.end - t.start }
                    found.append((talk, r.prints))
                    print(f.lastPathComponent, talk.sorted { $0.value > $1.value }.map { "\($0.key) \(Int($0.value / 60)) min" })
                }
                let (a, b) = (found[0], found[1])
                for (n, p) in b.prints.sorted(by: { (b.talk[$0.key] ?? 0) > (b.talk[$1.key] ?? 0) }) {
                    let best = a.prints.map { ($0.key, VoiceBook.similarity(p, $0.value)) }.sorted { $0.1 > $1.1 }.prefix(2)
                    print(n, Int((b.talk[n] ?? 0) / 60), "min → best", best.map { "\($0.0) \(String(format: "%.2f", $0.1))" })
                }
                print("matched:", VoiceBook.sameVoices(b.prints, in: a.prints))
                exit(0)
            }
        }
        // -testJoin YES -meetingsFolder <folder>: joins every note in that folder (and its Recordings) into one, as
        // Select to Join would, and prints what came out. Copies of the parts go to the Trash, as in the app.
        if d.bool(forKey: "testJoin") {
            Task {
                let all = MeetingFile.all()
                guard all.count >= 2 else { print("need 2 notes in", MeetingNotes.folder.path); exit(1) }
                for m in all { print("part:", m.title, m.started, MeetingImport.transcript(of: m.text).count, "lines,", m.seconds ?? -1, "s") }
                let importer = MeetingImport.shared
                guard let recordings = await MeetingRecording.downloaded(for: all.map(\.started)) else { print("recordings not here"); exit(1) }
                importer.join(all, recordings: recordings)
                while importer.running { try? await Task.sleep(for: .milliseconds(500)) }
                if let e = importer.lastError { print("error:", e); exit(1) }
                guard let url = importer.lastFile, let m = MeetingFile(url: url) else { print("no note"); exit(1) }
                let lines = MeetingImport.transcript(of: m.text)
                print("notes left:", MeetingFile.all().map(\.url.lastPathComponent))
                print("joined:", url.lastPathComponent, "length", m.seconds ?? -1, "lines", lines.count)
                print("speakers:", Set(lines.map(\.speaker)).sorted(), "colors:", m.colors)
                print("typed:", m.typed)
                if let r = MeetingRecording.existing(for: m.started) { print("recording:", MeetingRecording.seconds(of: r) ?? -1, "s") }
                print("recordings left:", (try? FileManager.default.contentsOfDirectory(atPath: MeetingRecording.folder.path)) ?? [])
                print(m.text.components(separatedBy: "## Transcript").first ?? "")
                exit(0)
            }
            return
        }
        if let path = d.string(forKey: "testRecap") {
            Task {
                guard let m = MeetingFile(url: URL(fileURLWithPath: path)) else { print("no note"); exit(1) }
                let notes = MeetingNotes(title: m.title + " (recap test)", bundleID: m.bundleID ?? "", service: m.service,
                                         started: m.started, location: m.location)
                notes.load(MeetingImport.transcript(of: m.text))
                notes.typed = d.string(forKey: "testTyped").map { $0.replacingOccurrences(of: "|", with: "\n") } ?? m.typed
                if let i = d.string(forKey: "testInstruction") { notes.instruction = i; notes.recapOnly = true }
                // -testRecapOnly YES: as "Your Notes…" → Done does, only the recap, with the typed notes.
                if d.bool(forKey: "testRecapOnly") { notes.recapOnly = true }
                let ok = await notes.finish()
                let text = (try? String(contentsOf: notes.file, encoding: .utf8)) ?? ""
                print("ok:", ok)
                print(text.components(separatedBy: "## Transcript").first ?? "")
                print("read back:", MeetingFile(url: notes.file)?.typed ?? "nil")
                try? FileManager.default.removeItem(at: notes.file)
                exit(0)
            }
            return
        }
        // -testFollowUp <note.md>: the follow-up email for that note. -testBrief "Title|Name, Name": the
        // notification a Calendar meeting with that title and those people would get.
        if let path = d.string(forKey: "testFollowUp") {
            Task {
                guard let m = MeetingFile(url: URL(fileURLWithPath: path)) else { print("no note"); exit(1) }
                do {
                    let mail = try await MeetingFollowUp.draft(m)
                    print("to:", MeetingCalendar.emails(at: m.started.addingTimeInterval(60)))
                    print("subject:", mail.subject); print(mail.body)
                } catch { print("failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        // -testSpeech <service> -testFile <audio>: that file through a speech service (openai, deepgram…), printing the
        // text, language and sentences. -testChat <service>: a cleanup on the fast model and a names review in JSON on the
        // main one. The key comes from LAPIS_TEST_KEY, so it's never saved; without it, the one in the Keychain.
        if let name = d.string(forKey: "testSpeech") {
            Task {
                guard let service = SpeechService(rawValue: name), service != .local else { print("no such service"); exit(1) }
                guard let key = ProcessInfo.processInfo.environment["LAPIS_TEST_KEY"] ?? service.key else { print("no key"); exit(1) }
                guard let path = d.string(forKey: "testFile"), let samples = try? load(path) else { print("no -testFile"); exit(1) }
                let up = Groq.upload(samples)
                let words = (d.string(forKey: "testWords") ?? "").split(separator: "|").map(String.init)
                let started = Date()
                do {
                    let t = try await CloudSpeech.transcribe(service, key: key, audio: up.data, filename: up.filename, words: words,
                                                             language: d.string(forKey: "testLanguage"), timeout: 180)
                    print("\(service.name), \(String(format: "%.1f", Date().timeIntervalSince(started))) s, language \(t.language ?? "?")")
                    print(t.text)
                    for s in t.segments { print(String(format: "[%6.1f–%6.1f]", s.start, s.end), s.text) }
                } catch { print("failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        // -testOpenRouter <model> -testFile <audio>: that file through OpenRouter's speech to text (MAI, Voxtral, Scribe…),
        // with the OpenRouter key from Settings; prints the text and what it cost.
        if let model = d.string(forKey: "testOpenRouter") {
            Task {
                guard let key = TextService.openrouter.key else { print("no key"); exit(1) }
                guard let path = d.string(forKey: "testFile"), let samples = try? load(path) else { print("no -testFile"); exit(1) }
                let up = Groq.upload(samples)
                var req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/audio/transcriptions")!)
                req.httpMethod = "POST"
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.timeoutInterval = 180
                var body: [String: Any] = ["model": model,
                                           "input_audio": ["data": up.data.base64EncodedString(),
                                                           "format": (up.filename as NSString).pathExtension]]
                if let language = d.string(forKey: "testLanguage") { body["language"] = language }
                req.httpBody = try? JSONSerialization.data(withJSONObject: body)
                let started = Date()
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    struct R: Decodable { struct U: Decodable { let cost: Double? }; let text: String?; let usage: U? }
                    guard code == 200, let r = try? JSONDecoder().decode(R.self, from: data), let text = r.text else {
                        print("failed \(code):", String(decoding: data.prefix(300), as: UTF8.self))
                        exit(1)
                    }
                    print("\(model), \(String(format: "%.1f", Date().timeIntervalSince(started))) s, cost \(r.usage?.cost ?? -1)")
                    print(text)
                } catch { print("failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        // -testSetSynced key=value: sets one of the choices that sync through iCloud (speechEngine, textService) and
        // sends it up, as picking it in Settings does.
        if let pair = d.string(forKey: "testSetSynced") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2, SyncedStyle.keys.contains(kv[0]) else { print("not a synced key"); exit(1) }
            UserDefaults.standard.set(kv[1], forKey: kv[0])
            SyncedStyle.push(kv[0])
            NSUbiquitousKeyValueStore.default.synchronize()
            Task {
                try? await Task.sleep(for: .seconds(3))
                print(kv[0], "=", UserDefaults.standard.string(forKey: kv[0]) ?? "", "in iCloud:", NSUbiquitousKeyValueStore.default.string(forKey: kv[0]) ?? "nil")
                exit(0)
            }
            return
        }
        // -testGroqModels YES: the models Groq offers this key, with their context window.
        if d.bool(forKey: "testGroqModels") {
            Task {
                guard let key = Keychain.groqKey else { print("no key"); exit(1) }
                var req = URLRequest(url: Groq.base.appendingPathComponent("models"))
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                struct R: Decodable { struct M: Decodable { let id: String; let owned_by: String?; let context_window: Int?; let created: Int? }; let data: [M] }
                if let (data, _) = try? await URLSession.shared.data(for: req), let r = try? JSONDecoder().decode(R.self, from: data) {
                    for m in r.data.sorted(by: { ($0.created ?? 0) > ($1.created ?? 0) }) {
                        print(m.id, m.owned_by ?? "", m.context_window ?? 0,
                              Date(timeIntervalSince1970: TimeInterval(m.created ?? 0)).formatted(date: .numeric, time: .omitted))
                    }
                } else { print("failed") }
                exit(0)
            }
            return
        }
        // -testVision <image> [-visionService openrouter]: asks the service's main model what's in the picture, the way
        // the assistant sends the screen.
        if let path = d.string(forKey: "testVision") {
            Task {
                let service = TextService(rawValue: d.string(forKey: "visionService") ?? "") ?? TextService.chosen
                guard let target = Chat.target(service, .main), let image = NSImage(contentsOfFile: path),
                      let tiff = image.tiffRepresentation, let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [:])
                else { print("no key or no image"); exit(1) }
                let started = Date()
                do {
                    let text = try await target.send([["role": "user", "content": "What's in this picture? One sentence."]],
                                                     maxTokens: 400, timeout: 60, images: [jpeg], what: "test vision")
                    print("\(target.model), \(String(format: "%.1f", Date().timeIntervalSince(started))) s:", text)
                } catch { print("failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        // -testRouting YES: which service and model each job goes to, with the settings as they are.
        if d.bool(forKey: "testRouting") {
            let show = { (t: [Chat.Target]) in t.map { "\($0.service.rawValue):\($0.model)" }.joined(separator: " → ") }
            print("cleanup:", show(Chat.chain(.fast)))
            print("recaps:", show(Chat.chain(.main)))
            print("claude path:", Chat.claude.map { $0.model } ?? "no")
            exit(0)
        }
        if let name = d.string(forKey: "testChat") {
            Task {
                guard let service = TextService(rawValue: name), service != .local else { print("no such service"); exit(1) }
                guard let key = ProcessInfo.processInfo.environment["LAPIS_TEST_KEY"] ?? service.key else { print("no key"); exit(1) }
                let fast = Chat.Target(service: service, key: key, model: service.model(.fast), size: .fast)
                let main = Chat.Target(service: service, key: key, model: service.model(.main), size: .main)
                // -testRaw "a|b": these instead of the one sentence; -onlyCleanup YES skips the names.
                let raws = d.string(forKey: "testRaw")?.split(separator: "|").map(String.init)
                    ?? ["um so i pushed the branch e poi mandami il link della pr su slack no wait su teams"]
                var started = Date()
                for raw in raws {
                    started = Date()
                    do {
                        // -testTone formal -testApp Claude: as pasted into that app with that tone.
                        let tone = d.string(forKey: "testTone").flatMap(Tone.init(rawValue:)) ?? .normal
                        let c = try await fast.send(Groq.cleanupMessages(raw, style: .clean, tone: tone, vocabulary: [],
                                                                         appName: d.string(forKey: "testApp") ?? "Slack"),
                                                    maxTokens: raw.count + 600, timeout: 30, what: "test cleanup")
                        print("cleanup (\(fast.model), \(String(format: "%.1f", Date().timeIntervalSince(started))) s):", c)
                    } catch { print("cleanup failed:", error.localizedDescription) }
                }
                if d.bool(forKey: "onlyCleanup") { exit(0) }
                let transcript = """
                [0:01] Person 1: Ciao Luca, hai visto i numeri di Acme Corp?
                [0:04] Person 2: Sì, li ho visti stamattina. Sara mi ha mandato il file di Aikme.
                [0:09] Person 1: Perfetto, allora grazie Luca, ci sentiamo domani.
                """
                let (prompt, schema) = Claude.reviewPrompt(transcript: transcript, title: "Numeri Acme", names: ["Acme Corp"],
                                                           labels: ["Person 1", "Person 2"], people: ["Luca Rossi"], inRoom: false, recorder: nil)
                started = Date()
                if service == .claude {
                    // Claude's own way, as after a call.
                    do {
                        let r = try await Claude.review(transcript: transcript, title: "Numeri Acme", names: ["Acme Corp"],
                                                        labels: ["Person 1", "Person 2"], people: ["Luca Rossi"], key: key, model: main.model)
                        print("names via Claude.review (\(main.model), \(String(format: "%.1f", Date().timeIntervalSince(started))) s):",
                              r.speakers.map { "\($0.label) = \($0.shown)" }, r.fixes.map { "\($0.heard) → \($0.correct)" })
                    } catch { print("names failed:", error.localizedDescription) }
                    exit(0)
                }
                do {
                    let text = try await main.send([["role": "user", "content": prompt]], maxTokens: 4000, timeout: 120, schema: schema, what: "test names")
                    let r = try Claude.decodeReview(text, labels: ["Person 1", "Person 2"])
                    print("names (\(main.model), \(String(format: "%.1f", Date().timeIntervalSince(started))) s):",
                          r.speakers.map { "\($0.label) = \($0.shown)" }, r.fixes.map { "\($0.heard) → \($0.correct)" })
                } catch { print("names failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        // -testPeople <note.md> -people N: Improve with "N people talked", as the Improve panel does; prints the new note.
        if let path = d.string(forKey: "testPeople") {
            Task {
                guard let m = MeetingFile(url: URL(fileURLWithPath: path)) else { print("can't read the note"); exit(1) }
                guard let r = MeetingRecording.existing(for: m.started) else { print("no recording at", MeetingRecording.url(for: m.started).path); exit(1) }
                MeetingImport.shared.improve(m, with: r, people: d.integer(forKey: "people"))
                while MeetingImport.shared.running { try? await Task.sleep(for: .milliseconds(300)) }
                if let f = MeetingImport.shared.lastFile { print((try? String(contentsOf: f, encoding: .utf8)) ?? "") }
                exit(0)
            }
            return
        }
        // -testRecording "them.caf|you.caf" -recordingStarted <epoch>: mixes them into that meeting's recording.
        if let spec = d.string(forKey: "testRecording") {
            Task {
                let started = Date(timeIntervalSince1970: d.double(forKey: "recordingStarted"))
                await MeetingRecording.save(spec.components(separatedBy: "|").map { URL(fileURLWithPath: $0) }, started: started)
                print(MeetingRecording.existing(for: started)?.path ?? "no recording")
                exit(0)
            }
            return
        }
        if let spec = d.string(forKey: "testBrief") {
            let parts = spec.components(separatedBy: "|")
            let u = MeetingCalendar.Upcoming(id: "test", title: parts[0], start: Date().addingTimeInterval(300), end: Date().addingTimeInterval(3600),
                                             link: nil, service: nil,
                                             people: parts.count > 1 ? parts[1].components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } : [])
            if let m = MeetingBrief.previous(for: u, in: MeetingFile.all()) {
                print("last:", m.title, m.started); print(MeetingBrief.brief(m) ?? "(nothing)")
            } else { print("no earlier meeting") }
            exit(0)
        }
        // -testCite "answer text" -citeIn <note.md>: how an answer's links become numbered sources, without asking.
        if let text = d.string(forKey: "testCite"), let path = d.string(forKey: "citeIn"),
           let m = MeetingFile(url: URL(fileURLWithPath: path)) {
            let a = MeetingAsk.Answer(text: text, meetings: [m], read: [m])
            print(a.shown)
            for src in a.sources { print("[\(src.number)] \(src.time ?? "(whole meeting)") \(src.speaker ?? ""): \(src.quote ?? "")") }
            exit(0)
        }
        // -testAsk "question" [-askFrom <folder>]: asks across the meetings (or the .md files in the folder).
        if let q = d.string(forKey: "testAsk") {
            Task {
                var meetings = MeetingFile.all()
                if let dir = d.string(forKey: "askFrom") {
                    let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)) ?? []
                    meetings = urls.filter { $0.pathExtension == "md" }.compactMap(MeetingFile.init).sorted { $0.started > $1.started }
                }
                let t = Date()
                do {
                    let a = try await MeetingAsk.answer(q, in: meetings)
                    print("read:", a.read.map(\.title), "cited:", a.cited.map(\.title), String(format: "%.1f s", Date().timeIntervalSince(t)))
                    print(a.text)
                    print("\n--- shown\n" + a.shown)
                    for src in a.sources {
                        print("[\(src.number)] \(src.meeting.title) \(src.time ?? "(whole meeting)") \(src.speaker ?? ""): \(src.quote ?? "")")
                    }
                    if !a.named.isEmpty { print("named:", a.named.map(\.title)) }
                } catch { print("failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        // -testVoices "a.wav|b.wav": prints of each file's voices, how alike they are across files, and which
        // of b's voices the voice book recognises after learning a's (named in order of first turn).
        // -testTurns <file> [-atLeast N]: who spoke when, as the note would see it.
        if let path = d.string(forKey: "testTurns") {
            Task {
                let n = d.integer(forKey: "atLeast")
                guard let r = try? await Voices.shared.turns(in: URL(fileURLWithPath: path), atLeast: n > 0 ? n : nil) else { print("failed"); exit(1) }
                for t in r.turns { print(String(format: "%6.1f–%6.1f ", t.start, t.end) + t.speaker) }
                // -spans "82.8-84.4,111.2-113.6": which voice each stretch sounds like.
                if let s = d.string(forKey: "spans") {
                    let spans = s.components(separatedBy: ",").map { $0.components(separatedBy: "-").compactMap(Double.init) }.map { $0[0]..<$0[1] }
                    let like = await Voices.shared.likeness(spans, in: URL(fileURLWithPath: path), among: r.prints)
                    for (span, l) in zip(spans, like) {
                        let s = l.sorted { $0.value > $1.value }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: ", ")
                        print(String(format: "%6.1f–%6.1f → ", span.lowerBound, span.upperBound) + s)
                    }
                }
                exit(0)
            }
            return
        }
        if let files = d.string(forKey: "testVoices") {
            Task {
                let urls = files.components(separatedBy: "|").map { URL(fileURLWithPath: $0) }
                var all: [(file: Int, id: String, print: [Float], first: Double)] = []
                for (n, u) in urls.enumerated() {
                    guard let r = try? await Voices.shared.turns(in: u) else { print("failed on", u.lastPathComponent); exit(1) }
                    for (id, p) in r.prints {
                        all.append((n, id, p, r.turns.filter { $0.speaker == id }.map(\.start).min() ?? 0))
                    }
                }
                all.sort { ($0.file, $0.first) < ($1.file, $1.first) }
                for a in all where a.file == 0 {
                    let row = all.filter { $0.file == 1 }.map { "\($0.id)@\(Int($0.first))s \(String(format: "%.2f", VoiceBook.similarity(a.print, $0.print)))" }
                    print("a:\(a.id)@\(Int(a.first))s →", row.joined(separator: "  "))
                }
                VoiceBook.forgetAll()
                let names = (d.string(forKey: "voiceNames") ?? "").components(separatedBy: ",")
                for (a, name) in zip(all.filter { $0.file == 0 }, names) { VoiceBook.learn(name, a.print) }
                let b = Dictionary(uniqueKeysWithValues: all.filter { $0.file == 1 }.map { ($0.id, $0.print) })
                let got = VoiceBook.names(for: b)
                for x in all where x.file == 1 { print("b:\(x.id)@\(Int(x.first))s is", got[x.id] ?? "(not recognised)") }
                VoiceBook.forgetAll()
                exit(0)
            }
            return
        }
        // -testAssist "what was said" -assistApp "TextEdit" [-assistWrite YES]: reads that app's front window, runs
        // the assistant and prints the reply; an answer also shows in the panel for 8 s.
        if let said = d.string(forKey: "testAssist") {
            Task {
                let name = d.string(forKey: "assistApp") ?? ""
                let app = NSWorkspace.shared.runningApplications.first { $0.localizedName == name }
                let started = Date()
                let screen = await ScreenContext.capture(app: app, field: nil)
                print("screen:", screen.app, "·", screen.window, "·", screen.text.count, "chars · picture:", screen.image != nil,
                      String(format: "· %.1f s", Date().timeIntervalSince(started)))
                print(screen.text.prefix(600))
                do {
                    let reply = try await Assistant.run(said, screen: screen, canWrite: d.bool(forKey: "assistWrite"))
                    print("MODE", reply.mode, String(format: "(%.1f s)", Date().timeIntervalSince(started)))
                    print(reply.text)
                    if !reply.writes {
                        controller.onAnswer?(said, reply.text)
                        try? await Task.sleep(for: .seconds(8))
                    }
                } catch { print("failed:", error.localizedDescription) }
                exit(0)
            }
            return
        }
        // -testLive file.wav [-liveOut card.png]: plays the file through the live-words loop, a pass every 0.4 s
        // of audio, and prints what's white [settled] and grey {guess} each time. Draws the card at a third,
        // two thirds and the end of the file.
        if let path = d.string(forKey: "testLive") {
            Task {
                guard let all = try? await AudioFile.load16k(URL(fileURLWithPath: path)) else { print("can't read"); exit(1) }
                var words = LiveTranscript()
                var shots: [(Double, LiveText)] = []
                let flat = { (s: String) in s.replacingOccurrences(of: "\n", with: "⏎") }
                for now in stride(from: 8_000, through: all.count + 6_400, by: 6_400) {
                    let upTo = min(now, all.count)
                    let started = Date()
                    guard await words.advance(open: Array(all[words.end..<upTo]), language: nil) else { continue }
                    let t = words.text
                    print(String(format: "%5.1f s  %.2f s  ", Double(upTo) / 16_000, Date().timeIntervalSince(started)),
                          "[\(flat(String(t.settled.suffix(60))))]{\(flat(t.guess))}\(t.send ? " ↵" : "")")
                    shots.append((Double(upTo) / 16_000, t))
                }
                if let out = d.string(forKey: "liveOut"), !shots.isEmpty {
                    let picks = [shots.count / 3, shots.count * 2 / 3, shots.count - 1].map { shots[$0] }
                    let view = VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(picks.enumerated()), id: \.offset) { _, shot in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(String(format: "%.1f s", shot.0)).font(.caption).foregroundStyle(.gray)
                                LiveCard(text: shot.1)
                            }
                        }
                    }
                    .padding(24).frame(width: 640, alignment: .leading).background(Color(white: 0.85))
                    let r = ImageRenderer(content: view)
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                    }
                }
                exit(0)
            }
            return
        }
        // -testTranslate "a|b": translates each into the other language, as right ⇧⇧ does after cleanup.
        if let text = d.string(forKey: "testTranslate") {
            Task {
                for t in text.components(separatedBy: "|") {
                    let target = Groq.italianShare(t) >= 0.5 ? "English" : "Italian"
                    let out = (try? await Commands.translate(t, to: target)) ?? "(failed)"
                    print("IN ", t)
                    print("OUT", target, "·", out.replacingOccurrences(of: "\n", with: "⏎"))
                }
                exit(0)
            }
            return
        }
        // -testMacCleanup "a|b": cleans it up with the text model on this Mac (Apple Intelligence, or your own
        // with -localText server) and prints the result.
        if let text = d.string(forKey: "testMacCleanup") {
            Task {
                for t in text.components(separatedBy: "|") {
                    let start = Date()
                    let out = await LocalText.cleanup(t, style: .clean, tone: .normal, vocabulary: [], appName: nil)
                        .map { "\($0.text)  [formatted: \($0.formatted)]" } ?? "(nil, pasted as heard)"
                    print(String(format: "%.2fs", Date().timeIntervalSince(start)), "|", out)
                }
                exit(0)
            }
            return
        }
        // -testTap com.apple.QuickTimePlayerX: listens to that app (and the mic) for -tapSeconds, printing levels,
        // then transcribes what the app played. -testTap all listens to the whole Mac.
        if let prefix = d.string(forKey: "testTap") {
            Task { await testTap(prefix == "all" ? [] : [prefix], seconds: max(d.double(forKey: "tapSeconds"), 8)); exit(0) }
            return
        }
        // -meetingPill offer|started|cantHear|botWaiting|botIn|botOut: shows that pill, for screenshots.
        if let pill = d.string(forKey: "meetingPill") {
            Task {
                try? await Task.sleep(for: .seconds(1))
                switch pill {
                case "started": controller.showMeeting(.started(title: "Google Meet in Chrome", bundleID: "com.google.Chrome", service: "meet.google.com"))
                case "cantHear": controller.showMeeting(.cantHear)
                case "botWaiting": controller.showMeeting(.bot(.waiting))
                case "botIn": controller.showMeeting(.bot(.inCall("Weekly with Marco")))
                case "botOut": controller.showMeeting(.bot(.out("Nobody let the bot in.")))
                case "listening": controller.demoPhase(.listening)
                default: controller.showMeeting(.offer(app: "Chrome", title: "Google Meet in Chrome", bundleID: "com.google.Chrome", service: "meet.google.com"))
                }
            }
        }
        if d.bool(forKey: "probeMic") {
            for m in Microphone.inputs() { print("input:", m.name, m.uid, m.isBluetooth ? "bluetooth" : m.isBuiltIn ? "built-in" : "other") }
            print("system default:", Microphone.systemDefault()?.name ?? "none")
            print("auto picks:", Microphone.choose(Microphone.automatic)?.name ?? "system default (no switch)")
            Task {
                let r = AudioRecorder()
                print("before:\n" + Microphone.debugState())
                do { try r.start(device: Microphone.choose(Microphone.automatic)) } catch { print("start failed:", error); exit(1) }
                try? await Task.sleep(for: .seconds(1.5))
                print("while recording:\n" + Microphone.debugState())
                let (samples, peak) = r.stop()
                print("recorded", samples.count, "samples, peak rms", peak)
                exit(0)
            }
            return
        }
        if d.bool(forKey: "rateInfo") {
            Task {
                guard let key = Keychain.groqKey else { print("no key"); exit(1) }
                func show(_ label: String, _ resp: URLResponse?) {
                    guard let h = resp as? HTTPURLResponse else { print(label, "no response"); return }
                    print("\(label): status \(h.statusCode)")
                    for (k, v) in h.allHeaderFields {
                        if let k = k as? String, k.lowercased().hasPrefix("x-ratelimit") { print("  \(k.lowercased()): \(v)") }
                    }
                }
                var chat = URLRequest(url: Groq.base.appendingPathComponent("chat/completions"))
                chat.httpMethod = "POST"
                chat.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                chat.setValue("application/json", forHTTPHeaderField: "Content-Type")
                chat.httpBody = try? JSONSerialization.data(withJSONObject: [
                    "model": Prefs.cleanupModel, "max_completion_tokens": 5, "reasoning_effort": "none",
                    "messages": [["role": "user", "content": "Say ok"]]])
                show("cleanup model \(Prefs.cleanupModel)", try? await URLSession.shared.data(for: chat).1)

                var audio = URLRequest(url: Groq.base.appendingPathComponent("audio/transcriptions"))
                audio.httpMethod = "POST"
                audio.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                let boundary = UUID().uuidString
                audio.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
                var body = Data()
                func field(_ n: String, _ v: String) { body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!) }
                field("model", "whisper-large-v3-turbo")
                body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
                body.append(WAV.encode([Float](repeating: 0, count: 16_000)))
                body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
                audio.httpBody = body
                show("whisper-large-v3-turbo", try? await URLSession.shared.data(for: audio).1)
                exit(0)
            }
            return
        }
        if d.bool(forKey: "testUpcoming") {
            print(MeetingCalendar.explain())
            print("\nshown on Meetings:", MeetingCalendar.upcoming(days: 7).map(\.title))
            exit(0)
        }
        // -testMeetingAt "2026-12-15 18:05": which event names a Zoom call, a Meet call, a FaceTime call and a
        // meeting in person at that time.
        if let at = d.string(forKey: "testMeetingAt") {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm"
            guard let date = f.date(from: at) else { print("bad date"); exit(1) }
            let kinds: [(String, MeetingCalendar.Kind)] = [
                ("Zoom app", .of(bundleID: "us.zoom.xos", service: nil)),
                ("Meet in Chrome", .of(bundleID: "com.google.Chrome", service: "meet.google.com")),
                ("FaceTime", .of(bundleID: "com.apple.FaceTime", service: nil)),
                ("in person", .inPerson),
            ]
            for (name, kind) in kinds {
                let m = MeetingCalendar.meeting(at: date, as: kind)
                print("\(name): \(m.map { "“\($0.title ?? "")” people=\($0.people.count) place=\($0.location ?? "-")" } ?? "no event, keeps its own name")")
            }
            exit(0)
        }
        // -testBriefMe "cosa ho domani|brief me": how each is understood, and the brief it gets.
        if let phrases = d.string(forKey: "testBriefMe") {
            Task {
                print("calendar:", Prefs.meetingCalendar, MeetingCalendar.allowed, "upcoming:", MeetingCalendar.upcoming(days: 7).count)
                for said in phrases.split(separator: "|").map(String.init) {
                    let action = (try? await Commands.parse(said)) ?? .none
                    print("\n== \(said) → \(action)")
                    if case let .brief(when, about, italian) = action {
                        print(await MeetingBrief.onRequest(said, when: when, about: about, italian: italian).text)
                    }
                }
                exit(0)
            }
            return
        }
        if d.bool(forKey: "testCommands") {
            Task {
                // Snippets: matched as whole words, through the commas and capitals cleanup adds.
                let snips = [Snippet(trigger: "my email", text: "me@example.com"), Snippet(trigger: "my work email", text: "work@example.com"),
                             Snippet(trigger: "zoom link", text: "https://zoom.us/j/123")]
                for t in ["Send it to my email, please.", "Use My Email.", "my work email is fine", "Here's the Zoom link: ", "the emailmy email", "my emails"] {
                    print("snippet:", t, "→", Snippets.expand(t, snips).text)
                }
                print("whole:", Snippets.whole("My email.", snips)?.text ?? "nil", "/", Snippets.whole("my email is", snips)?.text ?? "nil")
                print("boost quiet:", Clip.boost([0.01, -0.02, 0.005]), "loud:", Clip.boost([0.5, -0.4]))

                guard let key = Keychain.groqKey else { print("no key"); exit(1) }
                let phrases = ["open YouTube", "apri Slack", "search YouTube for lo-fi beats", "google best pizza in Milan",
                               "cerca ricetta carbonara su youtube", "open Gmail", "open notes", "apri le note", "go to get hub",
                               "what's the weather in Milan tomorrow", "look up the iPhone 17 on Amazon", "open Cursor",
                               "delete all my files", "play Bohemian Rhapsody on Spotify", "vai su reddit", "open Linear"]
                for p in phrases where !d.bool(forKey: "onlyRewrite") {
                    let start = Date()
                    var a = Commands.Action.none
                    do { a = try await Commands.parse(p) } catch { print("ERROR", p, error) }
                    var what = "\(a)"
                    switch a {
                    case let .open(target, kind, domain):
                        if let app = Apps.find(target, exactOnly: true) ?? (kind == "app" ? Apps.find(target, exactOnly: false) : nil) { what += "  → app \(app.url.path)" }
                        else { what += "  → \(Commands.siteURL(target, domain: domain)?.absoluteString ?? "nothing")" }
                    case let .search(site, query, domain):
                        what += "  → \(Commands.searchURL(site: site, query: query, domain: domain)?.absoluteString ?? "nothing")"
                    case .none, .custom, .brief: break
                    }
                    print(String(format: "%4.0f ms ", Date().timeIntervalSince(start) * 1000) + p + "  ⇒  " + what)
                }
                if d.bool(forKey: "onlyTone") {
                    let raws = ["um hey so are we still on for tomorrow i'll bring the demo and uh the new pricing numbers",
                                "i think the problem is that the server goes down when too many people log in at the same time we should add a queue",
                                "ciao allora stasera ci vediamo alle otto da marco porto io il vino"]
                    for raw in raws {
                        for t in [Tone.formal, .normal, .casual, .veryCasual] {
                            let r: String
                            do { r = t.finish(try await Groq.cleanup(raw, key: key, model: Prefs.cleanupModel, style: t == .formal ? .polished : .clean, tone: t,
                                                                      vocabulary: [], appName: "Discord")) } catch { r = "ERROR \(error)" }
                            print("tone [\(t.title)]:", r)
                        }
                        print("")
                        // Free Groq accounts get 7,000 input tokens a minute; each round is about 3,600.
                        try? await Task.sleep(for: .seconds(35))
                    }
                    exit(0)
                }
                if d.bool(forKey: "onlyCustom") {
                    let mine = UserCommands.ideas
                    for said in ["Bullets.", "bullets, keep it to three", "TL DR", "Standup finished the login page, working on stats, nothing blocked.", "open YouTube"] {
                        let m = UserCommands.match(said, in: mine)
                        print("match:", said, "→", m.map { "\($0.command.name) + [\($0.extra)]" } ?? "none")
                    }
                    let text = "We moved the launch to Thursday because the payment flow still has a bug. Marco is fixing it today. Design is done and copy is final. We still need the App Store screenshots."
                    for name in ["bullets", "tldr"] {
                        let c = mine.first { $0.name == name }!
                        let r = (try? await Commands.rewrite(text, instruction: c.instruction)) ?? "ERROR"
                        print("rewrite [\(name)]:", r.replacingOccurrences(of: "\n", with: " ⏎ "))
                    }
                    let su = mine.first { $0.name == "standup" }!
                    let w = (try? await Commands.write(instruction: su.instruction, said: "finished the login page, working on stats, nothing blocked")) ?? "ERROR"
                    print("write [standup]:", w.replacingOccurrences(of: "\n", with: " ⏎ "))
                    exit(0)
                }
                let sample = "hey so i was thinking we could maybe move the meeting to thursday if that works for everyone, let me know"
                for i in ["make it shorter", "more formal", "translate to Italian", "make it a list", "fix the grammar"] {
                    let r: String
                    do { r = try await Commands.rewrite(sample, instruction: i) } catch { r = "ERROR \(error)" }
                    print("rewrite [\(i)]:", r.replacingOccurrences(of: "\n", with: " ⏎ "))
                }
                exit(0)
            }
            return
        }
        if let bundle = d.string(forKey: "probeFocus") {
            Task {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.activate()
                try? await Task.sleep(for: .seconds(1))
                var role: CFTypeRef?
                if let f = FocusedField.current() {
                    AXUIElementCopyAttributeValue(f.element, kAXRoleAttribute as CFString, &role)
                    print("focused: role \(role as? String ?? "?"), text readable: \(f.value.map { "\($0.count) chars" } ?? "no"), cursor known: \(f.selection != nil)")
                } else { print("focused: nothing readable") }
                exit(0)
            }
            return
        }
        if d.bool(forKey: "testFixes") {
            let cases = [
                ("the word that came out was cloud", "the word that came out was Claude"),
                ("the word that came out was cloud", "the word that came out was claude"),
                ("We are moving to super base today", "We are moving to Supabase today"),
                ("deploy it on vessel tonight", "deploy it on Vercel tonight"),
                ("wrap it in a use effect hook", "wrap it in a useEffect hook"),
                ("I think we should ship it tomorrow", "I think we should ship it on Friday"),
                ("send it to marco", "send it to Marco"),
                ("this is fine", "this whole sentence was rewritten by hand"),
                ("Vani is faster than Dino", "Bun is faster than Deno"),
                ("We are paying for recent, Clerk, and Upstairs Redis.", "We are paying for Resend, Clerk, and Upstash Redis."),
                ("Check the post-hoc funnel", "Check the PostHog funnel"),
                ("Before we push to ourselves,", "Before we push to Vercel,"),
                ("send it to Marco", "send it to Luca"),
            ]
            let wrapped = "> Ok, so the text was all translated in Italian, I\n  don't know the reason, so check on that please. And\n  I tried correcting the last word"
            print("wrapped text found:", CorrectionWatcher.find("I don't know the reason, so check on that please. And I tried", in: wrapped).location != NSNotFound)
            for (a, b) in cases { print("\(a)  =>  \(b)\n   learned: \(CorrectionWatcher.fixes(from: a, to: b).map { "\($0.heard) -> \($0.word)" })") }
            exit(0)
        }
        if let path = d.string(forKey: "partsTest") {
            Task { await partsTest(path); exit(0) }
            return
        }
        if let path = d.string(forKey: "speedTest") {
            Task { await speedTest(path); exit(0) }
            return
        }
        if let name = d.string(forKey: "localDownload"), let m = LocalModel(rawValue: name) {
            Task {
                let t0 = ContinuousClock.now
                LocalModels.shared.download(m)
                var last = ""
                while true {
                    let state = "\(LocalModels.shared.state(m))"
                    if state != last { print("\(t0.duration(to: .now)) \(state)"); last = state }
                    if case .ready = LocalModels.shared.state(m) { break }
                    if case .failed = LocalModels.shared.state(m) { break }
                    try? await Task.sleep(for: .seconds(1))
                }
                exit(0)
            }
            return
        }
        if let paths = d.string(forKey: "localTranscribe") {
            Task {
                for name in LocalModel.allCases where name.isOnDisk {
                    let t0 = ContinuousClock.now
                    try? await LocalSpeech.shared.warm(name)
                    print("\(name.rawValue) loaded in \(t0.duration(to: .now))")
                    for path in paths.split(separator: ",").map(String.init) {
                        do {
                            let samples = try load(path)
                            let t1 = ContinuousClock.now
                            let lang = d.string(forKey: "transcribeLanguage")
                            let t = try await LocalSpeech.shared.transcribe(samples, model: name, language: lang, prompt: nil)
                            print("\(name.rawValue) \((path as NSString).lastPathComponent) (\(t1.duration(to: .now)), \(t.language ?? "?")): \(t.text)")
                        } catch {
                            print("\(name.rawValue) failed: \(error)")
                        }
                    }
                    await LocalSpeech.shared.unload(name)
                }
                exit(0)
            }
            return
        }
        if let path = d.string(forKey: "transcribeFile") {
            Task { await transcribe(path); exit(0) }
            return
        }
        if d.bool(forKey: "listModels") {
            Task {
                var req = URLRequest(url: Groq.base.appendingPathComponent("models"))
                req.setValue("Bearer \(Keychain.groqKey ?? "")", forHTTPHeaderField: "Authorization")
                if let (data, _) = try? await Groq.session.data(for: req),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let list = obj["data"] as? [[String: Any]] {
                    for m in list { print("model:", m["id"] ?? "?") }
                }
                exit(0)
            }
            return
        }
        if let path = d.string(forKey: "cleanupSuite") {
            Task {
                let lines = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
                var total = Duration.zero
                for raw in lines where !raw.isEmpty {
                    let t = ContinuousClock.now
                    let out: String
                    do {
                        let c = try await Groq.cleanup(raw, key: Keychain.groqKey ?? "", model: Prefs.cleanupModel, style: .clean, vocabulary: [], appName: "Rex Beta")
                        out = Cleanup.accept(c, raw: raw) ?? "<rejected> \(c)"
                    } catch { out = "<error> \(error.localizedDescription)" }
                    let dt = t.duration(to: .now); total += dt
                    print(String(format: "%5.0fms  ", Double(dt.components.attoseconds) / 1e15 + Double(dt.components.seconds) * 1000) + out)
                }
                print("avg:", total / max(1, lines.count))
                exit(0)
            }
            return
        }
        if let text = d.string(forKey: "cleanupText") {
            Task {
                if let key = Keychain.groqKey {
                    let t = ContinuousClock.now
                    do {
                        let c = try await Groq.cleanup(text, key: key, model: Prefs.cleanupModel, style: .clean, vocabulary: [], appName: "Terminal")
                        print("cleanup (\(t.duration(to: .now))) returned: [\(c)]")
                        print("accepted: \(Cleanup.accept(c, raw: text) ?? "<rejected>")")
                    } catch { print("cleanup failed: \(error)") }
                }
                exit(0)
            }
            return
        }
        if d.bool(forKey: "openSettings") {
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                NSApp.activate()
                WindowRouter.openSettings?()
            }
        }
        if d.bool(forKey: "openMain") {
            Task {
                try? await Task.sleep(for: .milliseconds(600)); WindowRouter.show(WindowID.main)
                if let size = d.string(forKey: "windowSize")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                    try? await Task.sleep(for: .milliseconds(400))
                    for w in NSApp.windows where w.isVisible && w.frame.width > 500 { w.setContentSize(NSSize(width: size[0], height: size[1])) }
                }
            }
        }
        if let name = d.string(forKey: "demoPhase") {
            let phase: DictationController.Phase = switch name {
            case "writing": .writing
            case "pasted": .pasted(words: 38, latencyMs: 412, offline: false)
            case "offline": .pasted(words: 38, latencyMs: 1630, offline: true)
            case "copied": .copied(words: 38)
            case "learned": .learned(word: "Supabase")
            case "nothing": .notice(.nothingHeard)
            case "opened": .done(symbol: "arrow.up.right", title: "Searched YouTube", detail: "lo-fi beats to study")
            case "rewrote": .done(symbol: "checkmark", title: "Rewrote", detail: "make it shorter")
            case "rewriting": .writing
            default: .listening
            }
            let command: DictationController.CommandKind? = switch name {
            case "command": .action
            case "rewrite", "rewriting": .rewrite
            default: nil
            }
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                controller.preview(phase, levels: sampleLevels, command: command)
            }
        }
    }

    /// Times the upload formats against each other on one clip, three runs each.
    static func testTap(_ prefixes: [String], seconds: Double) async {
        print("processes using audio:")
        for p in SystemAudio.processes() where p.input || p.output { print("  ", p) }
        let them = SystemAudio()
        let you = AudioRecorder()
        let t0 = Date()
        do { try them.start(prefixes: prefixes) } catch { print("tap failed:", error.localizedDescription); return }
        print("listening to:", them.tapped.joined(separator: ", "), "at \(Int(them.inputRate)) Hz")
        them.onRebuild = { print($0) }
        // The same mic a meeting picks: the call app's, else the dictation choice.
        let mic = SystemAudio.inputDevice(prefixes: prefixes).flatMap { Microphone.device(id: $0) } ?? Microphone.choose(Prefs.microphone)
        do { try you.start(device: mic) } catch { print("mic failed:", error.localizedDescription) }
        print("mic:", Microphone.device(id: you.deviceID)?.name ?? "?")
        let rate = Int(Clip.sampleRate)
        func rms(_ x: [Float]) -> Float { x.isEmpty ? 0 : sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(x.count)) }
        var lastThem = 0, lastYou = 0
        for second in 1...Int(seconds) {
            try? await Task.sleep(for: .seconds(1))
            let t = them.sampleCount, y = you.sampleCount
            let lt = rms(them.samples(from: lastThem, to: t)), ly = rms(you.samples(from: lastYou, to: y))
            print(String(format: "%2ds  them %.4f (%d samples)  you %.4f (%d)  clock %.2f s", second, lt, t - lastThem, ly, y - lastYou,
                         Date().timeIntervalSince(t0)))
            lastThem = t; lastYou = y
        }
        let audio = them.samples(from: 0, to: them.sampleCount)
        them.stop()
        _ = you.stop()
        print(String(format: "them: %.1f s, peak %.4f", Double(audio.count) / Double(rate), them.peakRMS))
        if them.peakRMS < 0.0005 { print("SILENT: probably no System Audio Recording permission"); return }
        // -tapNoText: only the levels and lengths, nothing sent to Groq.
        guard !UserDefaults.standard.bool(forKey: "tapNoText"), let key = Keychain.groqKey else { return }
        let up = Groq.upload(audio)
        if let t = try? await Groq.transcribe(wav: up.data, key: key, prompt: nil, language: "auto", filename: up.filename) {
            print("them said:", t.text)
        }
    }

    static func speedTest(_ path: String) async {
        guard let key = Keychain.groqKey, let samples = try? load(path) else { print("no key or clip"); return }
        print("audio: \(Double(samples.count) / 16_000) s")
        let wav = WAV.encode(samples)
        var t = ContinuousClock.now
        let m4a = Compressed.encode(samples, kind: "m4a")
        print("m4a encode \(t.duration(to: .now)), \(m4a?.count ?? 0) bytes")
        t = ContinuousClock.now
        let flac = Compressed.encode(samples, kind: "flac")
        print("flac encode \(t.duration(to: .now)), \(flac?.count ?? 0) bytes; wav \(wav.count) bytes")
        _ = try? await Groq.transcribe(wav: m4a!, key: key, prompt: nil, language: "en", filename: "a.m4a") // warm up
        for (name, data) in [("wav", wav), ("flac", flac!), ("m4a", m4a!)] {
            for _ in 0..<3 {
                let t0 = ContinuousClock.now
                let r = try? await Groq.transcribe(wav: data, key: key, prompt: nil, language: "auto", filename: "a.\(name)")
                print("\(name) single: \(t0.duration(to: .now))  \(r?.text.prefix(70) ?? "FAILED")")
            }
        }
        for (name, data) in [("wav", wav), ("m4a", m4a!)] {
            let t0 = ContinuousClock.now
            let r = try? await Groq.transcribeAuto(wav: data, key: key, words: [])
            print("\(name) auto x2: \(t0.duration(to: .now))  \(r?.pick.text.prefix(70) ?? "FAILED")")
        }
        let raw = (try? await Groq.transcribe(wav: m4a!, key: key, prompt: nil, language: "auto", filename: "a.m4a"))?.text ?? ""
        let t2 = ContinuousClock.now
        _ = try? await Groq.cleanup(raw, key: key, model: Prefs.cleanupModel, style: .clean, vocabulary: [], appName: "Terminal")
        print("cleanup of \(raw.split(separator: " ").count) words: \(t2.duration(to: .now))")
    }

    /// Plays a clip through the same pause finder a live recording uses, a second at a time,
    /// and compares the parts joined up with the whole clip in one go.
    static func partsTest(_ path: String) async {
        guard let key = Keychain.groqKey, let samples = try? load(path) else { print("no key or clip"); return }
        let rate = Int(Clip.sampleRate)
        var cuts: [Int] = []
        var t = rate
        while t <= samples.count {
            let start = cuts.last ?? 0
            if t - start >= rate * 15 {
                let pending = Array(samples[start..<t])
                if let at = Clip.pause(in: Array(pending.dropLast(rate / 5)), lookback: rate * 4) { cuts.append(start + at) }
            }
            t += rate
        }
        print("audio \(samples.count / rate) s, cuts at", cuts.map { String(format: "%.1f", Double($0) / Double(rate)) })
        var texts: [String] = []
        var prev = 0
        for c in cuts + [samples.count] {
            let r = try? await Groq.transcribe(wav: Groq.upload(Array(samples[prev..<c])).data, key: key, prompt: nil, language: "auto", filename: "a.m4a")
            texts.append(r?.text ?? "FAILED")
            prev = c
        }
        let t0 = ContinuousClock.now
        _ = try? await Groq.transcribe(wav: Groq.upload(Array(samples[(cuts.last ?? 0)...])).data, key: key, prompt: nil, language: "auto", filename: "a.m4a")
        print("last part alone: \(t0.duration(to: .now))")
        let t1 = ContinuousClock.now
        let whole = try? await Groq.transcribe(wav: Groq.upload(samples).data, key: key, prompt: nil, language: "auto", filename: "a.m4a")
        print("whole clip: \(t1.duration(to: .now))")
        print("PARTS: " + texts.joined(separator: " | "))
        print("WHOLE: " + (whole?.text ?? "FAILED"))
    }

    static func load(_ path: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: inBuf)
        let conv = AVAudioConverter(from: file.processingFormat, to: fmt)!
        let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(file.length) * 16_000 / file.processingFormat.sampleRate + 1024))!
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inBuf
        }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }

    /// Runs a sound file through the same engines as a dictation and prints what comes back.
    static func transcribe(_ path: String) async {
        do {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
            let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
            let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: inBuf)
            let conv = AVAudioConverter(from: file.processingFormat, to: fmt)!
            let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(file.length) * 16_000 / file.processingFormat.sampleRate + 1024))!
            var fed = false
            var err: NSError?
            conv.convert(to: out, error: &err) { _, status in
                if fed { status.pointee = .endOfStream; return nil }
                fed = true; status.pointee = .haveData; return inBuf
            }
            let samples = Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
            print("audio: \(Double(samples.count) / 16_000) s")

            let lang = UserDefaults.standard.string(forKey: "transcribeLanguage") ?? "en"
            let t0 = ContinuousClock.now
            let apple = try await AppleTranscriber.transcribe(samples: samples, languageCode: lang, vocabulary: ["Supabase"])
            print("apple (\(t0.duration(to: .now))): \(apple)")

            if let key = Keychain.groqKey {
                let t1 = ContinuousClock.now
                let g: Groq.Transcript
                if let prompt = UserDefaults.standard.string(forKey: "whisperPrompt") {
                    g = try await Groq.transcribe(wav: WAV.encode(samples), key: key, prompt: prompt, language: "auto")
                } else {
                    let r = try await Groq.transcribeAuto(wav: WAV.encode(samples), key: key, words: ["Supabase"])
                    print("  primed (it \(Int(Groq.italianShare(r.primed?.text ?? "") * 100))%): \(r.primed?.text.prefix(90) ?? "-")")
                    print("  plain  (it \(Int(Groq.italianShare(r.plain?.text ?? "") * 100))%): \(r.plain?.text.prefix(90) ?? "-")")
                    g = r.pick
                }
                print("groq (\(t1.duration(to: .now)), \(g.language ?? "?")): \(g.text)")
                let t2 = ContinuousClock.now
                let c = try await Groq.cleanup(g.text, key: key, model: Prefs.cleanupModel, style: .clean, vocabulary: [], appName: "Terminal")
                print("cleanup (\(t2.duration(to: .now))): \(Cleanup.accept(c, raw: g.text) ?? "<rejected>")")
            } else {
                print("groq: no key saved, skipped")
            }
        } catch {
            print("failed: \(error)")
        }
    }

    /// A window whose frame is left as given.
    final class ShotWindow: NSWindow {
        override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    }

    @MainActor
    static func shots(_ pages: [Page], to dir: URL, controller: DictationController) async {
        let d = UserDefaults.standard
        // Asking would put a permission dialog on screen; only go ahead if it's already granted.
        guard CGPreflightScreenCaptureAccess() else { print("no Screen Recording permission"); return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let size = (d.string(forKey: "windowSize") ?? "1080x720").split(separator: "x").compactMap { Double($0) }
        for page in pages {
            let window = ShotWindow(contentRect: NSRect(x: 0, y: 0, width: size[0], height: size[1]),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            // -shotSettings YES: the Settings window instead, on the page -settingsTab names.
            window.contentView = d.bool(forKey: "shotSettings")
                ? NSHostingView(rootView: SettingsView().environment(controller))
                : NSHostingView(rootView: MainView(shown: page).environment(controller).modelContainer(Store.container))
            // Behind the desktop picture: drawn and capturable, but never seen and never clicked.
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            window.ignoresMouseEvents = true
            // On the sharpest screen, so the pictures are Retina even with a plain monitor plugged in.
            let sharpest = NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor } ?? NSScreen.main
            if let screen = sharpest?.visibleFrame { window.setFrameOrigin(NSPoint(x: screen.minX + 40, y: screen.minY + 40)) }
            window.orderFront(nil)
            // -shotWait 20: longer, for something that takes a while to show (an answer from Claude).
            try? await Task.sleep(for: .seconds(max(2.5, UserDefaults.standard.double(forKey: "shotWait"))))
            // -shotScroll 600: that far down the page, for what's below the window.
            if d.double(forKey: "shotScroll") > 0, let content = window.contentView {
                func scrollViews(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrollViews) }
                for sv in scrollViews(content) where sv.documentView != nil {
                    sv.contentView.scroll(to: NSPoint(x: 0, y: d.double(forKey: "shotScroll")))
                    sv.reflectScrolledClipView(sv.contentView)
                }
                try? await Task.sleep(for: .seconds(1))
            }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let w = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                    print("\(page.rawValue): window not found"); continue
                }
                let filter = SCContentFilter(desktopIndependentWindow: w)
                let config = SCStreamConfiguration()
                config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
                config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let rep = NSBitmapImageRep(cgImage: image)
                try rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(page.rawValue).png"))
                print("\(page.rawValue): \(image.width)x\(image.height)")
            } catch { print("\(page.rawValue): \(error.localizedDescription)") }
            window.orderOut(nil)
        }
    }

    static func seed() {
        let ctx = Store.context
        guard (try? ctx.fetchCount(FetchDescriptor<Dictation>())) == 0 else { return }
        let apps: [(String, String)] = [
            ("Linear", "com.linear"), ("Terminal", "com.apple.Terminal"),
            ("WhatsApp", "net.whatsapp.WhatsApp"), ("Chrome", "com.google.Chrome"),
            ("Notes", "com.apple.Notes"), ("Messages", "com.apple.MobileSMS"),
        ]
        let lines = [
            "Refactor the auth middleware so the session check runs before the rate limiter, and add a test for the expired token case.",
            "Can you look at why the build fails on CI but not locally? I think it's the node version in the workflow file.",
            "Ok ci vediamo domani alle dieci in ufficio, porto io il portatile con la demo.",
            "Move the pricing table into its own component and make the annual toggle default to yearly.",
            "Add a migration that renames user_name to display_name and backfills it from the profiles table.",
            "Sounds good, ship it after lunch.",
            "Scrivi una mail a Marco per dire che la call di venerdì è spostata a lunedì mattina.",
            "Use Supabase row level security instead of checking the user id in every API route.",
            "The dropdown flickers when you hover the first item, check the z-index on the popover.",
            "Let's keep the onboarding to three steps and move the API key to the end.",
        ]
        let cal = Calendar.current
        let now = Date.now
        var rng = SystemRandomNumberGenerator()
        for dayOffset in 0..<18 {
            let count = dayOffset == 0 ? 34 : Int.random(in: 12...40, using: &rng)
            for i in 0..<count {
                let day = cal.date(byAdding: .day, value: -dayOffset, to: now)!
                var comps = cal.dateComponents([.year, .month, .day], from: day)
                comps.hour = Int.random(in: 0...6, using: &rng) == 0 ? Int.random(in: 7...8, using: &rng) : Int.random(in: 9...23, using: &rng)
                comps.minute = Int.random(in: 0...59, using: &rng)
                var date = cal.date(from: comps)!
                var text = lines.randomElement(using: &rng)!
                if dayOffset == 0 {
                    // Today spread evenly up to now, each line in turn: Recent on Home never shows the same one twice.
                    date = now.addingTimeInterval(-now.timeIntervalSince(cal.startOfDay(for: now)) / Double(count + 1) * Double(i))
                    text = lines[i % lines.count]
                }
                let app = apps[min(apps.count - 1, Int(Double.random(in: 0...1, using: &rng).squareRoot() * Double(apps.count)) )]
                let it = text.contains("domani") || text.contains("Scrivi")
                let filler = Int.random(in: 0...3, using: &rng) == 0 ? "um, " : ""
                let d = Dictation(date: date, text: text, raw: filler + text.lowercased().replacingOccurrences(of: ",", with: ""),
                                  audioSeconds: Double(text.split(separator: " ").count) / 2.4,
                                  latencyMs: Int.random(in: 280...620, using: &rng),
                                  appName: app.0, appBundleID: app.1, engine: "groq", language: it ? "it" : "en")
                ctx.insert(d)
            }
        }
        for (w, h) in [("Supabase", "super base"), ("Claude", "cloud"), ("Vercel", "vessel"), ("useEffect", "use effect"), ("Tailwind", "tail wind"), ("Prisma", "prism")] {
            ctx.insert(VocabEntry(word: w, heardAs: [h], learned: true))
        }
        ctx.insert(VocabEntry(word: "Groq", heardAs: []))
        for (t, x, n) in [("my email", "hello@example.com", 14), ("my address", "Via Roma 12, 20121 Milano", 3),
                          ("meeting link", "https://meet.google.com/abc-defg-hij", 9),
                          ("sign off", "Thanks,\nAlex", 0)] {
            let sn = Snippet(trigger: t, text: x)
            sn.uses = n
            ctx.insert(sn)
        }
        try? ctx.save()
    }
}
/// Pastes a sentence into the frontmost window of `bundleID`, then edits one word through
/// Accessibility (like a user would by hand) and reports what the watcher learned.
@MainActor
func testLearning(in bundleID: String, text custom: String?, editByHand: Bool) async {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return print("not running: \(bundleID)") }
    app.activate()
    try? await Task.sleep(for: .seconds(1))
    guard let field = FocusedField.current() else { return print("no focused field") }
    print("focused field: \(field.value?.count ?? -1) chars readable, secure: \(field.isSecure)")
    let text = custom ?? "We are deploying the app on vessel tonight."
    Paster.paste(text)
    let watcher = CorrectionWatcher()
    var learned: [CorrectionWatcher.Fix]?
    watcher.onFixes = { learned = $0 }
    watcher.watch(pasted: text, in: field)
    try? await Task.sleep(for: .seconds(1.5))
    guard let value = FocusedField.readValue(field.element) else { return print("can't read the field after pasting") }
    print("after paste: \(value.contains(text) ? "found our text" : "our text is NOT in the field")")
    if editByHand {
        let edited = value.replacingOccurrences(of: "on vessel", with: "on Vercel")
        let err = AXUIElementSetAttributeValue(field.element, kAXValueAttribute as CFString, edited as CFString)
        print("edited by hand (AX set): \(err == .success ? "ok" : "failed \(err.rawValue)")")
    } else {
        print("READY: edit the text now")
        fflush(stdout)
    }
    for _ in 0..<(editByHand ? 12 : 80) where learned == nil { try? await Task.sleep(for: .seconds(0.5)) }
    print("learned: \(learned.map { $0.map { "\($0.heard) -> \($0.word)" }.joined(separator: ", ") } ?? "nothing")")
}

/// Keeps the audio of the last 100 dictations so they can be replayed with `-transcribeFile`.
enum DebugAudio {
    static let dir = URL.applicationSupportDirectory.appending(path: "\(AppInfo.bundleID)/DebugAudio")

    static func save(_ samples: [Float]) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = Date.now.formatted(.iso8601.dateSeparator(.dash).timeSeparator(.omitted)) + ".wav"
        try? WAV.encode(samples).write(to: dir.appending(path: name))
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for old in files.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(100) {
            try? FileManager.default.removeItem(at: old)
        }
    }
}
#endif
