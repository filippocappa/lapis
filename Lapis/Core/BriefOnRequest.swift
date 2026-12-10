import Foundation
import os

/// ⌥⌥ "brief me", "cosa ho domani", "prep me for the call with Marco": the events in Calendar, what was said the
/// last time with the same people, and the action items still open from recent meetings. Times, titles and places
/// come straight from Calendar; the text service only says, in the language you spoke, what last time was about and
/// what's still open. With text kept on this Mac, or when the service fails, the same from the notes as they are.
/// Shown in the answer panel as a `Card`.
extension MeetingBrief {
    private static let briefLog = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    /// One meeting coming up, and the notes of the last time.
    struct Coming {
        let event: MeetingCalendar.Upcoming
        let last: MeetingFile?
    }

    /// An action item not ticked, and the meeting it's from.
    struct Open {
        let item: String
        let meeting: MeetingFile
    }

    /// What the panel shows.
    struct Card {
        struct Event: Identifiable {
            let id: Int
            /// "lun 7" when it isn't on the day in the header.
            let day: String?
            let start: String
            let end: String
            let title: String
            /// Where and with whom.
            let detail: String?
            /// What was said last time, and what's open for this one.
            var last: String?
        }

        struct Item: Identifiable {
            let id: Int
            let who: String?
            let what: String
            /// The meeting it's from: "2 dic".
            let from: String
        }

        let italian: Bool
        /// "Domani", "Today", "Prossimo impegno".
        let title: String
        /// "sabato 5 dicembre", "With Marco".
        let subtitle: String
        /// A line before the rest: nothing left today, so the next one; or what you named wasn't found.
        var note: String?
        var events: [Event]
        var open: [Item]

        var openHeading: String { italian ? "Ancora aperto" : "Still open" }

        /// For Copy.
        var text: String {
            var out = [subtitle.isEmpty ? title : "\(title), \(subtitle)"]
            if let note { out.append(note) }
            for e in events {
                var line = "\(e.day.map { $0 + " " } ?? "")\(e.end.isEmpty ? e.start : "\(e.start)–\(e.end)") \(e.title)"
                if let d = e.detail { line += " (\(d))" }
                if let l = e.last { line += "\n\(l)" }
                out.append(line)
            }
            if !open.isEmpty {
                out.append(openHeading + ":\n" + open.map { "- \($0.who.map { $0 + ": " } ?? "")\($0.what) (\($0.from))" }.joined(separator: "\n"))
            }
            return out.joined(separator: "\n\n")
        }
    }

    static func onRequest(_ said: String, when: String, about: String, italian: Bool) async -> Card {
        let all = MeetingFile.all()
        let coming = meetings(when: when, about: about).map { Coming(event: $0, last: previous(for: $0, in: all)) }
        // Without a meeting to prepare, the notes with whoever or whatever was named.
        let named = coming.isEmpty && !about.isEmpty ? notes(about: about, in: all) : nil
        // Named and found: only what's open from those notes. Otherwise the last two weeks'.
        let found = coming.compactMap(\.last) + (named.map { [$0] } ?? [])
        let open = openItems(in: all, only: !about.isEmpty && !found.isEmpty ? found : nil, plus: found)
        var card = plainCard(when: when, about: about, italian: italian, coming: coming, named: named, open: open)
        guard !TextService.staysHere, coming.contains(where: { $0.last != nil }) || named != nil || !open.isEmpty else { return card }

        let facts = facts(when: when, about: about, coming: coming, named: named, open: open)
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "briefFacts") { print("--- facts\n\(facts)---") }
        #endif
        let language = italian ? "Italian" : "English"
        let system = """
        You brief the user before their meetings, from their own meeting notes. Write everything in \(language), whatever language the notes are in. Reply with one JSON object:
        {"last": [{"event": <the Event number>, "text": "<one or two short sentences: what was said last time with these people and what was left open that matters now>"}], "named": "<the same for 'The latest notes about', else empty>", "open": [{"who": "<a person's name, or empty when there's none or it's a label like Person 1>", "what": "<the task, short, starting with a verb>", "from": "<only the date of the meeting it's from, short, in \(language), like \"2 Dec\" or \"2 dic\">"}]}
        - "last": only for events that have notes from last time.
        - "open": the action items still open, merged when they say the same thing, the most pressing first, eight at most. Keep a deadline the way it was said ("by Friday", "tomorrow"): it was said in that meeting, so never turn it into a date.
        - Use only what's in <facts>; never make up a person, a task or a decision.
        """
        let messages = [
            ["role": "system", "content": system],
            ["role": "user", "content": "<request>\n\(said)\n</request>\n<facts>\n\(facts)\n</facts>"],
        ]
        do {
            let out = try await TextEdit.ask(messages, maxTokens: 1500, timeout: 25, schema: schema, what: "brief")
            struct R: Decodable {
                struct Last: Decodable { let event: Int; let text: String }
                struct Item: Decodable { let who: String?; let what: String; let from: String? }
                let last: [Last]?
                let named: String?
                let open: [Item]?
            }
            let r = try JSONDecoder().decode(R.self, from: Data(out.utf8))
            for l in r.last ?? [] where card.events.indices.contains(l.event - 1) {
                let t = l.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { card.events[l.event - 1].last = t }
            }
            if let n = r.named?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty, named != nil { card.note = n }
            if let items = r.open, !items.isEmpty || open.isEmpty {
                card.open = items.prefix(8).enumerated().compactMap { i, item in
                    let what = item.what.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !what.isEmpty else { return nil }
                    let who = item.who?.trimmingCharacters(in: .whitespacesAndNewlines)
                    return Card.Item(id: i, who: who.flatMap(realName), what: what, from: item.from ?? "")
                }
            }
            briefLog.notice("brief on request: \(coming.count) events, \(open.count) open items")
        } catch {
            briefLog.error("brief on request: the service failed, showing the notes as they are: \(error.localizedDescription, privacy: .public)")
        }
        return card
    }

    private static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "last": ["type": "array", "items": [
                "type": "object", "properties": ["event": ["type": "integer"], "text": ["type": "string"]],
                "required": ["event", "text"], "additionalProperties": false]],
            "named": ["type": "string"],
            "open": ["type": "array", "items": [
                "type": "object", "properties": ["who": ["type": "string"], "what": ["type": "string"], "from": ["type": "string"]],
                "required": ["who", "what", "from"], "additionalProperties": false]],
        ],
        "required": ["last", "named", "open"],
        "additionalProperties": false,
    ]

    // MARK: What goes in

    /// The meetings asked about: the next one, today's, tomorrow's or the week's; with `about`, only those whose
    /// title or people match it.
    static func meetings(when: String, about: String) -> [MeetingCalendar.Upcoming] {
        let cal = Calendar.current
        var list = MeetingCalendar.agenda(days: 7)
        if !about.isEmpty { list = list.filter { matches($0.title, about) || $0.people.contains { matches($0, about) } } }
        switch when {
        // A timed event over an all-day one.
        case "next": return Array((list.first { !$0.allDay }.map { [$0] } ?? list).prefix(1))
        case "tomorrow":
            let tomorrow = cal.date(byAdding: .day, value: 1, to: Date())!
            return Array(list.filter { cal.isDate($0.start, inSameDayAs: tomorrow) }.prefix(8))
        case "week": return Array(list.prefix(12))
        default:
            // Today; with nothing (left) today, the next one.
            let today = list.filter { cal.isDateInToday($0.start) }
            return Array((today.isEmpty ? Array(list.prefix(1)) : today).prefix(8))
        }
    }

    /// "Marco" matches "Marco Rossi" and "Sync con Marco"; "weekly" matches "Weekly sync". Words of two letters
    /// or fewer don't count; most of the others have to be there.
    private static func matches(_ text: String, _ about: String) -> Bool {
        let words = Set(text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 2 })
        let wanted = about.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 2 }
        // Most of the words: "the business law session" finds "Study: Business law".
        let hits = wanted.filter { w in words.contains { $0.hasPrefix(w) } }.count
        return !wanted.isEmpty && Double(hits) >= (Double(wanted.count) * 0.6).rounded(.up)
    }

    /// The latest note with that person speaking in it, or with that in its title.
    private static func notes(about: String, in all: [MeetingFile]) -> MeetingFile? {
        all.sorted { $0.started > $1.started }.first { m in
            if matches(m.title, about) { return true }
            return Set(MeetingImport.transcript(of: m.text).map(\.speaker)).contains { matches($0, about) }
        }
    }

    /// Action items not ticked: from `only`'s notes, or else from the last two weeks' meetings and `plus`'s.
    /// Newest meeting first.
    static func openItems(in all: [MeetingFile], only: [MeetingFile]?, plus: [MeetingFile]) -> [Open] {
        let since = Date().addingTimeInterval(-14 * 86400)
        let urls = Set((only ?? plus).map(\.url))
        let pick = all.filter { urls.contains($0.url) || (only == nil && $0.started > since) }
        var out: [Open] = []
        // A note improved more than once can list the same item twice.
        var seen: Set<String> = []
        for m in pick.sorted(by: { $0.started > $1.started }) {
            for item in unticked(m) where out.count < 15 {
                let key = item.lowercased().filter { $0.isLetter || $0.isNumber }
                if seen.insert(key).inserted { out.append(Open(item: item, meeting: m)) }
            }
        }
        return out
    }

    private static func unticked(_ m: MeetingFile) -> [String] {
        recapLines(m).filter { $0.hasPrefix("- [ ] ") }.map { String($0.dropFirst(6)).replacingOccurrences(of: "**", with: "") }
    }

    private static func recapLines(_ m: MeetingFile) -> [String] {
        let lines = m.text.components(separatedBy: "\n")
        return Array(lines.drop { !$0.hasPrefix("## Recap") }.dropFirst().prefix { !$0.hasPrefix("## ") })
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Calendar names a flight's or a booking's organiser "Unknown Organizer".
    private static func people(_ e: MeetingCalendar.Upcoming) -> [String] {
        e.people.filter { !$0.lowercased().hasPrefix("unknown") }
    }

    /// Everything the model may use, as plain lines.
    private static func facts(when: String, about: String, coming: [Coming], named: MeetingFile?, open: [Open]) -> String {
        var out = "Now: \(Date().formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))\n"
        for (i, c) in coming.enumerated() {
            let e = c.event
            let stamp = e.allDay ? Date.FormatStyle().weekday().day().month() : Date.FormatStyle().weekday().day().month().hour().minute()
            out += "\nEvent \(i + 1): \(e.title), \(e.start.formatted(stamp))\(e.allDay ? " (all day)" : "")"
            let people = people(e)
            if !people.isEmpty { out += ", with \(people.prefix(8).joined(separator: ", "))" }
            out += "\n"
            if let last = c.last { out += lastTime(last) } else { out += "No notes from a previous meeting with them.\n" }
        }
        if let named { out += "\nThe latest notes about \(about):\n" + lastTime(named) }
        if !open.isEmpty {
            out += "\nAction items still open:\n"
            for o in open { out += "- \(uncitedItem(o.item)) (from \(o.meeting.title), \(o.meeting.started.formatted(.dateTime.day().month(.abbreviated))))\n" }
        }
        return out
    }

    /// The recap of a past meeting, cut to a reasonable length.
    private static func lastTime(_ m: MeetingFile) -> String {
        let recap = recapLines(m).filter { !$0.isEmpty }.map(uncitedItem).joined(separator: "\n")
        let body = recap.isEmpty ? (m.gist ?? "(no recap)") : String(recap.prefix(1800))
        return "Last time: \(m.title), \(m.started.formatted(.dateTime.day().month(.abbreviated))). Its recap:\n\(body)\n"
    }

    /// "Sara" stays; "", "Person 1", "Speaker 2", "Persona 3" aren't names.
    private static func realName(_ who: String) -> String? {
        let w = who.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty, w.range(of: #"^(person|speaker|persona|voce|voice)\s*\d*$"#, options: [.regularExpression, .caseInsensitive]) == nil
        else { return nil }
        return w
    }

    private static func uncitedItem(_ t: String) -> String {
        t.replacingOccurrences(of: #"\s*\(\d{1,2}:\d{2}(:\d{2})?([,;–‑-]\s*\d{1,2}:\d{2}(:\d{2})?)*\)"#, with: "",
                               options: .regularExpression)
    }

    // MARK: The card

    /// The card from Calendar and the notes as they are; the model then fills in what last time was about and
    /// rewrites the open items.
    static func plainCard(when: String, about: String, italian: Bool, coming: [Coming], named: MeetingFile?, open: [Open]) -> Card {
        let cal = Calendar.current
        let locale = Locale(identifier: italian ? "it_IT" : "en_GB")
        let now = Date()
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now)!
        // The day the card is about, when it's about one.
        let day: Date? = switch when {
        case "today": coming.isEmpty || coming.allSatisfy({ cal.isDateInToday($0.event.start) }) ? now : nil
        case "tomorrow": tomorrow
        case "next": coming.first?.event.start
        default: nil
        }
        let dayFormat = Date.FormatStyle(date: .omitted, time: .omitted).weekday(.wide).day().month(.wide).locale(locale)
        let title: String
        var subtitle = day.map { $0.formatted(dayFormat) } ?? ""
        switch when {
        case "tomorrow": title = italian ? "Domani" : "Tomorrow"
        case "week":
            title = italian ? "La settimana" : "This week"
            subtitle = italian ? "I prossimi 7 giorni" : "The next 7 days"
        case "next": title = italian ? "Il prossimo" : "Next up"
        default: title = italian ? "Oggi" : "Today"
        }
        var title2 = title
        if coming.isEmpty, let named {
            // Nothing coming up with them, but there are notes: the card is about those.
            title2 = italian ? "Dalle tue note" : "From your notes"
            subtitle = "\(named.title) · \(named.started.formatted(Date.FormatStyle(date: .omitted, time: .omitted).day().month(.wide).locale(locale)))"
        } else if !about.isEmpty {
            subtitle = (italian ? "Con " : "With ") + about.prefix(1).uppercased() + about.dropFirst() + (subtitle.isEmpty ? "" : " · " + subtitle)
        }

        var note: String?
        if coming.isEmpty, named != nil {
            note = nil
        } else if coming.isEmpty {
            if !Prefs.meetingCalendar || !MeetingCalendar.allowed {
                note = italian ? "Il Calendario è spento: accendilo in Impostazioni → Meetings per vedere i prossimi impegni."
                    : "Calendar is off: turn it on in Settings → Meetings to see what's coming up."
            } else if !about.isEmpty, named == nil {
                note = italian ? "Non trovo “\(about)” né nel calendario né nelle note." : "Nothing about “\(about)” in Calendar or the notes."
            } else {
                note = italian ? "Nessun impegno in calendario." : "Nothing in Calendar."
            }
        } else if when == "today", let first = coming.first, !cal.isDateInToday(first.event.start) {
            note = italian ? "Niente oggi: il prossimo è \(relative(first.event.start, locale: locale))."
                : "Nothing left today: the next one is \(relative(first.event.start, locale: locale))."
        }

        let time = Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)
        let short = Date.FormatStyle(date: .omitted, time: .omitted).weekday(.abbreviated).day().locale(locale)
        let events = coming.enumerated().map { i, c in
            let e = c.event
            let people = people(e)
            let allDay = e.allDay
            let with = people.isEmpty ? nil : (people.count > 3 ? people.prefix(3).joined(separator: ", ") + " +\(people.count - 3)" : people.joined(separator: ", "))
            let detail = [e.location ?? e.service, with].compactMap { $0 }.joined(separator: " · ")
            return Card.Event(id: i, day: day.map { cal.isDate(e.start, inSameDayAs: $0) } == true ? nil : e.start.formatted(short),
                              start: allDay ? (italian ? "Tutto il giorno" : "All day") : e.start.formatted(time),
                              end: allDay ? "" : e.end.formatted(time), title: e.title,
                              detail: detail.isEmpty ? nil : detail, last: c.last.flatMap { brief($0) })
        }
        // What that meeting was about; what's open from it is listed under the card.
        if let named, let b = brief(named) { note = b.components(separatedBy: "\nStill open:").first.map(uncitedItem) }
        let dateFormat = Date.FormatStyle(date: .omitted, time: .omitted).day().month(.abbreviated).locale(locale)
        let items = open.prefix(8).enumerated().map { i, o in
            let text = uncitedItem(o.item)
            // "Sara: send the report" → Sara, send the report.
            let parts = text.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let named = parts.count == 2 && parts[0].split(separator: " ").count <= 3
            let what = named ? parts[1] : text
            let who = named ? realName(parts[0]) : nil
            return Card.Item(id: i, who: who, what: what, from: o.meeting.started.formatted(dateFormat))
        }
        return Card(italian: italian, title: title2, subtitle: subtitle, note: note, events: events, open: Array(items))
    }

    /// "domani alle 8:35", "tomorrow at 8:35", "lunedì alle 9:00".
    private static func relative(_ d: Date, locale: Locale) -> String {
        let it = locale.language.languageCode?.identifier == "it"
        let time = d.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        if Calendar.current.isDateInTomorrow(d) { return it ? "domani alle \(time)" : "tomorrow at \(time)" }
        let day = d.formatted(Date.FormatStyle(date: .omitted, time: .omitted).weekday(.wide).locale(locale))
        return it ? "\(day) alle \(time)" : "\(day) at \(time)"
    }
}
