import AppKit
import os

/// The email you send after a meeting: thanks, what was decided, who does what. Written from the recap, opened
/// in Mail addressed to the people invited, for you to read and send.
enum MeetingFollowUp {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private static let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")

    /// Writes the email, then opens it in Mail. Without a Mail account set up it's copied instead.
    @MainActor
    static func compose(_ m: MeetingFile) async throws {
        let mail = try await draft(m)
        let to = MeetingCalendar.allowed && Prefs.meetingCalendar ? MeetingCalendar.emails(at: m.started.addingTimeInterval(60)) : []
        if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [mail.body]) {
            service.recipients = to
            service.subject = mail.subject
            service.perform(withItems: [mail.body])
        } else {
            Paster.copy("Subject: \(mail.subject)\n\n\(mail.body)")
            throw Failure(errorDescription: "Mail isn't set up on this Mac, so the email was copied: paste it where you write emails.")
        }
        log.notice("follow-up email written, \(to.count) people to send it to")
    }

    static func draft(_ m: MeetingFile) async throws -> (subject: String, body: String) {
        let notes = recap(m)
        guard !notes.isEmpty else { throw Failure(errorDescription: "This meeting has no recap to write the email from yet.") }
        let me = NSFullUserName()
        let system = """
        You write the follow-up email someone sends after a meeting, from its notes. Short and friendly, like a \
        colleague writes it: a line of thanks, then what was decided and who does what by when, as short bullet \
        points with "- ", then one line to close. Plain text, no Markdown other than the bullets, no times in \
        brackets. Only what's in the notes. "You" in the notes is the sender\(me.isEmpty ? "" : ", \(me)"); sign with \
        their first name. Write in the language of the notes. The first line is the subject, starting with \
        "Subject: ", then a blank line, then the email.
        """
        let prompt = "Today is \(Date.now.formatted(date: .complete, time: .omitted)).\nMeeting: \(m.title), "
            + "\(m.started.formatted(date: .complete, time: .shortened))\n\n\(notes)"
        let text: String
        if let key = Keychain.claudeKey, !Prefs.localOnly {
            text = try await Claude.send(prompt, system: system, key: key, effort: "low", maxTokens: 2000, what: "follow-up")
        } else if let key = Keychain.groqKey, !Prefs.localOnly {
            text = try await Groq.chat([["role": "system", "content": system], ["role": "user", "content": prompt]],
                                       key: key, model: Prefs.cleanupModel, maxTokens: 2000, timeout: 60)
        } else {
            throw Failure(errorDescription: "Writing the email needs a Claude or Groq key, and “Only this Mac” off.")
        }
        return split(text, fallback: "Follow-up: \(m.title)")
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
