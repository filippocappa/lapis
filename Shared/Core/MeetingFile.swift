import Foundation

/// A meeting's notes file, read from the meetings folder (Settings → Meetings). The files are the record:
/// they open in any Markdown app, and this page just shows them nicely.
struct MeetingFile: Identifiable, Equatable {
    let url: URL
    let title: String
    let started: Date
    let bundleID: String?
    let service: String?
    /// Length, from the last line's time.
    let length: String?
    /// Where it was, from the Calendar event.
    let location: String?
    /// The recap's first point, for the list.
    let gist: String?
    let actionItems: Int
    let text: String
    var id: URL { url }

    /// The meta line keeps each field free of spaces.
    static func encode(_ s: String) -> String? { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }

    init?(url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        self.url = url
        self.text = text
        let lines = text.components(separatedBy: "\n")
        title = lines.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? url.deletingPathExtension().lastPathComponent
        let meta = lines.first { $0.hasPrefix("<!-- verbatim") } ?? ""
        func field(_ k: String) -> String? {
            meta.components(separatedBy: " ").first { $0.hasPrefix(k + "=") }.map { String($0.dropFirst(k.count + 1)) }
        }
        bundleID = field("app").flatMap { $0.isEmpty ? nil : $0 }
        service = field("service").flatMap { $0.isEmpty ? nil : $0 }
        started = field("started").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
            ?? ((try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        // A recording says how long it is. A call: from start to the file's last write (the recap, just after it ends).
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? started
        let minutes = Int((field("length").flatMap(Double.init) ?? modified.timeIntervalSince(started)) / 60)
        location = field("location").flatMap { $0.removingPercentEncoding }
        let recap = lines.drop { !$0.hasPrefix("## Recap") }.prefix { !$0.hasPrefix("## Transcript") }
        actionItems = recap.filter { $0.hasPrefix("- [ ] ") || $0.lowercased().hasPrefix("- [x] ") }.count
        let first = recap.first { ($0.hasPrefix("- ") && !$0.hasPrefix("- [")) || ($0.hasPrefix("_") && $0.hasSuffix("_")) }
        gist = first.map { l in
            let s = l.hasPrefix("- ") ? String(l.dropFirst(2)) : String(l.dropFirst().dropLast())
            return s.replacingOccurrences(of: "**", with: "")
        }
        length = started == .distantPast ? nil : minutes < 1 ? "under a minute" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func all() -> [MeetingFile] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: MeetingNotes.folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return urls.filter { $0.pathExtension == "md" }.compactMap(MeetingFile.init).sorted { $0.started > $1.started }
    }
}

extension MeetingFile {
    /// The notes file without the hidden line Verbatim keeps for itself.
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
