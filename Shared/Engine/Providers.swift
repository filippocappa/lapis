import Foundation
import os

/// Where speech goes when it leaves the device, chosen in Settings → Services (the Mac's Engines). Groq is the
/// default, being free; the others are paid. On-device models (Parakeet, Whisper, Apple) are always the backup,
/// and "local" never sends audio.
enum SpeechService: String, CaseIterable, Identifiable, Sendable {
    case groq, openrouter, openai, elevenlabs, deepgram, assemblyai, local
    var id: String { rawValue }

    static var chosen: SpeechService {
        SpeechService(rawValue: UserDefaults.standard.string(forKey: Prefs.Key.speechEngine) ?? "") ?? .groq
    }

    /// The service to send speech to when it goes to the cloud, with its key: the chosen one, or Groq when the
    /// chosen one has no key yet (or is "local", which callers check through `Prefs.localOnly`). Nil when there's
    /// no key at all, or Groq's free limit is used up.
    static var cloud: SpeechCloud? {
        let chosen = chosen
        if chosen != .groq, chosen != .local, let key = chosen.key { return SpeechCloud(service: chosen, key: key) }
        guard let key = Keychain.groqKey, !GroqLimits.speechResting else { return nil }
        return SpeechCloud(service: .groq, key: key)
    }

    var name: String {
        switch self {
        case .groq: "Groq"
        case .openrouter: "OpenRouter"
        case .openai: "OpenAI"
        case .elevenlabs: "ElevenLabs"
        case .deepgram: "Deepgram"
        case .assemblyai: "AssemblyAI"
        case .local: "Only this device"
        }
    }

    /// One line for Settings.
    var blurb: String {
        switch self {
        case .groq: "Whisper, free within Groq's daily limit."
        case .openrouter: "Speech models from several companies, with one key. Paid by the hour."
        case .openai: "GPT Transcribe. Paid by the minute."
        case .elevenlabs: "Scribe, very accurate in many languages. Paid by the minute."
        case .deepgram: "Nova-3, quick, and keeps English and Italian in the same sentence. Paid by the minute."
        case .assemblyai: "Universal, accurate but slower: best for meetings and recordings. Paid by the hour."
        case .local: "Parakeet, Whisper or Apple's speech. The audio never leaves."
        }
    }

    /// The model in use, in a few words ("MAI Transcribe 2.5", "Whisper turbo"), for the services with a menu of them.
    var modelName: String? {
        switch self {
        case .openrouter:
            let id = (UserDefaults.standard.string(forKey: modelKey) ?? "").trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty else { return Self.openRouterModels[0].name.components(separatedBy: ",")[0] }
            return Self.openRouterModels.first { $0.id == id }?.name.components(separatedBy: ",")[0]
                ?? id.components(separatedBy: "/").last
        case .groq:
            return Groq.speechModelInUse == "whisper-large-v3" ? "Whisper large v3" : "Whisper turbo"
        default:
            return nil
        }
    }

    var account: String? {
        switch self {
        case .groq: "groq-api-key"
        case .openrouter: TextService.openrouter.account
        case .openai: TextService.openai.account
        case .elevenlabs: "elevenlabs-api-key"
        case .deepgram: "deepgram-api-key"
        case .assemblyai: "assemblyai-api-key"
        case .local: nil
        }
    }

    var key: String? { account.flatMap(Keychain.key) }

    /// Where to get a key.
    var console: URL? {
        switch self {
        case .groq: URL(string: "https://console.groq.com/keys")
        case .openrouter: TextService.openrouter.console
        case .openai: TextService.openai.console
        case .elevenlabs: URL(string: "https://elevenlabs.io/app/settings/api-keys")
        case .deepgram: URL(string: "https://console.deepgram.com")
        case .assemblyai: URL(string: "https://www.assemblyai.com/dashboard/api-keys")
        case .local: nil
        }
    }

    var keyHint: String {
        switch self {
        case .groq: "starts with gsk_"
        case .openai: "starts with sk-"
        case .openrouter: TextService.openrouter.keyHint
        case .elevenlabs: "starts with sk_"
        default: ""
        }
    }

    var defaultModel: String {
        switch self {
        case .groq: Groq.speechModel
        case .openrouter: "microsoft/mai-transcribe-2.5"
        case .openai: "gpt-transcribe"
        case .elevenlabs: "scribe_v2"
        case .deepgram: "nova-3"
        case .assemblyai: "assemblyai-stt-3-7"
        case .local: ""
        }
    }

    /// OpenRouter's speech models offered in Settings, best first by our tests (4 Dec 2026, meetings in English
    /// and Italian): id, the name shown, OpenRouter's price for an hour of audio, and what our tests found.
    struct OpenRouterModel {
        let id: String
        let name: String
        let price: String
        let note: String
    }

    static let openRouterModels: [OpenRouterModel] = [
        .init(id: "microsoft/mai-transcribe-2.5", name: "MAI Transcribe 2.5, Microsoft", price: "$0.10 an hour",
              note: "The most accurate in our tests on your own voice and in Italian, close to the best in English, and fast: about a second for 30 s of talk."),
        .init(id: "elevenlabs/scribe-v2", name: "Scribe v2, ElevenLabs", price: "$0.22 an hour",
              note: "As good as MAI in Italian, a little behind in English. Twice the price."),
        .init(id: "nvidia/nemotron-3.5-transcribe", name: "Nemotron 3.5, NVIDIA", price: "$0.06 an hour",
              note: "The best in English in our tests, a little behind MAI in Italian, and on your own voice it missed more names. Fast and the cheapest."),
    ]

    /// The model asked for, which Settings can change (Groq's under its old hidden `speechModel` name).
    var modelKey: String { self == .groq ? "speechModel" : "speechModel.\(rawValue)" }
    var model: String {
        let m = (UserDefaults.standard.string(forKey: modelKey) ?? "").trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? defaultModel : m
    }
}

/// A speech service with its key.
struct SpeechCloud: Sendable {
    let service: SpeechService
    let key: String
}

/// Who cleans up dictation and writes recaps, names and follow-ups, chosen in Settings → Services. Each has a
/// fast model (cleanup, commands) and a main one (recaps, names, follow-ups). "local" is Apple Intelligence or
/// your own model (LocalText).
enum TextService: String, CaseIterable, Identifiable, Sendable {
    case groq, claude, openai, gemini, openrouter, mistral, local
    var id: String { rawValue }

    static var chosen: TextService {
        TextService(rawValue: UserDefaults.standard.string(forKey: Prefs.Key.textService) ?? "") ?? .groq
    }

    /// The service picked for recaps, names, follow-ups, Ask and ⌥⌥, when it isn't the cleanup one: say Claude on
    /// its own key for its monthly credit, with cleanup on a cheap fast model elsewhere. Nil is "the same".
    static var recapChoice: TextService? {
        guard let s = TextService(rawValue: UserDefaults.standard.string(forKey: Prefs.Key.recapService) ?? ""),
              s != .local, s != chosen else { return nil }
        return s
    }

    /// Who does a job of that size: recaps can have their own service; with text kept on the device, nothing else.
    static func chosen(_ size: Chat.Size) -> TextService {
        size == .main && !staysHere ? recapChoice ?? chosen : chosen
    }

    /// Text stays on this device: no Groq, no Claude, no other service (unless nothing here can do it).
    static var staysHere: Bool { chosen == .local }

    var name: String {
        switch self {
        case .groq: "Groq"
        case .claude: "Claude"
        case .openai: "OpenAI"
        case .gemini: "Gemini"
        case .openrouter: "OpenRouter"
        case .mistral: "Mistral"
        case .local: "On this device"
        }
    }

    var blurb: String {
        switch self {
        case .groq: "Quick open models, free within Groq's daily limit."
        case .claude: "Anthropic's Haiku for cleanup, Sonnet for recaps and names. Paid, with any monthly credit your account has."
        case .openai: "GPT-6 Luna for cleanup, GPT-6.2 Sol for recaps. Paid."
        case .gemini: "Google's Flash models, quick and cheap. Paid, with a free tier."
        case .openrouter: "One key for models from every company. Paid."
        case .mistral: "Mistral Small and Medium, from Europe. Paid, with a free tier."
        case .local: "Apple Intelligence, or a model you run yourself. Nothing leaves."
        }
    }

    var account: String? {
        switch self {
        case .groq: "groq-api-key"
        case .claude: "anthropic-api-key"
        case .openai: "openai-api-key"
        case .gemini: "gemini-api-key"
        case .openrouter: "openrouter-api-key"
        case .mistral: "mistral-api-key"
        case .local: nil
        }
    }

    var key: String? { account.flatMap(Keychain.key) }

    var console: URL? {
        switch self {
        case .groq: URL(string: "https://console.groq.com/keys")
        case .claude: URL(string: "https://platform.claude.com/settings/keys")
        case .openai: URL(string: "https://platform.openai.com/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .openrouter: URL(string: "https://openrouter.ai/settings/keys")
        case .mistral: URL(string: "https://console.mistral.ai/api-keys")
        case .local: nil
        }
    }

    var keyHint: String {
        switch self {
        case .groq: "starts with gsk_"
        case .claude: "starts with sk-ant-"
        case .openai: "starts with sk-"
        case .gemini: "starts with AIza"
        case .openrouter: "starts with sk-or-"
        default: ""
        }
    }

    /// The OpenAI-style address, for the ones that have one.
    var base: URL? {
        switch self {
        case .groq: Groq.base
        case .openai: URL(string: "https://api.openai.com/v1")
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")
        case .openrouter: URL(string: "https://openrouter.ai/api/v1")
        case .mistral: URL(string: "https://api.mistral.ai/v1")
        case .claude, .local: nil
        }
    }

    /// Reads a long meeting in one go (Ask, recaps without parts).
    var readsLong: Bool { self != .groq && self != .local }

    func defaultModel(_ size: Chat.Size) -> String {
        switch (self, size) {
        case (.groq, .fast): Prefs.defaultCleanupModel
        case (.groq, .main): Prefs.defaultRecapModel
        case (.claude, .fast): Claude.fastModel
        // Sonnet: as good as Opus on names and recaps in our tests, and two or three times quicker.
        case (.claude, .main): "claude-sonnet-5-5"
        case (.openai, .fast): "gpt-6-luna"
        case (.openai, .main): "gpt-6.2-sol"
        case (.gemini, .fast): "gemini-3.5-flash-lite"
        case (.gemini, .main): "gemini-3.8-flash"
        case (.openrouter, .fast): "google/gemini-3.5-flash-lite"
        // Cleanup on a fast, cheap model; recaps, names and ⌥⌥ on Claude through the same key: in our tests it wrote
        // fuller recaps in a third of the time (18 s for an hour, against Gemini's 56), and saw the screen in 2 s.
        case (.openrouter, .main): "anthropic/claude-sonnet-5.5"
        case (.mistral, .fast): "mistral-small-latest"
        case (.mistral, .main): "mistral-medium-latest"
        case (.local, _): LocalServer.model
        }
    }

    /// Groq keeps its old settings (`cleanupModel`, `recapModel`); the others `model.<service>.fast|main`.
    func modelKey(_ size: Chat.Size) -> String {
        switch self {
        case .groq: size == .fast ? Prefs.Key.cleanupModel : Prefs.Key.recapModel
        case .local: Prefs.Key.localServerModel
        default: "model.\(rawValue).\(size == .fast ? "fast" : "main")"
        }
    }

    func model(_ size: Chat.Size) -> String {
        let m = (UserDefaults.standard.string(forKey: modelKey(size)) ?? "").trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? defaultModel(size) : m
    }
}

/// One chat request, to whichever service: the same messages (system, example turns, the last turn) for all.
enum Chat {
    enum Size: Sendable { case fast, main }

    /// A service with its key and model, ready to ask.
    struct Target {
        let service: TextService
        let key: String
        let model: String
        let size: Size
        /// Your own model's address, when `service` is `.local`.
        var server: URL?

        var name: String { service == .local ? "your own model" : service.name }

        /// Long transcripts are summarised in parts this big: on Groq, for its per-minute token cap; your own model
        /// often has a small window; the others read a whole meeting.
        var partSize: Int { service == .groq ? 14_000 : service == .local ? 6_000 : 60_000 }
        /// Between parts, for Groq's per-minute cap.
        var pause: Duration { service == .groq ? .seconds(62) : .zero }
        /// How long one long request may take.
        var longTimeout: TimeInterval { service == .groq ? 60 : 180 }

        /// Whether it can look at a picture: every service but Groq and your own model.
        var seesImages: Bool { service != .groq && service != .local }

        /// The service's answer. `json` asks for a JSON object; `schema` is its shape (Claude follows it exactly,
        /// the others get it in the prompt). `images` (JPEG) go with the last turn, to the services that see them.
        func send(_ messages: [[String: String]], maxTokens: Int, timeout: TimeInterval, json: Bool = false,
                  schema: [String: Any]? = nil, images: [Data] = [], what: String = "chat") async throws -> String {
            var messages = messages
            if let schema, service != .claude, let i = messages.lastIndex(where: { $0["role"] == "user" }) {
                let shape = String(decoding: (try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
                messages[i]["content", default: ""] += "\n\nAnswer with JSON only, matching this JSON schema:\n" + shape
            }
            let json = json || schema != nil
            switch service {
            case .groq:
                return try await Groq.chat(messages, key: key, model: model, maxTokens: maxTokens, timeout: timeout, json: json)
            case .local:
                guard let server else { throw ServiceError(message: "Your own model isn't set up", status: 0) }
                return try await Groq.chat(messages, key: key, model: model, maxTokens: maxTokens, timeout: timeout,
                                           json: json, server: server)
            case .claude:
                return try await claude(messages, maxTokens: maxTokens, timeout: timeout, schema: json ? schema : nil,
                                        images: images, what: what)
            case .openai, .gemini, .openrouter, .mistral:
                guard let base = service.base else { throw ServiceError(message: "No address for \(service.name)", status: 0) }
                var turns: [[String: Any]] = messages
                // A picture rides with the last turn, as the OpenAI-style "image_url" every one of these reads.
                if !images.isEmpty, let i = messages.lastIndex(where: { $0["role"] == "user" }) {
                    turns[i]["content"] = [["type": "text", "text": messages[i]["content"] ?? ""]] + images.map {
                        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]
                    }
                }
                var payload: [String: Any] = ["model": model, "messages": turns]
                switch service {
                case .openai:
                    // GPT-6 takes no temperature, and thinks unless told not to.
                    payload["max_completion_tokens"] = maxTokens
                    payload["reasoning_effort"] = size == .fast ? "none" : "low"
                case .gemini:
                    // Gemini 3 always thinks a little; "low" keeps it short.
                    payload["max_tokens"] = maxTokens
                    payload["reasoning_effort"] = "low"
                default:
                    payload["max_tokens"] = maxTokens
                    payload["temperature"] = 0
                }
                if json { payload["response_format"] = ["type": "json_object"] }
                let headers = service == .openrouter ? ["X-Title": AppInfo.name, "HTTP-Referer": "https://github.com/filippocappa/verbatim"] : [:]
                let started = Date()
                let text = try await Groq.localChat(payload, key: key, server: base, headers: headers, name: service.name, timeout: timeout)
                Chat.log.notice("\(service.rawValue, privacy: .public) \(what, privacy: .public): \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
                return text
            }
        }

        /// Claude takes one message: the system prompt, with any example turns added to it, and the last turn.
        private func claude(_ messages: [[String: String]], maxTokens: Int, timeout: TimeInterval,
                            schema: [String: Any]?, images: [Data] = [], what: String) async throws -> String {
            var system = messages.filter { $0["role"] == "system" }.compactMap { $0["content"] }.joined(separator: "\n\n")
            let turns = messages.filter { $0["role"] != "system" }
            let examples = stride(from: 0, to: turns.count - 2, by: 2).map {
                "<example>\n<said>\(turns[$0]["content"] ?? "")</said>\n<reply>\(turns[$0 + 1]["content"] ?? "")</reply>\n</example>"
            }
            if !examples.isEmpty { system += "\n\nExamples:\n" + examples.joined(separator: "\n") }
            let fast = size == .fast
            // Haiku answers straight away; Opus can't turn thinking off, so it thinks a little.
            return try await Claude.send(turns.last?["content"] ?? "", system: system.isEmpty ? nil : system, images: images, key: key,
                                         model: model, effort: fast ? "low" : "medium", thinking: !(fast && model.contains("haiku")),
                                         schema: schema, maxTokens: maxTokens, timeout: max(timeout, 20), what: what)
        }
    }

    fileprivate static let log = Logger(subsystem: AppInfo.bundleID, category: "chat")

    /// The chosen service, when it's a cloud one with a key (and, for Groq, its limit isn't used up). Recaps go to
    /// their own service when one is picked, or to the cleanup one while it has no key.
    static func chosen(_ size: Size) -> Target? {
        guard !TextService.staysHere else { return nil }
        if let t = target(TextService.chosen(size), size) { return t }
        return target(TextService.chosen, size)
    }

    /// `service` with its key and model, or nil without a key (or Groq resting).
    static func target(_ service: TextService, _ size: Size) -> Target? {
        if service == .local {
            guard LocalText.usesServer, let url = LocalServer.url, !LocalServer.model.isEmpty else { return nil }
            return Target(service: .local, key: LocalServer.key, model: LocalServer.model, size: size, server: url)
        }
        guard let key = service.key else { return nil }
        let model = service.model(size)
        if service == .groq, GroqLimits.restingUntil(model) != nil { return nil }
        return Target(service: service, key: key, model: model, size: size)
    }

    /// Who to ask, in order: the chosen service, then Groq, then your own model. With "On this device" chosen,
    /// only your own model (Apple Intelligence, which isn't a chat service, comes after in each caller).
    static func chain(_ size: Size) -> [Target] {
        var out: [Target] = []
        if !TextService.staysHere {
            if let t = chosen(size) { out.append(t) }
            // Recaps on their own service fall back to the cleanup one, then to Groq.
            if size == .main, TextService.recapChoice != nil, !out.contains(where: { $0.service == TextService.chosen }),
               let t = target(TextService.chosen, size) { out.append(t) }
            if !out.contains(where: { $0.service == .groq }), let t = target(.groq, size) { out.append(t) }
        }
        if let t = target(.local, size) { out.append(t) }
        return out
    }

    /// Claude, when it's the service for recaps: its own way of asking (structured output, effort, the screen as a
    /// picture) for names, follow-ups, Ask and ⌥⌥. Otherwise these go to the recap service like the recap itself.
    static var claude: Target? {
        guard !TextService.staysHere, TextService.chosen(.main) == .claude else { return nil }
        return target(.claude, .main)
    }

    /// Checks a key with the cheapest request each service has.
    static func validate(_ account: String, key: String) async -> Result<Void, Error> {
        if account == TextService.claude.account { return await Claude.validate(key: key) }
        if account == TextService.groq.account { return await Groq.validate(key: key) }
        var req: URLRequest
        switch account {
        case SpeechService.elevenlabs.account:
            req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/user")!)
            req.setValue(key, forHTTPHeaderField: "xi-api-key")
        case SpeechService.deepgram.account:
            req = URLRequest(url: URL(string: "https://api.deepgram.com/v1/projects")!)
            req.setValue("Token \(key)", forHTTPHeaderField: "Authorization")
        case SpeechService.assemblyai.account:
            req = URLRequest(url: URL(string: "https://api.assemblyai.com/v2/transcript?limit=1")!)
            req.setValue(key, forHTTPHeaderField: "Authorization")
        case TextService.openrouter.account:
            // Its model list is public, so it says nothing about the key.
            req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/key")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        default:
            guard let service = TextService.allCases.first(where: { $0.account == account }), let base = service.base else {
                return .failure(ServiceError(message: "Unknown service", status: 0))
            }
            req = URLRequest(url: base.appendingPathComponent("models"))
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        req.timeoutInterval = 15
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return .success(()) }
            // An ElevenLabs key can be limited to Speech to Text: it's real, it just can't read the account.
            if account == SpeechService.elevenlabs.account, code == 401 || code == 403,
               String(decoding: data, as: UTF8.self).contains("missing_permissions") { return .success(()) }
            if code == 401 || code == 403 { return .failure(ServiceError(message: "That key doesn't work.", status: code)) }
            return .failure(ServiceError(message: CloudSpeech.errorMessage(data) ?? "The service answered \(code).", status: code))
        } catch {
            return .failure(error)
        }
    }

    /// The models a service has, for picking one in Settings.
    static func models(_ service: TextService, key: String) async throws -> [String] {
        guard let base = service.base else { return [] }
        return try await LocalServer.models(at: base, key: key)
    }
}

extension Chat {
    /// `messages` to each of `targets` in turn until one answers.
    static func ask(_ targets: [Target], _ messages: [[String: String]], maxTokens: Int, timeout: TimeInterval,
                    json: Bool = false, schema: [String: Any]? = nil, what: String) async throws -> String {
        var failure: Error = ServiceError(message: "No service to ask: add a key in Settings", status: 0)
        for t in targets {
            do {
                return try await t.send(messages, maxTokens: maxTokens, timeout: timeout, json: json, schema: schema, what: what)
            } catch {
                if Task.isCancelled { throw error }
                log.error("\(t.service.rawValue, privacy: .public) \(what, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                failure = error
            }
        }
        throw failure
    }
}

/// How the history and the notes name the engine that heard a dictation or a meeting.
enum EngineName {
    static func of(_ engine: String, device: String) -> String {
        if let s = SpeechService(rawValue: engine), s != .local { return s.name + " cloud" }
        switch engine {
        case "parakeet": return "Parakeet, on \(device)"
        case "whisper": return "Whisper, on \(device)"
        default: return "Apple, on \(device)"
        }
    }
}
