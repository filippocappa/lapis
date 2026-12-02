import AppKit
import os
import UserNotifications

/// Five minutes before a meeting in Calendar, a notification with what was said the last time with the same
/// people (or the last meeting with the same name), and what was left open. Click it to open those notes.
///
/// Read from the last note's recap, so nothing is sent anywhere.
@MainActor
enum MeetingBrief {
    private static let log = Logger(subsystem: AppInfo.bundleID, category: "meetings")
    /// Events already told about, so each gets one notification.
    private static var sent: Set<String> = []
    private static var loop: Task<Void, Never>?

    static func start() {
        guard loop == nil else { return }
        UNUserNotificationCenter.current().delegate = Opener.shared
        loop = Task {
            while !Task.isCancelled {
                check()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private static func check() {
        guard Prefs.meetingBrief, Prefs.meetingCalendar else { return }
        let now = Date()
        let soon = MeetingCalendar.upcoming(days: 0).filter {
            $0.start > now.addingTimeInterval(60) && $0.start <= now.addingTimeInterval(5.5 * 60) && !sent.contains($0.id)
        }
        guard !soon.isEmpty else { return }
        let all = MeetingFile.all()
        for u in soon {
            sent.insert(u.id)
            guard let last = previous(for: u, in: all), let text = brief(last) else { continue }
            post(u, last: last, text: text)
        }
    }

    /// The latest note with someone who's invited speaking in it, or with the same title.
    static func previous(for u: MeetingCalendar.Upcoming, in all: [MeetingFile]) -> MeetingFile? {
        let title = plain(u.title)
        let people = u.people.filter { !$0.contains("@") }.map { $0.lowercased() }
        return all
            .filter { $0.started < u.start.addingTimeInterval(-30 * 60) }
            .sorted { $0.started > $1.started }
            .first { m in
                if !generic(title) && plain(m.title) == title { return true }
                let speakers = Set(MeetingImport.transcript(of: m.text).map { $0.speaker.lowercased() })
                // "Simone Maggi" in Calendar is "Simone Maggi" or just "Simone" in a note.
                return people.contains { p in speakers.contains(p) || speakers.contains(String(p.split(separator: " ").first ?? "")) }
            }
    }

    /// "Weekly sync, 3 Nov" → "weekly sync": what's left of a title to compare.
    private static func plain(_ t: String) -> String {
        t.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 1 }.joined(separator: " ")
    }

    private static func generic(_ t: String) -> Bool {
        ["", "meeting", "call", "zoom meeting", "google meet", "riunione", "chiamata", "microsoft teams meeting"].contains(t)
    }

    /// The first point of the summary, and the action items and questions still open.
    static func brief(_ m: MeetingFile) -> String? {
        let lines = m.text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "## Recap") else { return m.gist }
        let recap = lines[(start + 1)...].prefix { !$0.hasPrefix("## ") }
        var section = ""
        var summary: String?
        var open: [String] = []
        for l in recap {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("### ") { section = t.dropFirst(4).lowercased(); continue }
            let point: String
            if t.hasPrefix("- [ ] ") { point = String(t.dropFirst(6)) }
            else if t.hasPrefix("- ") && !t.lowercased().hasPrefix("- [x]") { point = String(t.dropFirst(2)) }
            else { continue }
            let clean = uncited(point).replacingOccurrences(of: "**", with: "")
            if section.contains("summary") || section.isEmpty { if summary == nil { summary = clean } }
            else if section.contains("action") || section.contains("question") { open.append(clean) }
        }
        var out = summary ?? m.gist ?? ""
        if !open.isEmpty { out += (out.isEmpty ? "" : "\n") + "Still open: " + open.prefix(2).joined(separator: "; ") }
        return out.isEmpty ? nil : out
    }

    /// "… sales were almost zero (8:17)" → without the time.
    private static func uncited(_ t: String) -> String {
        t.replacingOccurrences(of: #"\s*\(\d{1,2}:\d{2}(:\d{2})?([,;–-]\s*\d{1,2}:\d{2}(:\d{2})?)*\)\s*$"#, with: "",
                               options: .regularExpression)
    }

    private static func post(_ u: MeetingCalendar.Upcoming, last: MeetingFile, text: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let content = UNMutableNotificationContent()
            let minutes = max(1, Int((u.start.timeIntervalSinceNow / 60).rounded()))
            content.title = "\(u.title), in \(minutes) min"
            content.subtitle = "Last time: \(last.title), \(last.started.formatted(.dateTime.day().month(.abbreviated)))"
            content.body = text
            content.userInfo = ["note": last.url.path]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "brief " + u.id, content: content, trigger: nil))
        }
        log.notice("brief before a meeting: from a note of \(last.started.formatted(date: .numeric, time: .omitted), privacy: .public)")
    }

    /// Once ever: notes started without Parakeet send every piece of the meeting to Groq, and from 14 Dec 2026 the
    /// free plan allows 2 hours of audio a day and 30 minutes an hour, so one long call uses up the day's dictation
    /// too. Clicking the notification downloads Parakeet.
    static func suggestParakeet() {
        let key = "suggestedParakeet"
        guard LocalModels.shared.state(.parakeet) == .none, SpeechService.cloud?.service == .groq,
              !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let size = LocalModel.parakeet.size, model = LocalModel.parakeet.rawValue
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let content = UNMutableNotificationContent()
            content.title = "Keep meetings on this Mac"
            content.body = "These notes go to Groq, whose free plan allows 2 hours of audio a day. Click to download Parakeet (\(size)): it transcribes meetings here, better and for free."
            content.userInfo = ["download": model]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "suggest parakeet", content: content, trigger: nil))
        }
        log.notice("suggested downloading Parakeet")
    }

    /// Clicking the notification opens the notes it's about (or downloads the model it suggests).
    private final class Opener: NSObject, UNUserNotificationCenterDelegate {
        static let shared = Opener()

        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
            let info = response.notification.request.content.userInfo
            if let raw = info["download"] as? String {
                await MainActor.run { if let m = LocalModel(rawValue: raw) { LocalModels.shared.download(m) } }
                return
            }
            guard let path = info["note"] as? String else { return }
            await MainActor.run { MeetingLink.open(URL(fileURLWithPath: path)) }
        }

        // Shown even when Verbatim is the app in front.
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
            async -> UNNotificationPresentationOptions { [.banner, .sound] }
    }
}
