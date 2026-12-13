import Foundation
#if os(macOS)
import AppKit
#endif
import os

/// The email you send after a meeting: thanks, what was decided, who does what. Written from the recap and
/// addressed to the people invited in Calendar; you read it, change it, and send it from Mail.
enum MeetingFollowUp {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private static let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    /// Who it goes to: the people invited to the meeting's event in Calendar, and that event's name.
    @MainActor
    static func recipients(_ m: MeetingFile) -> (event: String?, emails: [String]) {
        guard MeetingCalendar.allowed, Prefs.meetingCalendar,
              let found = MeetingCalendar.meeting(at: m.started.addingTimeInterval(60),
                                                  as: .of(bundleID: m.bundleID, service: m.service)) else { return (nil, []) }
        return (found.title, found.emails)
    }

    #if os(macOS)
    /// Opens the email in Mail, ready to send. Without a Mail account set up it's copied instead.
    @MainActor
    static func open(to: [String], subject: String, body: String) throws {
        if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [body]) {
            service.recipients = to
            service.subject = subject
            service.perform(withItems: [body])
            log.notice("follow-up email opened in Mail, \(to.count) people to send it to")
        } else {
            Paster.copy("Subject: \(subject)\n\n\(body)")
            throw Failure(errorDescription: "Mail isn't set up on this Mac, so the email was copied: paste it where you write emails.")
        }
    }
    #endif

    static func draft(_ m: MeetingFile) async throws -> (subject: String, body: String) {
        let notes = recap(m)
        guard !notes.isEmpty else { throw Failure(errorDescription: "This meeting has no recap to write the email from yet.") }
        let me = NSFullUserName()
        let system = """
        You write the follow-up email someone sends after a meeting, from its notes. Short and friendly, like a \
        colleague writes it: a line of thanks, then what was decided and who does what by when, as short bullet \
        points with "- ", then one line to close. Plain text, no Markdown other than the bullets, no times in \
        brackets. Only what's in the notes. "You" in the notes is the sender\(me.isEmpty ? "" : ", \(me)"); sign with \
        their first name. Write in the language of the notes. When the meeting was is given exactly ("today", \
        "yesterday"…): use those words or none, never work it out yourself. The first line is the subject, starting with \
        "Subject: ", then a blank line, then the email.
        """
        let prompt = "Meeting: \(m.title), \(when(m.started)).\n\n\(notes)"
        let text: String
        if let claude = Chat.claude {
            text = try await Claude.send(prompt, system: system, key: claude.key, model: claude.model, effort: "low", maxTokens: 2000, what: "follow-up")
        } else if let target = Chat.chain(.main).first(where: { $0.service != .local }) {
            text = try await target.send([["role": "system", "content": system], ["role": "user", "content": prompt]],
                                         maxTokens: 2000, timeout: target.service == .groq ? 60 : 120, what: "follow-up")
        } else {
            throw Failure(errorDescription: "Writing the email needs a key for Claude, Groq or another service, and text not kept on this device.")
        }
        return split(text, fallback: "Follow-up: \(m.title)")
    }

    /// When the meeting was, said the way the email should say it: a model left to work it out from dates
    /// wrote "yesterday evening" about a meeting three hours before.
    static func when(_ started: Date, now: Date = .now) -> String {
        let cal = Calendar.current
        let part = switch cal.component(.hour, from: started) {
        case ..<12: "morning"
        case ..<18: "afternoon"
        default: "evening"
        }
        if cal.isDate(started, inSameDayAs: now) { return "today, this \(part)" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(started, inSameDayAs: y) { return "yesterday \(part)" }
        return "on \(started.formatted(.dateTime.weekday(.wide).day().month(.wide)))"
    }

    /// "Subject: …\n\nbody" → the two.
    static func split(_ text: String, fallback: String) -> (subject: String, body: String) {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        var subject = fallback
        if let first = lines.first, first.lowercased().hasPrefix("subject:") || first.lowercased().hasPrefix("oggetto:") {
            subject = first.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces)
            lines.removeFirst()
        }
        return (subject, lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The recap, and who was there.
    private static func recap(_ m: MeetingFile) -> String {
        let text = m.text
        guard let start = text.range(of: "## Recap") else { return "" }
        let end = text.range(of: "## Transcript", range: start.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
        let people = Set(MeetingImport.transcript(of: text).map(\.speaker)).filter { $0 != "Them" && !$0.hasPrefix("Person ") }
        return (people.isEmpty ? "" : "People: \(people.sorted().joined(separator: ", "))\n\n")
            + text[start.upperBound..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
