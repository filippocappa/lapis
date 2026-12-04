import Foundation

/// Changing text by saying what to change ("more formal", "in English", "drop the last sentence"): the Mac's
/// ⌥⌥ on a selection, and the wand on the iPhone keyboard for the last dictation. Always a service (Groq, Claude…):
/// nothing on the device does this well enough.
enum TextEdit {
    static let prompt = """
    You edit text for the user. You get a piece of text and a spoken instruction, in English or Italian. Apply the instruction to the text and reply with the result only: no quotes, no tags, no explanation.
    - Keep the text's language unless the instruction asks for a translation.
    - Keep line breaks, lists and formatting unless the instruction asks to change them.
    - If the instruction is a question about the text, reply with the answer only.
    """

    /// `saved`: the user's saved commands, one "- "name": instruction" line each (the Mac's ⌥⌥ commands).
    static func rewrite(_ text: String, instruction: String, saved: String = "") async throws -> String {
        let system = saved.isEmpty ? prompt : prompt + """

        The user has saved commands. If the instruction is one of these names, or sounds like one, follow the saved instruction instead (plus anything said after the name):
        \(saved)
        """
        let messages = [
            ["role": "system", "content": system],
            ["role": "user", "content": "<text>\n\(text)\n</text>\n<instruction>\n\(instruction)\n</instruction>"],
        ]
        var out = try await ask(messages, maxTokens: text.count + 1200, timeout: 20, what: "rewrite")
        out = out.replacingOccurrences(of: "<text>", with: "").replacingOccurrences(of: "</text>", with: "")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Who answers, in order: the chosen service, then Groq, then Claude's Haiku (it costs a little per request).
    /// With "On this device" for text only Groq: nothing on the device does commands.
    static var targets: [Chat.Target] {
        if TextService.staysHere { return Chat.target(.groq, .fast).map { [$0] } ?? [] }
        var out = Chat.chain(.fast).filter { $0.service != .local }
        if !out.contains(where: { $0.service == .claude }), let claude = Chat.target(.claude, .fast) { out.append(claude) }
        return out
    }

    /// Why it can't run right now ("needs a key…"), or nil when it can.
    static var unavailable: String? {
        if !targets.isEmpty { return nil }
        if Keychain.groqKey != nil, let until = GroqLimits.restingUntil(Prefs.cleanupModel) {
            return ServiceError.resting(until: until).message + (Keychain.claudeKey == nil ? ". A Claude key in Settings would take over." : "")
        }
        return "needs a key for Groq, Claude or another service in Settings"
    }

    /// Each of `targets` in turn until one answers. `schema` asks for JSON: Claude's structured output, the
    /// others' JSON mode with the schema in the prompt.
    static func ask(_ messages: [[String: String]], maxTokens: Int, timeout: TimeInterval,
                    schema: [String: Any]? = nil, what: String) async throws -> String {
        let targets = targets
        if targets.isEmpty {
            if Keychain.groqKey != nil, let until = GroqLimits.restingUntil(Prefs.cleanupModel) { throw ServiceError.resting(until: until) }
            throw Claude.Failure(message: "This needs a key for Groq, Claude or another service")
        }
        return try await Chat.ask(targets, messages, maxTokens: maxTokens, timeout: timeout, schema: schema, what: what)
    }
}
