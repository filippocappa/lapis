import Foundation

/// A meeting's notes file, read from the meetings folder (Settings → Meetings). The files are the record:
/// they open in any Markdown app, and this page just shows them nicely.
struct MeetingFile: Identifiable, Equatable {
    let url: URL
    let title: String
    let started: Date
    let bundleID: String?
    let service: String?
    /// "bot" when the meeting bot went to the call instead of you.
    let via: String?
    /// Length, from the last line's time.
    let length: String?
    /// Where it was, from the Calendar event.
    let location: String?
    /// Each person's colour on the page (a number into `SpeakerColors.palette`, from 1): the colour their voice
    /// had live, kept once it has a name.
    let colors: [String: Int]
    /// The recap's first point, for the list.
    let gist: String?
    let actionItems: Int
    let text: String
    var id: URL { url }

    /// The meta line keeps each field free of spaces.
    static func encode(_ s: String) -> String? { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }

    /// "1-Elena_2-Marco%20Rossi". nil when there's nobody to colour.
    static func encode(colors: [String: Int]) -> String? {
        let parts = colors.sorted { $0.value < $1.value }.compactMap { name, n in encode(name).map { "\(n)-\($0)" } }
        return parts.isEmpty ? nil : parts.joined(separator: "_")
    }

    static func decode(colors: String?) -> [String: Int] {
        var out: [String: Int] = [:]
        for part in (colors ?? "").split(separator: "_") {
            let kv = part.split(separator: "-", maxSplits: 1)
            if kv.count == 2, let n = Int(kv[0]), let name = String(kv[1]).removingPercentEncoding { out[name] = n }
        }
        return out
    }

    /// The hidden line at the top of a note, "<!-- lapis app=… -->". Notes written before the app was renamed
    /// (Dec 2026) say "verbatim", and are read the same.
    nonisolated static let metaPattern = #"<!-- (?:lapis|verbatim) [^\n]*-->"#
    nonisolated static func isMeta(_ line: String) -> Bool { line.hasPrefix("<!-- lapis ") || line.hasPrefix("<!-- verbatim ") }

    /// The text with one person's colour moved to their new name. `number`: the colour of "Person 2" in a note
    /// written before colours were kept.
    static func recolor(_ text: String, from old: String, to new: String, number: Int? = nil) -> String {
        guard let meta = text.range(of: Self.metaPattern, options: .regularExpression) else { return text }
        let field = text[meta].range(of: #" colors=\S*"#, options: .regularExpression)
        var colors = decode(colors: field.map { String(text[$0].dropFirst(8)) })
        guard let n = colors.removeValue(forKey: old) ?? number else { return text }
        if colors[new] == nil { colors[new] = n }
        let now = encode(colors: colors).map { " colors=\($0)" } ?? ""
        if let field { return text.replacingCharacters(in: field, with: now) }
        let end = text.index(meta.upperBound, offsetBy: -4)
        return text.replacingCharacters(in: end..<end, with: now)
    }

    init?(url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        self.url = url
        self.text = text
        let lines = text.components(separatedBy: "\n")
        title = lines.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? url.deletingPathExtension().lastPathComponent
        let meta = lines.first(where: Self.isMeta) ?? ""
        func field(_ k: String) -> String? {
            meta.components(separatedBy: " ").first { $0.hasPrefix(k + "=") }.map { String($0.dropFirst(k.count + 1)) }
        }
        bundleID = field("app").flatMap { $0.isEmpty ? nil : $0 }
        service = field("service").flatMap { $0.isEmpty ? nil : $0 }
        via = field("via")
        started = field("started").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
            ?? ((try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        // A recording says how long it is. A call: from start to the file's last write (the recap, just after it ends).
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? started
        let minutes = Int((field("length").flatMap(Double.init) ?? modified.timeIntervalSince(started)) / 60)
        location = field("location").flatMap { $0.removingPercentEncoding }
        colors = Self.decode(colors: field("colors"))
        let recap = lines.drop { !$0.hasPrefix("## Recap") }.dropFirst().prefix { !$0.hasPrefix("## ") }
        actionItems = recap.filter { $0.hasPrefix("- [ ] ") || $0.lowercased().hasPrefix("- [x] ") }.count
        let first = recap.first { ($0.hasPrefix("- ") && !$0.hasPrefix("- [")) || ($0.hasPrefix("_") && $0.hasSuffix("_")) }
        gist = first.map { l in
            let s = l.hasPrefix("- ") ? String(l.dropFirst(2)) : String(l.dropFirst().dropLast())
            return s.replacingOccurrences(of: "**", with: "")
        }
        length = started == .distantPast ? nil : minutes < 1 ? "under a minute" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func all() -> [MeetingFile] {
        MeetingNotes.files(in: MeetingNotes.folder).compactMap(MeetingFile.init).sorted { $0.started > $1.started }
    }
}

extension MeetingFile {
    /// The section with what you typed during the meeting, under the recap.
    static let typedHeading = "Your notes"

    /// What you typed, ready for the file: a line that would read as a heading or a transcript line is escaped.
    static func forFile(typed: String) -> String? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return t.components(separatedBy: "\n").map { l in
            l.hasPrefix("#") || l.hasPrefix("**") || l.hasPrefix("<!--") ? "\\" + l : l
        }.joined(separator: "\n")
    }

    /// What you typed during the meeting, as you typed it; empty without any.
    var typed: String {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "## \(Self.typedHeading)") else { return "" }
        return lines[(start + 1)...].prefix { !$0.hasPrefix("## ") }
            .map { $0.hasPrefix("\\") ? String($0.dropFirst()) : $0 }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The notes file without the hidden line Lapis keeps for itself.
    var markdown: String {
        text.replacingOccurrences(of: #"<!--.*-->\n\n"#, with: "", options: .regularExpression)
    }

    /// The notes as plain text: no #, ** or - [ ].
    var plain: String {
        markdown.components(separatedBy: "\n").map { raw -> String in
            var l = raw
            for h in ["### ", "## ", "# "] where l.hasPrefix(h) { l = String(l.dropFirst(h.count)); break }
            if l.hasPrefix("- [ ] ") { l = "[ ] " + l.dropFirst(6) }
            if l.lowercased().hasPrefix("- [x] ") { l = "[x] " + l.dropFirst(6) }
            l = l.replacingOccurrences(of: "**", with: "")
            if l.count > 1, l.hasPrefix("_"), l.hasSuffix("_") { l = String(l.dropFirst().dropLast()) }
            return l
        }.joined(separator: "\n")
    }
}
