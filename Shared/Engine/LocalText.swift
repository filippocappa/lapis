import Foundation
import os

/// The text model on this Mac, for cleanup and meeting recaps when Groq isn't used (Only this Mac, no key,
/// offline) or is slow: Apple Intelligence, or a model you run yourself with Ollama, LM Studio, llama.cpp or
/// anything else that answers OpenAI's chat API. If your own model doesn't answer, Apple Intelligence does.
enum LocalText {
    enum Kind: String, CaseIterable, Identifiable {
        case apple, server
        var id: String { rawValue }
        var name: String { self == .apple ? "Apple Intelligence" : "Your own model" }
    }

    private static let log = Logger(subsystem: AppInfo.bundleID, category: "localtext")

    static var kind: Kind { Kind(rawValue: UserDefaults.standard.string(forKey: Prefs.Key.localText) ?? "") ?? .apple }
    static var usesServer: Bool { kind == .server && LocalServer.isSet }
    static var isAvailable: Bool { usesServer || MacModel.isAvailable }

    /// Loads the model while you talk, so the cleanup doesn't wait for it after you stop.
    static func prewarm() {
        if usesServer { LocalServer.prewarm() } else { MacModel.prewarm() }
    }

    /// The cleaned text, and whether it was fully formatted. Your own model gets Groq's whole prompt (style,
    /// tone, your words, "new line"), so it's `true`; Apple's model only punctuates. nil pastes it as heard.
    static func cleanup(_ raw: String, style: CleanupStyle, tone: Tone, vocabulary: [VocabHint],
                        appName: String?) async -> (text: String, formatted: Bool)? {
        if usesServer, let url = LocalServer.url {
            let started = Date()
            do {
                // The first request after a while loads the model, which can take a few seconds.
                let out = try await Groq.cleanup(raw, key: LocalServer.key, model: LocalServer.model, style: style, tone: tone,
                                                 vocabulary: vocabulary, appName: appName, server: url,
                                                 timeout: 30 + Double(raw.count) / 100)
                log.notice("cleanup on your own model in \(Date().timeIntervalSince(started), format: .fixed(precision: 2)) s")
                guard let text = Cleanup.accept(out, raw: raw) else {
                    log.notice("cleanup on your own model rejected, pasting as heard")
                    return nil
                }
                return (text, true)
            } catch {
                log.error("your own model failed, trying Apple Intelligence: \(error.localizedDescription, privacy: .public)")
            }
        }
        return await MacModel.cleanup(raw).map { ($0, false) }
    }
}

/// A model you run yourself, at an OpenAI-style address. Ollama's is http://localhost:11434/v1,
/// LM Studio's http://localhost:1234/v1.
enum LocalServer {
    static let defaultURL = "http://localhost:11434/v1"

    static var url: URL? {
        let s = (UserDefaults.standard.string(forKey: Prefs.Key.localServerURL) ?? "").trimmingCharacters(in: .whitespaces)
        return URL(string: s.isEmpty ? defaultURL : s).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil }
    }
    static var model: String {
        (UserDefaults.standard.string(forKey: Prefs.Key.localServerModel) ?? "").trimmingCharacters(in: .whitespaces)
    }
    /// Servers on your Mac don't ask for a key.
    static let key = ""
    static var isSet: Bool { url != nil && !model.isEmpty }

    /// The models the server has, for the Settings check.
    /// Also any OpenAI-style service's, with its `key`.
    static func models(at url: URL, key: String = "") async throws -> [String] {
        var req = URLRequest(url: url.appendingPathComponent("models"))
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.timeoutInterval = key.isEmpty ? 5 : 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ServiceError(message: "The server said \(code)", status: code) }
        struct R: Decodable { struct M: Decodable { let id: String }; let data: [M] }
        // Gemini names them "models/gemini-…", but is asked for them without the "models/".
        return try JSONDecoder().decode(R.self, from: data).data.map { $0.id.replacingOccurrences(of: "models/", with: "") }.sorted()
    }

    /// A one-word request, so the model is in memory by the time the dictation ends.
    /// Ollama keeps a model loaded for 5 minutes after the last request.
    private static var warmedAt = Date.distantPast
    static func prewarm() {
        guard let url, !model.isEmpty, Date().timeIntervalSince(warmedAt) > 240 else { return }
        warmedAt = Date()
        let model = model, key = key
        Task.detached {
            _ = try? await Groq.chat([["role": "user", "content": "Hi"]], key: key, model: model, maxTokens: 1,
                                     timeout: 60, server: url)
        }
    }
}
