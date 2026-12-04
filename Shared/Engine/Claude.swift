import Foundation
import os

/// Claude, used once per meeting after the call: it reads the whole transcript, says which names were
/// misheard ("Randy Givens" → "Randy Giveans") and, when the voices were told apart, who "Person 1",
/// "Person 2"… are. It only returns those, so an hour costs about $0.10.
enum Claude {
    static let model = "claude-opus-5-5"
    /// For quick jobs when Groq can't: commands, translating. About $0.0002 each.
    static let fastModel = "claude-haiku-5-5"
    private static let url = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    struct Fix: Decodable, Equatable {
        let heard: String
        let correct: String
    }

    /// "Person 2" is "Sara Bianchi". `name` is empty when there's no clue. `sure` is false for a guess from a
    /// clue ("come ha detto Luca"), which the note shows as "Luca?" until it's confirmed.
    struct Speaker: Decodable, Equatable {
        let label: String
        let name: String
        var sure: Bool? = true

        /// As the note shows it: "Luca", or "Luca?" for a guess.
        var shown: String { sure == false ? name + "?" : name }
    }

    struct Review: Decodable {
        let fixes: [Fix]
        let speakers: [Speaker]
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The names that were misheard in `transcript`, and who each of `labels` ("Person 1"…) is.
    /// `names` are spellings known to be right (the people in the call and the Dictionary); `people` are
    /// the people known to be in the call, besides the one recording.
    /// `inRoom`: recorded in a room, so the person recording is one of the labels rather than "You";
    /// `recorder` is their name, when it's known.
    static func review(transcript: String, title: String, names: [String], labels: [String], people: [String],
                       inRoom: Bool = false, recorder: String? = nil, key: String, model: String = model) async throws -> Review {
        let (prompt, schema) = reviewPrompt(transcript: transcript, title: title, names: names, labels: labels,
                                            people: people, inRoom: inRoom, recorder: recorder)
        let text = try await send(prompt, key: key, model: model, effort: "medium", schema: schema, maxTokens: 16000, what: "names")
        return try decodeReview(text, labels: labels)
    }

    /// The same, asked of any other model that answers in JSON (Groq, OpenAI…), for when there's no Claude key.
    static func reviewPrompt(transcript: String, title: String, names: [String], labels: [String], people: [String],
                             inRoom: Bool, recorder: String?) -> (prompt: String, schema: [String: Any]) {
        let known = names.isEmpty ? "" : "\nNames and words known to be spelled right:\n" + names.joined(separator: "\n") + "\n"
        var who = ""
        if !labels.isEmpty {
            let list = people.isEmpty ? "The names of the people in the call aren't known."
                : "The other people in the call: " + people.joined(separator: ", ") + "."
            let voices: String
            if inRoom {
                let me = recorder.map { "\($0) who recorded it" } ?? "the person who recorded it"
                voices = "It was recorded in a room, so every voice, including \(me), was told apart by sound and " +
                    "labelled \(labels.joined(separator: ", ")). One of them is probably \(recorder ?? "whoever recorded it"), " +
                    "but name a voice \(recorder ?? "that way") only when someone in the transcript calls it by that name, " +
                    "as for anyone else. Speaking first, most, or running the meeting is no clue."
            } else {
                voices = "\"You\" is the person who recorded the call. The other voices were told apart by sound and " +
                    "labelled \(labels.joined(separator: ", "))."
            }
            who = """

            \(voices) \(list) For each label, say who it is.
            Sure (sure: true) only when the transcript makes it clear: someone calls them by name and they answer, \
            they introduce themselves, they're asked something by name and reply.
            A guess (sure: false) when there's a good clue but no proof: a voice is thanked or praised by name \
            ("bravo Luca", "grazie Marco"); someone says "I agree with Luca" or "as Luca said" right after one \
            voice made the point (that voice is Luca, not the one agreeing); a question is put to someone by name ("Marco, did we…?") \
            and the next voice answers it (that voice is Marco); the others talk to that voice by name. A guess is \
            shown to the user with a question mark to confirm, so a wrong guess costs little: whenever a name is \
            said in the meeting, work out which voice it most likely belongs to and give that guess.
            Prefer the names in the list. Two labels can be the same person, but don't give two labels the same \
            name unless they surely are. With no clue at all, leave the name empty.

            """
        }
        let prompt = """
        This is the transcript of a meeting called "\(title)", written by a speech recognizer. It often mishears \
        names: people, companies, products, places, and technical terms.
        \(known)
        Find the names in the transcript that were misheard and give the right spelling. Use the list above, the \
        context of the meeting, and what you know (well-known companies, products, places). Only include a fix \
        when you're confident. Copy "heard" exactly as it is written in the transcript, so it can be found and \
        replaced. Leave ordinary words alone, and never change the meaning. If nothing needs fixing, return no fixes.
        \(who)
        <transcript>
        \(transcript)
        </transcript>
        """
        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "speakers": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": ["label": ["type": "string"], "name": ["type": "string"], "sure": ["type": "boolean"]],
                        "required": ["label", "name", "sure"],
                        "additionalProperties": false,
                    ],
                ],
                "fixes": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": ["heard": ["type": "string"], "correct": ["type": "string"]],
                        "required": ["heard", "correct"],
                        "additionalProperties": false,
                    ],
                ],
            ],
            "required": ["fixes", "speakers"],
            "additionalProperties": false,
        ]
        return (prompt, schema)
    }

    /// The review's answer, without empty names, "You", or labels that weren't asked about.
    static func decodeReview(_ text: String, labels: [String]) throws -> Review {
        let review = try JSONDecoder().decode(Review.self, from: Data(text.utf8))
        let name = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines.union(["?"])) }
        return Review(fixes: review.fixes.filter { !$0.heard.isEmpty && $0.heard != $0.correct },
                      speakers: review.speakers.filter { labels.contains($0.label) && !name($0.name).isEmpty
                          && name($0.name).lowercased() != "you" }
                          .map { Speaker(label: $0.label, name: name($0.name), sure: $0.sure ?? true) })
    }

    /// One request; returns the text of the answer (JSON when there's a `schema`).
    /// `thinking: false` answers straight away; Haiku accepts it at effort high or below, Opus 5.5 doesn't.
    static func send(_ prompt: String, system: String? = nil, images: [Data] = [], key: String, model: String = model,
                     effort: String, thinking: Bool = true, schema: [String: Any]? = nil, maxTokens: Int,
                     timeout: TimeInterval = 180, what: String) async throws -> String {
        var output: [String: Any] = ["effort": effort]
        if let schema { output["format"] = ["type": "json_schema", "schema": schema] }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "output_config": output,
            "messages": [["role": "user", "content": images.map { image -> [String: Any] in
                ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image.base64EncodedString()]]
            } + [["type": "text", "text": prompt]]]],
        ]
        if let system { body["system"] = system }
        if !thinking { body["thinking"] = ["type": "disabled"] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.timeoutInterval = timeout
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let request = req
        let (data, resp) = try await withDeadline(timeout) { try await URLSession.shared.data(for: request) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure(message: errorMessage(data) ?? "Claude didn't answer (\(code))") }

        struct Reply: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            struct Usage: Decodable { let input_tokens: Int; let output_tokens: Int }
            let content: [Block]
            let stop_reason: String?
            let usage: Usage?
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if let u = reply.usage {
            log.notice("claude \(what, privacy: .public): \(u.input_tokens) in, \(u.output_tokens) out, \(Date().timeIntervalSince(started), format: .fixed(precision: 1)) s")
        }
        guard reply.stop_reason != "refusal", reply.stop_reason != "max_tokens",
              let text = reply.content.last(where: { $0.type == "text" })?.text
        else { throw Failure(message: "Claude didn't finish (\(reply.stop_reason ?? "no reason"))") }
        return text
    }

    /// Checks a key with a tiny request.
    static func validate(key: String) async -> Result<Void, Error> {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.timeoutInterval = 30
        let body: [String: Any] = ["model": "claude-haiku-5-5", "max_tokens": 16,
                                   "messages": [["role": "user", "content": "Say ok."]]]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return .success(()) }
            return .failure(Failure(message: code == 401 ? "That key doesn't work." : errorMessage(data) ?? "Claude answered \(code)."))
        } catch {
            return .failure(error)
        }
    }

    private static func errorMessage(_ data: Data) -> String? {
        struct E: Decodable { struct Inner: Decodable { let message: String }; let error: Inner }
        return (try? JSONDecoder().decode(E.self, from: data))?.error.message
    }

    /// Puts the fixes into a piece of text, whole words only.
    static func apply(_ fixes: [Fix], to text: String) -> String {
        var out = text
        for f in fixes {
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: f.heard) + "(?![\\p{L}\\p{N}])"
            out = out.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: f.correct),
                                           options: .regularExpression)
        }
        return out
    }
}
