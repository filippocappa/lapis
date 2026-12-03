import Foundation
import os

/// Speech to the text that's pasted: the part the Mac's dictation and the iPhone's keyboard share. Hearing
/// (a cloud service, raced by the model on the device), then "send", a line break said first, the Dictionary's
/// swaps, snippets, the cleanup, spoken formatting and the tone.
enum Dictate {
    private static let log = Logger(subsystem: AppInfo.bundleID, category: "dictation")

    // MARK: Hearing

    /// The language Apple's engine and the models on the device use when it's set to Auto.
    static var offlineLanguage: String {
        let l = Prefs.language
        return l == "auto" ? Prefs.offlineLanguage : l
    }

    /// Speech to text in one go, for the iPhone's keyboard (the Mac's dictation also sends parts while you
    /// talk). The chosen service when there's one and a connection; if it's slow, the model on the device
    /// starts too and the first one done wins. Returns the engine used, for History.
    static func transcribe(_ samples: [Float], _ entries: [VocabEntry], online: Bool) async throws -> (Groq.Transcript, String) {
        let local = LocalModels.shared.active
        guard online, !(Prefs.localOnly && local != nil), let cloud = SpeechService.cloud else {
            return try await onDevice(samples, entries)
        }
        let words = Vocabulary.promptWords(entries)
        let ask: @Sendable () async throws -> (Groq.Transcript, String) = {
            (try await cloudTranscript(samples, cloud, words: words), cloud.service.rawValue)
        }
        guard local != nil else {
            // Only Apple's engine to fall back on: slower and worse, so the service gets until its timeout.
            do { return try await ask() } catch {
                if Task.isCancelled { throw error }
                log.error("\(cloud.service.rawValue, privacy: .public) failed, using the device: \(error.localizedDescription, privacy: .public)")
                return try await onDevice(samples, entries)
            }
        }
        let seconds = Double(samples.count) / Clip.sampleRate
        let result = try await hedge(after: .seconds(backupAfter(cloud.service, seconds: seconds)), ask) { @MainActor in
            LocalText.prewarm()   // if the device wins, the cleanup is done there as well
            return try await onDevice(samples, Vocabulary.all())
        }
        if cloud.service == .groq, result.1 != "groq" { Groq.dropConnection() }
        return result
    }

    /// How long a service gets before the model on the device starts too. Groq answers in about a second
    /// nearly every time (95% of dictations were done, cleanup included, within 2.3 s), so nothing after
    /// 1.5 s means it's probably stuck. The paid services take a little longer, AssemblyAI much longer: it
    /// uploads, then waits for the job.
    static func backupAfter(_ service: SpeechService, seconds: Double) -> Double {
        switch service {
        case .groq: 1.5 + seconds * 0.01
        case .assemblyai: 5 + seconds * 0.05
        default: 2.5 + seconds * 0.02
        }
    }

    /// The whole clip to a cloud service.
    static func cloudTranscript(_ samples: [Float], _ cloud: SpeechCloud, words: [String]) async throws -> Groq.Transcript {
        let language = Prefs.language
        let audio = await Task.detached { Groq.upload(samples) }.value
        // Groq usually answers in under a second, even for a minute of audio. If nothing comes back
        // for a few seconds it's having trouble, and the device's own engine will be quicker.
        // With Parakeet ready the device is as quick and nearly as good, so give up on Groq sooner, but not
        // so soon that an ordinary slow answer (3 s now and then) is thrown away: falling back costs more.
        let seconds = Double(samples.count) / Clip.sampleRate
        let parakeet = LocalModels.shared.state(.parakeet) == .ready
        guard cloud.service == .groq else {
            // The others are slower to answer, AssemblyAI most of all.
            let slow = cloud.service == .assemblyai ? 2.0 : 1.0
            let timeout = slow * (parakeet ? min(10, 5 + seconds * 0.1) : min(20, 8 + seconds * 0.2))
            return try await CloudSpeech.transcribe(cloud.service, key: cloud.key, audio: audio.data, filename: audio.filename,
                                                    words: words, language: language, timeout: timeout)
        }
        let key = cloud.key
        let timeout = parakeet ? min(7, 4 + seconds * 0.05) : min(12, 5 + seconds * 0.1)
        if language == "auto" {
            return try await Groq.transcribeAuto(wav: audio.data, key: key, words: words, filename: audio.filename,
                                                 timeout: timeout, grace: .milliseconds(500)).pick
        }
        return try await Groq.transcribe(wav: audio.data, key: key,
                                         prompt: Groq.whisperPrompt(words: words, language: language),
                                         language: language, filename: audio.filename, timeout: timeout)
    }

    /// The downloaded model if there is one, else Apple's engine. Returns the engine used, for History.
    static func onDevice(_ samples: [Float], _ entries: [VocabEntry]) async throws -> (Groq.Transcript, String) {
        if let model = LocalModels.shared.active {
            do {
                let language = Prefs.language == "auto" ? nil : Prefs.language
                let prompt = model == .whisper
                    ? Groq.whisperPrompt(words: Vocabulary.promptWords(entries), language: Prefs.language) : nil
                let t = try await LocalSpeech.shared.transcribe(Clip.boost(samples), model: model,
                                                                language: language, prompt: prompt)
                return (t, model.engine)
            } catch {
                if Task.isCancelled { throw error }
                log.error("\(model.rawValue, privacy: .public) failed, using Apple: \(error.localizedDescription, privacy: .public)")
            }
        }
        let lang = offlineLanguage
        let text = try await AppleTranscriber.transcribe(samples: samples, languageCode: lang,
                                                         vocabulary: entries.map(\.word))
        return (Groq.Transcript(text: text, language: lang), "apple")
    }

    // MARK: Writing

    struct Written {
        /// What to paste, with a line break said first ("new line, …") already in front.
        var text: String
        /// "…see you tomorrow, send": press Return after it. With `text` empty, only Return.
        var send: Bool
        /// The language it was translated into, if it was.
        var translatedTo: String?
    }

    /// The model sent back nothing for a translation.
    struct EmptyTranslation: Error {}

    /// The transcript made into the text to paste. `translate` (the Mac's right ⇧⇧) gets the cleaned text
    /// and returns it in the other language, with that language's name.
    static func write(_ heard: String, tone: Tone, appName: String?, entries: [VocabEntry], online: Bool,
                      translate: ((String) async throws -> (text: String, language: String))? = nil) async throws -> Written {
        var heard = heard
        var send = false
        if Prefs.spokenSend { (heard, send) = SpokenFormat.takeSend(heard) }
        if send, heard.isEmpty { return Written(text: "", send: true) }
        let (lead, said) = SpokenFormat.leadingBreak(heard)
        let raw = Vocabulary.applyReplacements(said, entries)
        let snippets = Snippets.all()
        if let whole = Snippets.whole(raw, snippets) {
            // Just the trigger on its own: paste the snippet exactly as saved.
            whole.uses += 1
            return Written(text: lead + whole.text, send: send)
        }
        var text = raw
        var formatted = false
        // The tone sets how much gets fixed too: Formal also polishes grammar, Exact skips cleanup.
        let style: CleanupStyle = tone == .formal ? .polished : .clean
        if tone != .exact, raw.split(whereSeparator: \.isWhitespace).count > 3,
           let cleaned = await clean(raw, style: style, tone: tone, entries: entries, appName: appName, online: online) {
            text = cleaned.text
            formatted = cleaned.formatted
        }
        // "new line", "bullet", "comma"…: the service already did them, so only a safety net after it.
        text = formatted ? SpokenFormat.safetyNet(text) : SpokenFormat.apply(text)
        var translatedTo: String?
        if let translate {
            let translated = try await translate(text)
            guard !translated.text.isEmpty else { throw EmptyTranslation() }
            text = translated.text
            translatedTo = translated.language
        }
        text = tone.finish(text)
        let expanded = Snippets.expand(text, snippets)
        for s in expanded.used { s.uses += 1 }
        return Written(text: lead + expanded.text, send: send, translatedTo: translatedTo)
    }

    /// The chosen text service (or Groq) whenever it may be used (a key, online, text not kept on the device),
    /// even when the speech came from the device:
    /// a slow transcription says little about the cleanup model, and Apple's takes about a second a sentence
    /// (11.5 s for a 36 s dictation on 27 Nov). The model on the device otherwise, or racing a slow Groq: Apple
    /// Intelligence, or your own (Ollama and the like, see LocalText). nil pastes the text as heard. `formatted`
    /// is true when a service or your own model did it, which also handles "new line" and the like; Apple's only punctuates.
    static func clean(_ raw: String, style: CleanupStyle, tone: Tone, entries: [VocabEntry], appName: String?,
                      online: Bool) async -> (text: String, formatted: Bool)? {
        // The chosen service (Groq, Claude, OpenAI…), or Groq when the chosen one has no key. Your own model is
        // LocalText's job below.
        let hints = entries.map(\.hint)
        guard online, let target = Chat.chain(.fast).first(where: { $0.service != .local }) else {
            return await LocalText.cleanup(raw, style: style, tone: tone, vocabulary: hints, appName: appName)
        }
        let messages = Groq.cleanupMessages(raw, style: style, tone: tone, vocabulary: hints, appName: appName)
        let quick = target.service == .groq
        let service: @Sendable () async throws -> (text: String, formatted: Bool)? = {
            let cleaned = try await target.send(messages, maxTokens: raw.count + 600, timeout: quick ? 6 : 10,
                                                what: "cleanup")
            return Cleanup.accept(cleaned, raw: raw).map { ($0, true) }
        }
        let device: @Sendable () async throws -> (text: String, formatted: Bool)? = {
            await LocalText.cleanup(raw, style: style, tone: tone, vocabulary: hints, appName: appName)
        }
        LocalText.prewarm()
        // Groq tidies a sentence in well under a second. If it hasn't after a little more, the device starts too,
        // and if neither is done by the deadline the text goes in as Whisper wrote it, already punctuated.
        // The paid services take a little longer than Groq (Claude Haiku, GPT-6 Luna: about a second more).
        let backupAfter = quick ? 1.2 + Double(raw.count) / 2000 : 2 + Double(raw.count) / 1000
        do {
            return try await withDeadline(quick ? 2.5 + Double(raw.count) / 500 : 4 + Double(raw.count) / 300) {
                try await hedge(after: .seconds(backupAfter), service, backup: device)
            }
        } catch {
            if !Task.isCancelled { log.error("cleanup slow or failed, pasting as heard: \(error.localizedDescription, privacy: .public)") }
            return nil
        }
    }
}
