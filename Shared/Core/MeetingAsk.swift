import Foundation
import os

/// "What did we decide about pricing?" across every meeting, answered by Claude (or the chosen service, when it
/// reads long texts: OpenAI, Gemini, OpenRouter, Mistral) with links to the meetings.
///
/// No index or embeddings: when everything fits in one request, Claude reads it all. When it doesn't, Claude
/// first reads every recap plus the lines a word search found, picks the meetings it needs, and then reads
/// those transcripts in full to answer.
enum MeetingAsk {
    struct Answer {
        /// Markdown as the model wrote it. A moment is cited as `[12:34](meeting:3@12:34)`, a whole meeting as
        /// `[Launch plan, 3 Nov](meeting:3)`: numbers index into `meetings`.
        let text: String
        let meetings: [MeetingFile]
        /// The meetings it read in full, in the order Claude picked them.
        let read: [MeetingFile]
        /// `text` with each moment as a numbered mark, `[2](cite:2)`, after its fact.
        let shown: String
        /// The moments the marks stand for, by number.
        let sources: [Source]
        /// Meetings the answer names as a whole, not at a moment.
        let named: [MeetingFile]

        init(text: String, meetings: [MeetingFile], read: [MeetingFile]) {
            self.text = text
            self.meetings = meetings
            self.read = read
            (shown, sources, named) = MeetingAsk.cite(text, meetings: meetings)
        }

        /// The meetings the answer comes from, in the order they first come up.
        var cited: [MeetingFile] {
            var out: [MeetingFile] = []
            for m in sources.map(\.meeting) + named where !out.contains(m) { out.append(m) }
            return out
        }

        func source(_ number: Int) -> Source? { sources.first { $0.number == number } }
    }

    /// A moment an answer comes from: the transcript line that was cited, with the sentence of it that backs the fact.
    struct Source: Identifiable {
        let number: Int
        let meeting: MeetingFile
        /// When the line starts, as the notes write it ("12:34"); nil when the moment couldn't be found and the
        /// mark points at the whole meeting.
        let time: String?
        let speaker: String?
        let quote: String?
        var id: Int { number }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private static let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")
    /// About 75,000 tokens: everything goes in one request below this.
    private static var oneGo: Int {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "askOneGo") != nil { return UserDefaults.standard.integer(forKey: "askOneGo") }
        #endif
        return 300_000
    }
    /// How much of the transcripts Claude reads in the second step.
    private static let readBudget = 240_000

    static func answer(_ question: String, in meetings: [MeetingFile] = MeetingFile.all()) async throws -> Answer {
        guard !TextService.staysHere else {
            throw Failure(errorDescription: "Asking sends your meetings to a service, so it's off while text stays on this device.")
        }
        guard let target = Chat.claude ?? Chat.chosen(.main).flatMap({ $0.service.readsLong ? $0 : nil }) else {
            throw Failure(errorDescription: "Asking needs a service that reads long texts: Claude, OpenAI, Gemini, OpenRouter or Mistral, in Settings → Services.")
        }
        guard !meetings.isEmpty else { throw Failure(errorDescription: "There are no meetings yet.") }

        let bodies = meetings.map(body)
        var picked: [Int]
        if bodies.reduce(0, { $0 + $1.count }) <= oneGo {
            picked = Array(meetings.indices)
        } else {
            picked = try await pick(question, meetings: meetings, target)
        }
        // Newest first within the budget, so a long old meeting can't crowd out the rest.
        var read: [Int] = []
        var used = 0
        for i in picked where used + min(bodies[i].count, readBudget / 2) <= readBudget || read.isEmpty {
            read.append(i)
            used += min(bodies[i].count, readBudget / 2)
        }
        log.notice("ask: reading \(read.count) of \(meetings.count) meetings in full")

        let today = Date.now.formatted(date: .complete, time: .omitted)
        let full = read.map { i in
            "<meeting number=\"\(i)\" title=\"\(meetings[i].title)\" date=\"\(date(meetings[i]))\">\n\(String(bodies[i].prefix(readBudget / 2)))\n</meeting>"
        }.joined(separator: "\n\n")
        let others = meetings.indices.filter { !read.contains($0) }
        let recaps = others.isEmpty ? "" : "\n\nThe other meetings, recaps only:\n\n" + overview(meetings, only: others, question: question, budget: 60_000)
        let prompt = """
        Today is \(today). These are notes and transcripts of my meetings. "You" in a transcript is me.

        \(full)\(recaps)

        My question: \(question)
        """
        let one = meetings.count == 1
        let example = one ? "0" : "12"
        let system = """
        You answer questions about the user's \(one ? "meeting" : "meetings"), from what's given. Be short and direct, like a \
        colleague who was there: the answer first, then only the details that matter. Use plain words, no \
        headings. Bullet points only for a list of several things.
        Back each fact with the moment it was said: right after it, a link whose text is the time and whose \
        address is the meeting's number, @, and that time, like [12:34](meeting:\(example)@12:34). Use the time written \
        at the start of the transcript line it comes from, never one you work out. Two moments are two links side \
        by side. \(one ? "" : "When a fact comes only from a recap, with no transcript line to point at, link the meeting by name instead, like [Launch plan, 3 Nov](meeting:12). ")\
        Don't list the sources at the end: the links are enough. Never write a meeting's number in the text (it's only \
        for the links): call a meeting by its title or date. Say who said or decided it when the transcript shows it.
        If the \(one ? "meeting doesn't" : "meetings don't") answer the question, say so in one sentence; never guess. \
        Answer in the language of the question.
        """
        let text = try await send(target, prompt, system: system, effort: "medium", maxTokens: 8000, what: "ask")
        return Answer(text: text.trimmingCharacters(in: .whitespacesAndNewlines), meetings: meetings, read: read.map { meetings[$0] })
    }

    /// Step one, for when there's too much to read: the recaps and the word-search hits, and Claude says which
    /// meetings to open.
    private static func pick(_ question: String, meetings: [MeetingFile], _ target: Chat.Target) async throws -> [Int] {
        let prompt = """
        Today is \(Date.now.formatted(date: .complete, time: .omitted)). Below are my meetings, newest first: each \
        with its number, title, date, recap, and the lines of its transcript that contain words from my question.

        \(overview(meetings, only: Array(meetings.indices), question: question, budget: 280_000))

        My question: \(question)

        Which meetings' full transcripts should be read to answer it well? Up to 8, the most useful first. \
        Include a meeting when it might help, but leave out ones that clearly don't. If the question is about \
        the latest meeting or a date, pick by date.
        """
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["meetings": ["type": "array", "items": ["type": "integer"]]],
            "required": ["meetings"],
            "additionalProperties": false,
        ]
        struct Pick: Decodable { let meetings: [Int] }
        let text = try await send(target, prompt, effort: "low", schema: schema, maxTokens: 4000, what: "ask pick")
        let ids = try JSONDecoder().decode(Pick.self, from: Data(text.utf8)).meetings
        var seen = Set<Int>()
        return ids.filter { meetings.indices.contains($0) && seen.insert($0).inserted }
    }

    /// Claude as before; the others through their chat, the schema in the prompt.
    private static func send(_ target: Chat.Target, _ prompt: String, system: String? = nil, effort: String,
                             schema: [String: Any]? = nil, maxTokens: Int, what: String) async throws -> String {
        if target.service == .claude {
            return try await Claude.send(prompt, system: system, key: target.key, model: target.model, effort: effort,
                                         schema: schema, maxTokens: maxTokens, what: what)
        }
        var messages: [[String: String]] = []
        if let system { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": prompt])
        return try await target.send(messages, maxTokens: maxTokens, timeout: 180, schema: schema, what: what)
    }

    /// Recap and matching lines for each meeting, cut to fit `budget`.
    private static func overview(_ meetings: [MeetingFile], only: [Int], question: String, budget: Int) -> String {
        let words = keywords(question)
        var out: [String] = []
        var used = 0
        for i in only {
            let m = meetings[i]
            var entry = "<meeting number=\"\(i)\" title=\"\(m.title)\" date=\"\(date(m))\">\n"
            entry += String(recap(m).prefix(1500))
            let hits = transcript(m).filter { line in
                let l = line.lowercased()
                return words.contains { l.contains($0) }
            }
            if !hits.isEmpty {
                entry += "\nLines with words from the question (\(hits.count)):\n"
                entry += hits.prefix(6).map { "- " + String($0.prefix(300)) }.joined(separator: "\n")
            }
            entry += "\n</meeting>"
            if used + entry.count > budget { break }
            used += entry.count
            out.append(entry)
        }
        return out.joined(separator: "\n\n")
    }

    // MARK: Citations

    /// The model's links turned into numbered marks, each checked against the transcript: a time that isn't in
    /// it points at the whole meeting, so a made-up moment never shows as a quote.
    static func cite(_ text: String, meetings: [MeetingFile]) -> (shown: String, sources: [Source], named: [MeetingFile]) {
        guard let re = try? NSRegularExpression(pattern: "\\[([^\\]]*)\\]\\(meeting:(\\d+)(?:@(\\d{1,2}:\\d{2}(?::\\d{2})?))?\\)")
        else { return (text, [], []) }
        let ns = text as NSString
        var out = ""
        var at = 0
        var sources: [Source] = []
        var named: [MeetingFile] = []
        var numbers: [String: Int] = [:]
        var parsed: [Int: [Line]] = [:]
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: at, length: m.range.location - at))
            at = m.range.location + m.range.length
            let label = ns.substring(with: m.range(at: 1))
            guard let i = Int(ns.substring(with: m.range(at: 2))), meetings.indices.contains(i) else {
                // A meeting that isn't there: its name stays as words, a bare time goes.
                out += seconds(label) == nil ? before + label : trimmed(before)
                continue
            }
            let meeting = meetings[i]
            guard m.range(at: 3).location != NSNotFound else {
                // A meeting by name: stays a link in the sentence.
                out += before + "[\(label)](meeting:\(i))"
                if !named.contains(meeting) { named.append(meeting) }
                continue
            }
            let lines = parsed[i] ?? Self.lines(meeting)
            parsed[i] = lines
            let line = Self.seconds(ns.substring(with: m.range(at: 3))).flatMap { Self.line(at: $0, in: lines) }
            // About one meeting, a moment that isn't in it has nowhere to point.
            if line == nil, meetings.count == 1 {
                out += trimmed(before)
                continue
            }
            let key = line.map { "\(i)@\($0.seconds)" } ?? "\(i)"
            let n: Int
            if let known = numbers[key] {
                n = known
            } else {
                n = sources.count + 1
                numbers[key] = n
                let said = (out + before).components(separatedBy: CharacterSet(charactersIn: ".!?\n")).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
                sources.append(Source(number: n, meeting: meeting, time: line?.time, speaker: line?.speaker,
                                      quote: line.map { Self.quote($0.text, backing: said) }))
            }
            // Close to the fact, a thin space before the mark.
            out += trimmed(before) + "\u{2009}[\(n)](cite:\(n))"
        }
        out += ns.substring(from: at)
        return (unwrapped(out), sources, named)
    }

    /// "fact (¹, ⁵)" → "fact ¹ ⁵": the marks out of the brackets and commas the model put round its links.
    private static func unwrapped(_ text: String) -> String {
        let mark = "\u{2009}?\\[\\d+\\]\\(cite:\\d+\\)"
        guard let group = try? NSRegularExpression(pattern: "\\s*\\(\\s*(\(mark)(?:\\s*[,;]?\\s*\(mark))*)\\s*\\)"),
              let one = try? NSRegularExpression(pattern: "\\[\\d+\\]\\(cite:\\d+\\)") else { return text }
        let ns = text as NSString
        var out = ""
        var at = 0
        for m in group.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let inside = ns.substring(with: m.range(at: 1)) as NSString
            out += one.matches(in: inside as String, range: NSRange(location: 0, length: inside.length))
                .map { "\u{2009}" + inside.substring(with: $0.range) }.joined()
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }

    private static func trimmed(_ s: String) -> String {
        var s = s
        while s.last == " " { s.removeLast() }
        return s
    }

    struct Line {
        let seconds: Int
        let time: String
        let speaker: String
        let text: String
    }

    /// The transcript's lines: `**12:34 Marco:** text`.
    static func lines(_ m: MeetingFile) -> [Line] {
        transcript(m).compactMap { raw in
            guard let r = raw.range(of: "^\\*\\*(\\d{1,2}:\\d{2}(?::\\d{2})?) (.+?):\\*\\*", options: .regularExpression) else { return nil }
            let head = raw[r].dropFirst(2).dropLast(3)
            guard let space = head.firstIndex(of: " ") else { return nil }
            let time = String(head[..<space])
            guard let s = seconds(time) else { return nil }
            return Line(seconds: s, time: time, speaker: String(head[head.index(after: space)...]),
                        text: raw[r.upperBound...].trimmingCharacters(in: .whitespaces))
        }
    }

    static func seconds(_ time: String) -> Int? {
        let p = time.split(separator: ":").compactMap { Int($0) }
        guard p.count == time.split(separator: ":").count, (2...3).contains(p.count) else { return nil }
        return p.reduce(0) { $0 * 60 + $1 }
    }

    /// The line a time falls in: the last one that starts by then. Nil before the first line, or long after the
    /// last one starts (a time the model made up).
    static func line(at t: Int, in lines: [Line]) -> Line? {
        guard let i = lines.lastIndex(where: { $0.seconds <= t }) else { return nil }
        if i == lines.count - 1, t - lines[i].seconds > 600 { return nil }
        return lines[i]
    }

    /// The sentence of a line that shares the most words with what the answer says there; the line's start when
    /// none does. A line can run a minute or more, and the fact is often in the middle of it.
    static func quote(_ line: String, backing said: String) -> String {
        let sentences = line.components(separatedBy: CharacterSet(charactersIn: ".!?…"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 2 }
        let words = Set(keywords(said))
        func score(_ s: String) -> Int { Set(keywords(s)).intersection(words).count }
        var best = sentences.first ?? line
        if let top = sentences.max(by: { score($0) < score($1) }), score(top) > 0 { best = top }
        // Its own full stop back on, unless it's cut.
        if let r = line.range(of: best), r.upperBound < line.endIndex, ".!?…".contains(line[r.upperBound]) {
            best += String(line[r.upperBound])
        }
        return best.count > 220 ? window(best, words: words) : best
    }

    /// About 30 words of a long sentence: the stretch that shares the most words with the answer, "…" where it's cut.
    /// Speech without full stops can run on for a minute.
    private static func window(_ text: String, words: Set<String>) -> String {
        let all = text.split(separator: " ").map(String.init)
        let size = 30
        guard all.count > size else { return String(text.prefix(219)) + "…" }
        let hits = all.map { w in Set(keywords(w)).isDisjoint(with: words) ? 0 : 1 }
        var best = 0, bestScore = -1, score = hits[0..<size].reduce(0, +)
        for start in 0...(all.count - size) {
            if start > 0 { score += hits[start + size - 1] - hits[start - 1] }
            if score > bestScore { best = start; bestScore = score }
        }
        let piece = all[best..<(best + size)].joined(separator: " ")
        return (best > 0 ? "…" : "") + piece + (best + size < all.count ? "…" : "")
    }

    // MARK: Reading the notes

    /// The notes without the title and hidden line.
    private static func body(_ m: MeetingFile) -> String {
        m.markdown.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func recap(_ m: MeetingFile) -> String {
        let text = m.text
        guard let start = text.range(of: "## Recap") else { return "" }
        let end = text.range(of: "## Transcript", range: start.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
        return text[start.upperBound..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func transcript(_ m: MeetingFile) -> [String] {
        guard let start = m.text.range(of: "## Transcript") else { return [] }
        return m.text[start.upperBound...].components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private static func date(_ m: MeetingFile) -> String {
        m.started.formatted(date: .abbreviated, time: .shortened)
    }

    /// The words worth searching for: not the little ones, in English or Italian.
    static func keywords(_ question: String) -> [String] {
        let stop: Set<String> = [
            "the", "and", "for", "what", "when", "who", "why", "how", "did", "does", "was", "were", "are", "our",
            "about", "with", "that", "this", "from", "have", "has", "had", "you", "your", "they", "them", "said",
            "say", "tell", "any", "all", "can", "could", "would", "should", "which", "there", "last", "meeting",
            "meetings", "call", "calls", "che", "cosa", "come", "quando", "chi", "perché", "per", "con", "del",
            "della", "dei", "delle", "nel", "nella", "sul", "sulla", "abbiamo", "hanno", "detto", "una", "uno",
            "gli", "le", "il", "lo", "la", "di", "da", "in", "su", "riunione", "riunioni", "chiamata",
        ]
        let words = question.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var out: [String] = []
        for w in words where w.count >= 3 && !stop.contains(w) && !out.contains(w) { out.append(w) }
        return out
    }
}
