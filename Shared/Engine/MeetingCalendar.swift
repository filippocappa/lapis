import EventKit
import os

/// The people invited to the call, from the event in Calendar happening now. Their names help the
/// speech model and Claude spell them right. Only read when "Names from Calendar" is on.
enum MeetingCalendar {
    private static let store = EKEventStore()
    private static let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Asks for Calendar access. Returns whether it was given.
    static func requestAccess() async -> Bool {
        if allowed { return true }
        do { return try await store.requestFullAccessToEvents() } catch {
            log.error("calendar access failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// The event that's on now (or starts within 10 minutes) with people invited in it, for a recording and
    /// the name sheet; a meeting being taken uses `meeting(at:as:)`.
    /// Several at once: the one that started closest to now.
    private static func event(at date: Date) -> EKEvent? {
        guard Prefs.meetingCalendar, allowed else { return nil }
        let predicate = store.predicateForEvents(withStart: date.addingTimeInterval(-3 * 3600),
                                                 end: date.addingTimeInterval(600), calendars: nil)
        let events = store.events(matching: predicate).filter {
            !$0.isAllDay && !others($0).isEmpty && $0.startDate <= date.addingTimeInterval(600) && $0.endDate > date
        }
        return events.min(by: { abs($0.startDate.timeIntervalSince(date)) < abs($1.startDate.timeIntervalSince(date)) })
    }

    /// What kind of meeting an event has to look like to be this one.
    enum Kind: Equatable {
        /// In a room: there's no link, so an event with people invited or a place.
        case inPerson
        /// A call: only an event with a link to join a call, on this service ("zoom.us") when it's known.
        /// "Gym" or "Lunch with Anna" on at the same time isn't the call.
        case call(service: String?)

        /// From a note's app and service: the Zoom app is "zoom.us", Meet in Chrome is "meet.google.com".
        static func of(bundleID: String?, service: String?) -> Kind {
            if service == MeetingNotes.inPersonService { return .inPerson }
            if let service, !service.isEmpty, service != MeetingNotes.recordingService { return .call(service: service) }
            let app = bundleID ?? ""
            if app.hasPrefix("us.zoom") { return .call(service: "zoom.us") }
            if app.hasPrefix("com.microsoft.teams") { return .call(service: "teams.microsoft.com") }
            if app.hasPrefix("Cisco-Systems.Spark") || app.hasPrefix("com.cisco.webex") { return .call(service: "webex.com") }
            return app.isEmpty ? .inPerson : .call(service: nil)
        }
    }

    /// The event on now that is this meeting, by `kind`. Several: the one that started closest to now.
    private static func event(at date: Date, as kind: Kind) -> EKEvent? {
        guard Prefs.meetingCalendar, allowed else { return nil }
        let predicate = store.predicateForEvents(withStart: date.addingTimeInterval(-3 * 3600),
                                                 end: date.addingTimeInterval(600), calendars: nil)
        let events = store.events(matching: predicate).filter { e in
            guard !e.isAllDay, e.startDate <= date.addingTimeInterval(600), e.endDate > date else { return false }
            switch kind {
            case .inPerson: return !others(e).isEmpty || place(e) != nil
            case .call(let service):
                guard let link = callLink(e) else { return false }
                return service == nil || link.service == service
            }
        }
        return events.min(by: { abs($0.startDate.timeIntervalSince(date)) < abs($1.startDate.timeIntervalSince(date)) })
    }

    /// What Calendar knows about the meeting on now: its name, the other people, their companies and the place.
    struct Found {
        let title: String?
        let people: [String]
        let companies: [String]
        let location: String?
        /// Their addresses, for the follow-up email.
        let emails: [String]
    }

    /// The event this meeting is, by `kind`, or nil when nothing on now looks like it.
    static func meeting(at date: Date = Date(), as kind: Kind) -> Found? {
        guard let e = event(at: date, as: kind) else { return nil }
        let title = e.title?.trimmingCharacters(in: .whitespaces)
        var names: [String] = []
        for p in others(e) {
            if let n = p.name, !names.contains(n) { names.append(n) }
        }
        log.notice("calendar: the meeting is an event with \(names.count) people")
        return Found(title: title?.isEmpty == false ? title : nil, people: names,
                     companies: companies(of: others(e).compactMap(\.email)), location: place(e),
                     emails: others(e).compactMap(\.email))
    }

    /// Where the meeting on now is, without any call link ("Via Roma 1, Torino"). nil when it's only a link.
    static func location(at date: Date = Date(), as kind: Kind) -> String? {
        event(at: date, as: kind).flatMap(place)
    }

    /// An event's location as a place: call links taken out, and nil for one that only says it's a call.
    fileprivate static func place(_ e: EKEvent) -> String? {
        guard var text = e.location, !text.isEmpty else { return nil }
        if let detector = linkFinder {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                if let r = Range(m.range, in: text) { text.removeSubrange(r) }
            }
        }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;·-")))
        return t.isEmpty || notPlaces.contains(t.lowercased()) ? nil : t
    }

    /// Locations that aren't somewhere you can be: "Online", "Zoom", "Microsoft Teams Meeting".
    private static let notPlaces: Set<String> = [
        "online", "on line", "virtual", "remote", "da remoto", "in remoto", "web", "call", "video call", "videocall",
        "videochiamata", "zoom", "zoom meeting", "google meet", "meet", "teams", "microsoft teams",
        "microsoft teams meeting", "webex", "facetime", "skype", "whereby", "jitsi", "tbd", "tba", "da definire",
    ]

    /// Names of the other people in the event that's on now (or starts within 10 minutes), without you.
    /// Empty when it's off, not allowed, or there's no event with people in it.
    static func attendees(at date: Date = Date()) -> [String] {
        guard let event = event(at: date) else { return [] }
        var names: [String] = []
        for p in (event.attendees ?? []) + [event.organizer].compactMap({ $0 }) where !p.isCurrentUser {
            guard let name = p.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
                  !name.contains("@"), !names.contains(name) else { continue }
            names.append(name)
        }
        log.notice("calendar: \(names.count) people in the event")
        return names
    }

    /// The companies of the other people in the event that's on now, from their addresses ("anna@nordwind.com" is
    /// "Nordwind"): spelled right, they help the speech model and the recap the way names do. Not from mail
    /// providers (Gmail, iCloud…) and never more than 5.
    static func companies(of emails: [String]) -> [String] {
        var out: [String] = []
        for e in emails {
            if let c = company(of: e), !out.contains(c) { out.append(c) }
        }
        return Array(out.prefix(5))
    }

    /// Mail providers: an address there says nothing about where the person works.
    private static let mailProviders: Set<String> = [
        "gmail", "googlemail", "google", "outlook", "hotmail", "live", "msn", "yahoo", "ymail", "icloud", "me", "mac",
        "aol", "proton", "protonmail", "pm", "gmx", "libero", "virgilio", "tiscali", "alice", "tim", "fastwebnet",
        "fastweb", "tin", "inwind", "iol", "hey", "zoho", "yandex", "mail", "email", "pec", "legalmail", "aruba",
        "web", "t-online", "orange", "wanadoo", "free", "sfr", "laposte", "btinternet", "comcast", "verizon",
        "att", "sbcglobal", "qq", "163", "126", "naver", "fastmail", "tutanota", "tuta", "duck", "mailbox",
        "privaterelay", "example",
    ]
    /// The level under a country's own: "co.uk", "com.au".
    private static let secondLevels: Set<String> = ["co", "com", "org", "net", "ac", "gov", "edu", "ltd", "plc", "gv", "or", "ne"]

    /// "anna@mail.nordwind.com" → "Nordwind", "luca@acme-studio.co.uk" → "Acme Studio"; nil for a mail provider.
    static func company(of email: String) -> String? {
        guard let at = email.lastIndex(of: "@") else { return nil }
        var labels = email[email.index(after: at)...].lowercased().split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        labels.removeLast()
        if labels.count >= 2, let last = labels.last, secondLevels.contains(last) { labels.removeLast() }
        guard let name = labels.last, name.count >= 2, !mailProviders.contains(name),
              !name.allSatisfy(\.isNumber) else { return nil }
        return name.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Email addresses of the other people in the event at that time, for a follow-up email.
    static func emails(at date: Date) -> [String] {
        guard let event = event(at: date) else { return [] }
        return others(event).compactMap(\.email)
    }

    /// Everyone in an event but you, with their name and address when Calendar has them.
    fileprivate static func others(_ e: EKEvent) -> [(name: String?, email: String?)] {
        var out: [(name: String?, email: String?)] = []
        for p in (e.attendees ?? []) + [e.organizer].compactMap({ $0 }) where !p.isCurrentUser {
            let mail = p.url.absoluteString.hasPrefix("mailto:") ? String(p.url.absoluteString.dropFirst(7)).removingPercentEncoding : nil
            // Not a person: Gmail's flights and bookings ("unknownorganizer@calendar.google.com"), shared calendars.
            if let mail, mail.hasPrefix("unknownorganizer@") || mail.hasSuffix(".calendar.google.com") || mail.hasPrefix("noreply") || mail.hasPrefix("no-reply") { continue }
            let name = p.name?.trimmingCharacters(in: .whitespaces)
            let n = name?.isEmpty == false && name?.contains("@") == false ? name : nil
            if out.contains(where: { ($0.email != nil && $0.email == mail) || ($0.name != nil && $0.name == n) }) { continue }
            out.append((n, mail))
        }
        return out
    }

    /// A meeting coming up, for the Meetings page and the menu bar.
    struct Upcoming: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        /// The call to join, found in the event's URL, location or notes.
        let link: URL?
        /// The call service's domain, for its logo.
        let service: String?
        /// Where it is, when it's somewhere ("Via Roma 1, Torino").
        var location: String? = nil
        /// The other people invited: names, or addresses when there's no name.
        var people: [String] = []
        /// On all day (a birthday, a trip). Only the brief lists these.
        var allDay = false
        /// Where the people invited work, from their addresses (see `companies(at:)`).
        var companies: [String] = []
    }

    /// Hosts of call links, and the service each one is.
    private static let callHosts: [(host: String, service: String)] = [
        ("zoom.us", "zoom.us"), ("meet.google.com", "meet.google.com"), ("teams.microsoft.com", "teams.microsoft.com"),
        ("teams.live.com", "teams.microsoft.com"), ("webex.com", "webex.com"), ("whereby.com", "whereby.com"), ("meet.jit.si", "meet.jit.si"),
    ]

    /// Meetings on now or still to come, today and the next `days`: events with a call link or people invited.
    /// The last answer, for a minute or until the Calendar changes: the Meetings page asks every 3 seconds, and
    /// looking through every event's notes for a call link took 30–50 ms on the main thread each time.
    private static var cached: [Int: (at: Date, list: [Upcoming])] = [:]
    private static var watching: NSObjectProtocol?

    static func upcoming(days: Int = 7) -> [Upcoming] {
        guard Prefs.meetingCalendar, allowed else { return [] }
        let now = Date()
        if watching == nil {
            watching = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
                MainActor.assumeIsolated { cached = [:] }
            }
        }
        // One entry per `days`: the 30 s check (0) and the Meetings page (7) would otherwise evict each other.
        if let c = cached[days], now.timeIntervalSince(c.at) < 60 { return c.list.filter { $0.end > now } }
        let list = fetchUpcoming(days: days, now: now)
        cached[days] = (now, list)
        return list
    }

    /// Everything on in the next `days`, for the brief: also events with nobody invited and no call link
    /// ("Dentist 15:00"), and all-day ones. Not cached: it runs once per question.
    static func agenda(days: Int = 7) -> [Upcoming] {
        guard Prefs.meetingCalendar, allowed else { return [] }
        let now = Date()
        return fetchUpcoming(days: days, now: now, everything: true)
    }

    private static func fetchUpcoming(days: Int, now: Date, everything: Bool = false) -> [Upcoming] {
        let cal = Calendar.current
        guard let end = cal.date(byAdding: .day, value: days + 1, to: cal.startOfDay(for: now)) else { return [] }
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
        return events
            .filter { (everything || !$0.isAllDay) && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .compactMap { e in
                let call = callLink(e)
                guard everything || call != nil || !others(e).isEmpty else { return nil }
                let title = e.title?.trimmingCharacters(in: .whitespaces)
                return Upcoming(id: "\(e.eventIdentifier ?? "") \(e.startDate.timeIntervalSince1970)",
                                title: title?.isEmpty == false ? title! : "Meeting",
                                start: e.startDate, end: e.endDate, link: call?.url, service: call?.service,
                                location: place(e),
                                people: others(e).compactMap { $0.name ?? $0.email }, allDay: e.isAllDay,
                                companies: companies(of: others(e).compactMap(\.email)))
            }
    }

    #if DEBUG
    /// -testUpcoming: each event of the next week and why it counts as a meeting or not.
    static func explain(days: Int = 7) -> String {
        let cal = Calendar.current
        let now = Date()
        guard allowed, let end = cal.date(byAdding: .day, value: days + 1, to: cal.startOfDay(for: now)) else { return "no access" }
        return store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil)).map { e in
            let who = (e.attendees ?? []).map { "\($0.name ?? "?") <\($0.url.absoluteString)> me=\($0.isCurrentUser)" }
            let org = e.organizer.map { "\($0.name ?? "?") <\($0.url.absoluteString)> me=\($0.isCurrentUser)" } ?? "-"
            return "\(e.title ?? "") | allDay=\(e.isAllDay) cal=\(e.calendar.title) link=\(callLink(e)?.service ?? "-") others=\(others(e).count)\n   organizer: \(org)\n   attendees: \(who)"
        }.joined(separator: "\n")
    }
    #endif

    private static let linkFinder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func callLink(_ e: EKEvent) -> (url: URL, service: String)? {
        guard let detector = linkFinder else { return nil }
        for text in [e.url?.absoluteString, e.location, e.notes].compactMap({ $0 }) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, let host = url.host?.lowercased() else { continue }
                if let hit = callHosts.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) { return (url, hit.service) }
            }
        }
        return nil
    }
}

// MARK: Reminders

extension MeetingCalendar {
    struct RemindersError: LocalizedError {
        let errorDescription: String?
    }

    /// Puts action items in Reminders' default list, each with the meeting in its notes and a due date when the
    /// item says one ("by Tuesday"). Ones already there and not done are left alone. Returns how many were added.
    static func remind(_ items: [String], from title: String, on date: Date, note: URL) async throws -> Int {
        guard (try? await store.requestFullAccessToReminders()) == true else {
            throw RemindersError(errorDescription: "Reminders access is off. Turn it on in System Settings → Privacy & Security → Reminders.")
        }
        guard let list = store.defaultCalendarForNewReminders() else {
            throw RemindersError(errorDescription: "There's no list in Reminders to add them to.")
        }
        // Only the titles cross over: reminders themselves aren't Sendable.
        let have: Set<String> = await withCheckedContinuation { done in
            store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [list])) {
                done.resume(returning: Set(($0 ?? []).compactMap { $0.title?.lowercased() }))
            }
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        var added = 0
        for item in items where !have.contains(item.lowercased()) {
            let r = EKReminder(eventStore: store)
            r.calendar = list
            r.title = item
            r.notes = "From “\(title)”, \(date.formatted(date: .abbreviated, time: .shortened))"
            r.url = note
            if let due = detector?.firstMatch(in: item, range: NSRange(item.startIndex..., in: item))?.date, due > date {
                r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: due)
            }
            try store.save(r, commit: false)
            added += 1
        }
        try store.commit()
        log.notice("reminders: \(added) action items added")
        return added
    }
}
