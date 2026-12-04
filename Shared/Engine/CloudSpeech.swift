import Foundation
import os

/// Speech to text on the paid services (OpenRouter, OpenAI, ElevenLabs, Deepgram, AssemblyAI), answering the way Groq does:
/// the text, the language, and sentences with their times, which meetings need to tell apart who said what.
/// Groq itself keeps its own path (Groq.transcribe), with its primer and free-plan limits.
enum CloudSpeech {
    private static let log = Logger(subsystem: AppInfo.bundleID, category: "speech")

    /// `words`: names and Dictionary words to listen for. `language`: "en", "it"…, or nil / "auto" to detect it.
    static func transcribe(_ service: SpeechService, key: String, audio: Data, filename: String, words: [String],
                           language: String?, timeout: TimeInterval) async throws -> Groq.Transcript {
        let language = language == "auto" ? nil : language
        let started = Date()
        let t: Groq.Transcript
        switch service {
        case .groq:
            t = try await Groq.transcribe(wav: audio, key: key, prompt: words.joined(separator: ", "), language: language,
                                          filename: filename, timeout: timeout)
        case .openrouter:
            t = try await openRouter(key: key, audio: audio, filename: filename, words: words, language: language, timeout: timeout)
        case .openai:
            t = try await openAI(key: key, audio: audio, filename: filename, words: words, language: language, timeout: timeout)
        case .elevenlabs:
            t = try await elevenLabs(key: key, audio: audio, filename: filename, words: words, language: language, timeout: timeout)
        case .deepgram:
            t = try await deepgram(key: key, audio: audio, filename: filename, words: words, language: language, timeout: timeout)
        case .assemblyai:
            t = try await assemblyAI(key: key, audio: audio, words: words, language: language, timeout: timeout)
        case .local:
            throw ServiceError(message: "Not a cloud service", status: 0)
        }
        log.notice("\(service.rawValue, privacy: .public): \(t.text.count) characters, \(t.segments.count) sentences in \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
        return t
    }

    // MARK: OpenAI

    /// GPT Transcribe answers with text only (one sentence for the whole piece); whisper-1 with sentences and times.
    private static func openAI(key: String, audio: Data, filename: String, words: [String], language: String?,
                               timeout: TimeInterval) async throws -> Groq.Transcript {
        let model = SpeechService.openai.model
        let whisper = model.hasPrefix("whisper")
        func request(_ words: [String]) async throws -> (Data, Int) {
            var form = Form()
            form.field("model", model)
            form.field("response_format", whisper ? "verbose_json" : "json")
            if whisper { form.field("timestamp_granularities[]", "segment") }
            if let language { form.field("language", language) }
            if !words.isEmpty {
                if whisper { form.field("prompt", words.joined(separator: ", ")) }
                else { for w in words.prefix(100) { form.field("keywords[]", w) } }
            }
            form.file("file", filename, audio)
            var req = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            return try await send(form, req, timeout: timeout)
        }
        var (data, code) = try await request(words)
        // Words to listen for are the newest option: if they're turned away, ask once more without them.
        if code == 400, !words.isEmpty { (data, code) = try await request([]) }
        try check(data, code, "OpenAI")
        struct R: Decodable {
            struct S: Decodable { let start: Double; let end: Double; let text: String }
            let text: String; let language: String?; let segments: [S]?
        }
        let r = try JSONDecoder().decode(R.self, from: data)
        let text = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let segments = (r.segments ?? []).map { Groq.Segment(start: $0.start, end: $0.end, text: $0.text.trimmingCharacters(in: .whitespaces)) }
        return Groq.Transcript(text: text, language: code2(r.language) ?? language, segments: segments)
    }

    // MARK: OpenRouter

    /// One key for every company's speech model; MAI Transcribe by default. The audio goes inline as base64.
    /// Sentences with times come back with `verbose_json`, if the model gives them.
    private static func openRouter(key: String, audio: Data, filename: String, words: [String], language: String?,
                                   timeout: TimeInterval) async throws -> Groq.Transcript {
        let model = SpeechService.openrouter.model
        let encoded = audio.base64EncodedString()
        func request(_ words: [String], verbose: Bool) async throws -> (Data, Int) {
            var body: [String: Any] = ["model": model,
                                       "input_audio": ["data": encoded, "format": (filename as NSString).pathExtension]]
            if verbose {
                body["response_format"] = "verbose_json"
                body["timestamp_granularities"] = ["segment"]
            }
            if let language { body["language"] = language }
            if !words.isEmpty { body["keyterms"] = Array(words.prefix(100)) }
            var req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/audio/transcriptions")!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(AppInfo.name, forHTTPHeaderField: "X-Title")
            req.timeoutInterval = timeout
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, resp) = try await withDeadline(timeout) { [req] in try await URLSession.shared.data(for: req) }
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        // MAI often says "too many" when pieces of a meeting go at once: wait a moment and try again, twice.
        func send(_ words: [String], verbose: Bool) async throws -> (Data, Int) {
            var (data, code) = try await request(words, verbose: verbose)
            for wait in [1.0, 2.5] where code == 429 {
                try await Task.sleep(for: .seconds(wait))
                (data, code) = try await request(words, verbose: verbose)
            }
            return (data, code)
        }
        var (data, code) = try await send(words, verbose: true)
        // Words to listen for, and sentences with times, aren't offered by every model: ask again without them.
        if code == 400, !words.isEmpty { (data, code) = try await send([], verbose: true) }
        if code == 400 { (data, code) = try await send([], verbose: false) }
        try check(data, code, "OpenRouter")
        struct R: Decodable {
            struct S: Decodable { let start: Double; let end: Double; let text: String }
            let text: String; let language: String?; let segments: [S]?
        }
        let r = try JSONDecoder().decode(R.self, from: data)
        // Scribe writes the sounds it hears, "[rumore in sottofondo]", "(laughs)": not words anyone said.
        func spoken(_ s: String) -> String {
            s.replacingOccurrences(of: #"\s*[\[(][^\])]{1,40}[\])]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let text = spoken(r.text)
        let segments = (r.segments ?? []).map { Groq.Segment(start: $0.start, end: $0.end, text: spoken($0.text)) }.filter { !$0.text.isEmpty }
        return Groq.Transcript(text: text, language: code2(r.language) ?? language, segments: segments)
    }

    // MARK: ElevenLabs

    private static func elevenLabs(key: String, audio: Data, filename: String, words: [String], language: String?,
                                   timeout: TimeInterval) async throws -> Groq.Transcript {
        func request(_ words: [String]) async throws -> (Data, Int) {
            var form = Form()
            form.field("model_id", SpeechService.elevenlabs.model)
            if let language { form.field("language_code", language) }
            form.field("diarize", "false")          // the voices are told apart on this device
            form.field("tag_audio_events", "false")
            form.field("timestamps_granularity", "word")
            for w in words.prefix(100) { form.field("keyterms", w) }
            form.file("file", filename, audio)
            var req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!)
            req.setValue(key, forHTTPHeaderField: "xi-api-key")
            return try await send(form, req, timeout: timeout)
        }
        var (data, code) = try await request(words)
        if code == 400 || code == 422, !words.isEmpty { (data, code) = try await request([]) }
        try check(data, code, "ElevenLabs")
        struct R: Decodable {
            struct W: Decodable { let text: String; let type: String?; let start: Double?; let end: Double? }
            let text: String; let language_code: String?; let words: [W]?
        }
        let r = try JSONDecoder().decode(R.self, from: data)
        let timed = (r.words ?? []).compactMap { w -> (word: String, start: Double, end: Double)? in
            guard w.type == nil || w.type == "word", let s = w.start, let e = w.end else { return nil }
            let word = w.text.trimmingCharacters(in: .whitespaces)
            return word.isEmpty ? nil : (word, s, e)
        }
        return Groq.Transcript(text: r.text.trimmingCharacters(in: .whitespacesAndNewlines),
                               language: code2(r.language_code) ?? language, segments: LocalSpeech.sentences(timed))
    }

    // MARK: Deepgram

    private static func deepgram(key: String, audio: Data, filename: String, words: [String], language: String?,
                                 timeout: TimeInterval) async throws -> Groq.Transcript {
        var url = URLComponents(string: "https://api.deepgram.com/v1/listen")!
        var query = [URLQueryItem(name: "model", value: SpeechService.deepgram.model),
                     URLQueryItem(name: "smart_format", value: "true"),
                     URLQueryItem(name: "punctuate", value: "true"),
                     // "multi" keeps English and Italian in the same sentence as they were said.
                     URLQueryItem(name: "language", value: language ?? "multi")]
        query += words.prefix(100).map { URLQueryItem(name: "keyterm", value: $0) }
        url.queryItems = query
        var req = URLRequest(url: url.url!)
        req.httpMethod = "POST"
        req.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        req.setValue(filename.hasSuffix(".m4a") ? "audio/mp4" : "audio/wav", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = timeout
        let (data, resp) = try await withDeadline(timeout) { [req] in try await URLSession.shared.upload(for: req, from: audio) }
        try check(data, (resp as? HTTPURLResponse)?.statusCode ?? 0, "Deepgram")
        struct R: Decodable {
            struct Results: Decodable {
                struct Channel: Decodable {
                    struct Alt: Decodable {
                        struct W: Decodable { let word: String; let punctuated_word: String?; let start: Double; let end: Double; let language: String? }
                        let transcript: String; let words: [W]?; let languages: [String]?
                    }
                    let alternatives: [Alt]; let detected_language: String?
                }
                let channels: [Channel]
            }
            let results: Results
        }
        let r = try JSONDecoder().decode(R.self, from: data)
        guard let channel = r.results.channels.first, let alt = channel.alternatives.first else {
            return Groq.Transcript(text: "", language: language)
        }
        let words = alt.words ?? []
        // The language most of the words were in.
        let counts = words.compactMap(\.language).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let spoken = counts.max { $0.value < $1.value }?.key ?? alt.languages?.first ?? channel.detected_language
        let timed = words.map { (word: $0.punctuated_word ?? $0.word, start: $0.start, end: $0.end) }
        return Groq.Transcript(text: alt.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                               language: code2(spoken) ?? language, segments: LocalSpeech.sentences(timed))
    }

    // MARK: AssemblyAI

    /// Three steps: the audio up, the job in, then asked every half second until it's done.
    private static func assemblyAI(key: String, audio: Data, words: [String], language: String?,
                                   timeout: TimeInterval) async throws -> Groq.Transcript {
        let base = URL(string: "https://api.assemblyai.com/v2")!
        let deadline = Date().addingTimeInterval(timeout)
        func left() -> TimeInterval { max(1, deadline.timeIntervalSinceNow) }

        var up = URLRequest(url: base.appendingPathComponent("upload"))
        up.httpMethod = "POST"
        up.setValue(key, forHTTPHeaderField: "Authorization")
        up.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (upData, upResp) = try await withDeadline(left()) { [up] in try await URLSession.shared.upload(for: up, from: audio) }
        try check(upData, (upResp as? HTTPURLResponse)?.statusCode ?? 0, "AssemblyAI")
        struct Uploaded: Decodable { let upload_url: String }
        let audioURL = try JSONDecoder().decode(Uploaded.self, from: upData).upload_url

        var job: [String: Any] = ["audio_url": audioURL]
        if let language { job["language_code"] = language } else { job["language_detection"] = true }
        if !words.isEmpty { job["keyterms_prompt"] = Array(words.prefix(100)) }
        let model = SpeechService.assemblyai.model
        if !model.isEmpty { job["speech_models"] = [model] }
        var submit = URLRequest(url: base.appendingPathComponent("transcript"))
        submit.httpMethod = "POST"
        submit.setValue(key, forHTTPHeaderField: "Authorization")
        submit.setValue("application/json", forHTTPHeaderField: "Content-Type")
        submit.httpBody = try JSONSerialization.data(withJSONObject: job)
        let (subData, subResp) = try await withDeadline(left()) { [submit] in try await URLSession.shared.data(for: submit) }
        try check(subData, (subResp as? HTTPURLResponse)?.statusCode ?? 0, "AssemblyAI")

        struct Job: Decodable {
            struct W: Decodable { let text: String; let start: Double; let end: Double }
            let id: String; let status: String; let text: String?; let language_code: String?; let words: [W]?; let error: String?
        }
        var state = try JSONDecoder().decode(Job.self, from: subData)
        var poll = URLRequest(url: base.appendingPathComponent("transcript/\(state.id)"))
        poll.setValue(key, forHTTPHeaderField: "Authorization")
        while state.status != "completed" {
            if state.status == "error" { throw ServiceError(message: state.error ?? "AssemblyAI couldn't transcribe it", status: 0) }
            guard Date() < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(500))
            let (data, resp) = try await withDeadline(left()) { [poll] in try await URLSession.shared.data(for: poll) }
            try check(data, (resp as? HTTPURLResponse)?.statusCode ?? 0, "AssemblyAI")
            state = try JSONDecoder().decode(Job.self, from: data)
        }
        let timed = (state.words ?? []).map { (word: $0.text, start: $0.start / 1000, end: $0.end / 1000) }
        return Groq.Transcript(text: (state.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                               language: code2(state.language_code) ?? language, segments: LocalSpeech.sentences(timed))
    }

    // MARK: Shared

    /// A multipart form.
    private struct Form {
        let boundary = "verbatim-\(UUID().uuidString)"
        var body = Data()
        mutating func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        mutating func file(_ name: String, _ filename: String, _ data: Data) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
            body.append(data)
            body.append(Data("\r\n".utf8))
        }
        var closed: Data { body + Data("--\(boundary)--\r\n".utf8) }
    }

    private static func send(_ form: Form, _ request: URLRequest, timeout: TimeInterval) async throws -> (Data, Int) {
        var req = request
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(form.boundary)", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = timeout
        let body = form.closed
        let (data, resp) = try await withDeadline(timeout) { [req] in try await URLSession.shared.upload(for: req, from: body) }
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func check(_ data: Data, _ code: Int, _ name: String) throws {
        guard !(200..<300).contains(code) else { return }
        throw ServiceError(message: errorMessage(data) ?? "\(name) said \(code)", status: code)
    }

    /// The error each service writes: `{"error": {"message"}}`, `{"error": "…"}`, `{"detail": {"message"}}`,
    /// `{"detail": "…"}`, `{"err_msg": "…"}`.
    /// Gemini sometimes wraps it in a list.
    nonisolated static func errorMessage(_ data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data)
        guard let o = (json as? [String: Any]) ?? (json as? [[String: Any]])?.first else { return nil }
        for k in ["error", "detail", "err_msg", "message"] {
            if let s = o[k] as? String, !s.isEmpty { return s }
            if let d = o[k] as? [String: Any], let s = (d["message"] ?? d["msg"]) as? String, !s.isEmpty { return s }
        }
        return nil
    }

    /// "en", "it"… from "en-US", "eng", "english"…
    private static func code2(_ s: String?) -> String? {
        guard let s = s?.lowercased(), !s.isEmpty else { return nil }
        switch s {
        case "english", "eng": return "en"
        case "italian", "ita": return "it"
        default: return String(s.prefix(2))
        }
    }
}
