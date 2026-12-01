import AppKit
import SwiftUI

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

/// A meeting to show on the Meetings page. The notch and the menu bar open notes here, not in whatever app opens .md files.
@MainActor
@Observable
final class MeetingLink {
    static let shared = MeetingLink()
    var url: URL?

    static func open(_ url: URL) {
        shared.url = url
        WindowRouter.show(WindowID.main)
    }
}

extension MeetingCalendar.Upcoming {
    /// "Zoom", "Google Meet"…, from the link.
    var serviceName: String? { service.flatMap { MeetingIcon.names[$0] } }

    /// "Today 18:00–19:00", "Now, until 19:00", "Thu 3 Dec 10:00–11:00".
    var when: String {
        let cal = Calendar.current
        let from = start.formatted(date: .omitted, time: .shortened), to = end.formatted(date: .omitted, time: .shortened)
        if start <= Date() { return "Now, until \(to)" }
        if cal.isDateInToday(start) { return "Today \(from)–\(to)" }
        if cal.isDateInTomorrow(start) { return "Tomorrow \(from)–\(to)" }
        return "\(start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \(from)–\(to)"
    }

    /// Opens the call. A Zoom link goes straight to the Zoom app when it's installed, not to a browser tab first.
    func join() {
        guard let link else { return }
        if link.host?.lowercased().hasSuffix("zoom.us") == true, link.path.hasPrefix("/j/"),
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: "us.zoom.xos") != nil {
            var c = URLComponents()
            c.scheme = "zoommtg"; c.host = "zoom.us"; c.path = "/join"
            let pwd = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "pwd" } ?? []
            c.queryItems = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(link.path.dropFirst(3)))] + pwd
            if let url = c.url, NSWorkspace.shared.open(url) { return }
        }
        NSWorkspace.shared.open(link)
    }
}

extension MeetingCalendar.Upcoming {
    /// Started, and notes were already taken in it (the call ended before the Calendar event did): it's not
    /// up next any more.
    func hadNotes(in meetings: [MeetingFile]) -> Bool {
        start <= Date() && meetings.contains { $0.started >= start.addingTimeInterval(-15 * 60) && $0.started < end }
    }
}

/// Turns on reading Calendar, asking macOS first.
@MainActor
func turnOnCalendar() {
    Task {
        if await MeetingCalendar.requestAccess() { UserDefaults.standard.set(true, forKey: Prefs.Key.meetingCalendar) }
    }
}

struct MeetingsView: View {
    @State private var meetings: [MeetingFile] = []
    /// The meeting open full page; nil shows the list.
    @State private var open: URL?
    @State private var search = ""
    /// What to look for inside the open meeting.
    @State private var find = ""
    @State private var confirmDelete: MeetingFile?
    @State private var asking = false
    /// The ways to start notes, open under the Take Notes button.
    @State private var starting = false
    /// Where the Take Notes button and this page are in the window, to drop its panel under it.
    @State private var startFrame: CGRect = .zero
    @State private var pageFrame: CGRect = .zero
    /// A time Ask's answer pointed to ("12:34"): the open meeting shows that line.
    @State private var seek: String?
    @State private var upcoming: [MeetingCalendar.Upcoming] = []
    @AppStorage(Prefs.Key.meetingCalendar) private var calendarOn = false
    private var controller: MeetingController { .shared }
    private var importer: MeetingImport { .shared }

    private var filtered: [MeetingFile] {
        search.isEmpty ? meetings : meetings.filter { $0.text.localizedCaseInsensitiveContains(search) }
    }

    private var sections: [(day: Date, items: [MeetingFile])] {
        var out: [(Date, [MeetingFile])] = []
        for m in filtered {
            let day = Calendar.current.startOfDay(for: m.started)
            if out.last?.0 == day { out[out.count - 1].1.append(m) } else { out.append((day, [m])) }
        }
        return out
    }

    private var opened: MeetingFile? { open.flatMap { u in meetings.first { $0.url == u } } }

    var body: some View {
        Group {
            if meetings.isEmpty && upcoming.isEmpty {
                ContentUnavailableView {
                    Label("No meetings yet", systemImage: "video")
                } description: {
                    Text("When a call starts in Zoom, Meet, Teams or another call app, \(AppInfo.name) offers to take notes. For a meeting in the room, start In Person and leave the Mac on the table. Each meeting gets a recap and a transcript here. You can also drop a recording here.")
                } actions: {
                    HStack {
                        Button("Take Notes Now") { controller.start() }
                        Button("In Person") { controller.startInPerson() }
                        Button("Transcribe a Recording…") { importer.pick() }
                    }
                    .buttonStyle(.glass)
                }
            } else if let m = opened {
                MeetingDetail(meeting: m, live: isLive(m), note: note(m), find: $find, seek: $seek, changed: reload, trash: { confirmDelete = m })
                    .id(m.url)
            } else {
                feed
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pageFrame = $0 }
        .dropdown(isPresented: $starting, anchor: startFrame.offsetBy(dx: -pageFrame.minX, dy: -pageFrame.minY), edge: .leading) {
            TakeNotesPanel(call: { controller.start() }, inPerson: { controller.startInPerson() }, recording: { importer.pick() })
        }
        .navigationTitle("Meetings")
        // Like the other pages: no title in the toolbar, and no bar behind it when the pointer goes up there.
        .toolbarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // Inside a meeting the field looks in that meeting; back in the list, across all of them.
        .searchable(text: opened == nil ? $search : $find, placement: .toolbar,
                    prompt: opened == nil ? "Search meetings" : "Find words in this note")
        .onChange(of: open) { find = "" }
        .toolbar {
            if opened != nil {
                ToolbarItem(placement: .navigation) {
                    Button { open = nil } label: { Label("Back", systemImage: "chevron.left") }
                        .keyboardShortcut("[", modifiers: .command)
                        .help("Back to all meetings")
                }
            }
            ToolbarItem {
                if controller.isRecording {
                    Button { controller.stop() } label: {
                        Label("Stop Notes", systemImage: "stop.fill").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glass)
                    .help("Stop and write the recap")
                } else {
                    // Red glass: the toolbar's own prominent button, so it's the same size as the rest, with a
                    // see-through red rather than a flat one.
                    Button { withAnimation(.snappy(duration: 0.22)) { starting.toggle() } } label: {
                        Label("Take Notes", systemImage: "record.circle").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color(nsColor: .systemRed).opacity(0.7))
                    .help("Start notes for a call, a meeting in the room, or a recording")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { startFrame = $0 }
                }
            }
            .sharedBackgroundVisibility(.hidden)
            // Ask works on both: all meetings from the list, only this one inside it.
            ToolbarItem {
                Button { asking = true } label: {
                    Label("Ask", systemImage: "sparkles").labelStyle(.titleAndIcon)
                }
                .help(opened == nil ? "Ask a question about all your meetings" : "Ask a question about this meeting")
                .disabled(meetings.isEmpty)
            }
            // Inside a meeting the rest is about all meetings, so it goes.
            if opened == nil {
                // Its own capsule, not joined to Ask's.
                ToolbarSpacer(.fixed)
                ToolbarItem {
                    Button { NSWorkspace.shared.open(MeetingNotes.folder) } label: { Label("Show Folder", systemImage: "folder") }
                }
            }
        }
        .confirmationDialog("Move “\(confirmDelete?.title ?? "")” to the Trash?", isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let m = confirmDelete { try? FileManager.default.trashItem(at: m.url, resultingItemURL: nil) }
                confirmDelete = nil
                reload()
            }
        }
        // Files change while a call is being written, and the recap lands after it ends.
        .task {
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onChange(of: MeetingLink.shared.url, initial: true) { _, new in
            guard let new else { return }
            search = ""
            reload()
            open = new
            MeetingLink.shared.url = nil
        }
        .onChange(of: importer.file) { _, new in if let new { reload(); open = new } }
        #if DEBUG
        // -openMeeting <path> opens one meeting at launch, for checking the page.
        .onAppear {
            // -demoAsk YES / -demoStart YES: the Ask window, or the ways to start notes.
            asking = UserDefaults.standard.bool(forKey: "demoAsk")
            starting = UserDefaults.standard.bool(forKey: "demoStart")
            guard let path = UserDefaults.standard.string(forKey: "openMeeting") else { return }
            open = URL(fileURLWithPath: path)
            // -demoPlayer YES: the recording's player, paused a few seconds in.
            if UserDefaults.standard.bool(forKey: "demoPlayer"), let m = MeetingFile(url: URL(fileURLWithPath: path)),
               let r = MeetingRecording.existing(for: m.started) {
                NotePlayer.shared.play(r, at: 3)
                NotePlayer.shared.toggle()
            }
            // -demoImproved YES: the box Improve leaves on the note.
            if UserDefaults.standard.bool(forKey: "demoImproved") {
                let old = MeetingImport.transcript(of: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
                MeetingImport.shared.improved = (URL(fileURLWithPath: path),
                                                 "2 voices, 1 without a name · 48 lines · 2,910 words",
                                                 MeetingImport.describe(old))
            }
        }
        #endif
        .onChange(of: search) { _, new in if !new.isEmpty { open = nil } }
        .sheet(isPresented: $asking) {
            MeetingAskView(meeting: opened, seek: { time in
                asking = false
                seek = time
            }) { m in
                search = ""
                open = m.url
                asking = false
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            importer.add(urls)
            return true
        }
        .alert(importer.lastError ?? "", isPresented: Binding(
            get: { importer.lastError != nil }, set: { if !$0 { importer.lastError = nil } })) {
            Button("OK") {}
        }
    }

    // MARK: Feed

    private var feed: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if search.isEmpty {
                    if !calendarOn || !MeetingCalendar.allowed {
                        HStack(spacing: 10) {
                            Image(systemName: "calendar").foregroundStyle(.secondary)
                            Text("See your next meetings here, with Join.").foregroundStyle(.secondary)
                            Spacer()
                            Button("Show Meetings from Calendar") { turnOnCalendar() }.buttonStyle(.glass)
                        }
                        .padding(14)
                        .boxed()
                    } else if let next = upcoming.first {
                        UpNext(event: next, recording: controller.isRecording, elapsed: controller.elapsed)
                        let later = upcoming.dropFirst().prefix(4)
                        if !later.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(Array(later.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { Divider().padding(.leading, 46) }
                                    LaterRow(event: e)
                                }
                            }
                            .boxed()
                            .padding(.top, 10)
                        }
                    }
                }
                ForEach(sections, id: \.day) { section in
                    Text(header(section.day))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.top, 26).padding(.bottom, 8).padding(.leading, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(section.items.enumerated()), id: \.element.id) { i, m in
                            if i > 0 { Divider().padding(.leading, 58) }
                            MeetingCard(meeting: m, live: isLive(m), note: note(m)) { open = m.url }
                                .contextMenu {
                                    Button("Open in Editor") { NSWorkspace.shared.open(m.url) }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.url]) }
                                    Divider()
                                    Button("Move to Trash", role: .destructive) { confirmDelete = m }
                                }
                        }
                    }
                    .boxed()
                }
                if !search.isEmpty && filtered.isEmpty {
                    ContentUnavailableView.search(text: search).padding(.top, 40)
                }
            }
            .frame(maxWidth: 1000)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private func isLive(_ m: MeetingFile) -> Bool {
        (controller.isRecording && controller.lastFile == m.url) || importer.file == m.url
    }

    /// What a recording being transcribed is up to.
    private func note(_ m: MeetingFile) -> String? { importer.file == m.url ? importer.status : nil }

    private func reload() {
        let fresh = MeetingFile.all()
        if fresh != meetings { meetings = fresh }
        let next = MeetingCalendar.upcoming().filter { controller.isRecording || !$0.hadNotes(in: fresh) }
        if next != upcoming { upcoming = next }
        if let o = open, !meetings.contains(where: { $0.url == o }) { open = nil }
    }

    private func header(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

private extension View {
    /// A rounded panel on the page, for a group of rows or a part of the recap.
    func boxed(_ radius: CGFloat = 14) -> some View {
        background(.fill.quinary, in: .rect(cornerRadius: radius))
            .clipShape(.rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.separator.opacity(0.6)))
    }
}

/// The app or service a meeting was in: the app's own icon (Zoom, not zoom.us's favicon), a service's logo,
/// or a symbol for a recording, a meeting in the room or a calendar event with no call.
struct MeetingIcon: View {
    let bundleID: String?
    let service: String?
    var size: CGFloat = 28

    /// Call services that have a Mac app, to show its icon when it's installed.
    static let apps = ["zoom.us": "us.zoom.xos", "teams.microsoft.com": "com.microsoft.teams2", "webex.com": "Cisco-Systems.Spark"]
    static let names = ["zoom.us": "Zoom", "meet.google.com": "Google Meet", "teams.microsoft.com": "Teams",
                        "webex.com": "Webex", "whereby.com": "Whereby", "meet.jit.si": "Jitsi"]

    var body: some View {
        if service == MeetingNotes.recordingService || service == MeetingNotes.inPersonService {
            symbol(service == MeetingNotes.inPersonService ? "person.2.fill" : "waveform")
        } else if let service, let app = Self.apps[service], NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil {
            AppIconView(bundleID: app, size: size)
        } else if let service, let logo = ServiceLogos.shared.image(service) {
            Image(nsImage: logo).resizable().interpolation(.high).frame(width: size * 0.8, height: size * 0.8)
                .clipShape(.rect(cornerRadius: size * 0.18)).frame(width: size, height: size)
        } else if let bundleID, !bundleID.isEmpty {
            AppIconView(bundleID: bundleID, size: size)
        } else {
            symbol("calendar")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: size * 0.82, height: size * 0.82)
            .background(.quaternary, in: .rect(cornerRadius: size * 0.2))
            .frame(width: size, height: size)
    }
}

/// The next meeting in Calendar, big, with a countdown and Join.
private struct UpNext: View {
    let event: MeetingCalendar.Upcoming
    let recording: Bool
    let elapsed: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let now = ctx.date
            VStack(alignment: .leading, spacing: 14) {
                status(now)
                HStack(spacing: 16) {
                    MeetingIcon(bundleID: nil, service: event.service, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title).font(.heroTitle).lineLimit(2)
                        Text(subtitle(now)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    if event.link != nil {
                        Button { event.join() } label: { Text("Join").padding(.horizontal, 10) }
                            .buttonStyle(.glassProminent).controlSize(.extraLarge).tint(.blue)
                            .help(event.link?.absoluteString ?? "")
                    }
                }
            }
            .padding(20)
            .boxed(18)
        }
    }

    @ViewBuilder private func status(_ now: Date) -> some View {
        let minutes = Int(event.start.timeIntervalSince(now) / 60)
        Group {
            if event.start <= now {
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Text("Now, until \(event.end.shortTime)").foregroundStyle(.red)
                }
            } else if minutes < 10 {
                Text(minutes < 1 ? "Starts now" : "Starts in \(minutes) min").foregroundStyle(Color.accentColor)
            } else {
                Text("Up next · \(countdown(now))").foregroundStyle(.secondary)
            }
        }
        .font(.subheadline.weight(.semibold))
    }

    private func countdown(_ now: Date) -> String {
        let minutes = Int(event.start.timeIntervalSince(now) / 60)
        let cal = Calendar.current
        if minutes < 60 { return "in \(minutes) min" }
        if minutes < 24 * 60 { return "in \(minutes / 60) h" }
        if cal.isDateInTomorrow(event.start) { return "tomorrow" }
        return event.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    private func subtitle(_ now: Date) -> String {
        if recording && event.start <= now { return "Taking notes · \(max(1, elapsed / 60)) min" }
        return ([event.when, event.serviceName, event.location].compactMap { $0 }).joined(separator: " · ")
    }
}

/// A meeting later on, small.
private struct LaterRow: View {
    let event: MeetingCalendar.Upcoming

    var body: some View {
        HStack(spacing: 12) {
            MeetingIcon(bundleID: nil, service: event.service, size: 22)
            Text(event.title).lineLimit(1)
            Spacer(minLength: 8)
            Text(event.when).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            if event.link != nil {
                Button("Join") { event.join() }.buttonStyle(.glass).controlSize(.small)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// A past meeting in the list: what it was, when, and the recap's first point.
private struct MeetingCard: View {
    let meeting: MeetingFile
    let live: Bool
    var note: String?
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 14) {
                MeetingIcon(bundleID: meeting.bundleID, service: meeting.service, size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.title).font(.body.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        if let note {
                            ProgressView().controlSize(.mini)
                            Text(note)
                        } else if live {
                            Circle().fill(.red).frame(width: 6, height: 6)
                            Text("Taking notes")
                        } else {
                            Text(meta)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if let gist = meeting.gist, !live {
                        Text(gist).font(.callout).foregroundStyle(.secondary).lineLimit(2).padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(hover ? AnyShapeStyle(.fill.quaternary) : AnyShapeStyle(.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    private var meta: String {
        var parts = [meeting.started.shortTime]
        if let l = meeting.length { parts.append(l) }
        if meeting.actionItems > 0 { parts.append(meeting.actionItems == 1 ? "1 action item" : "\(meeting.actionItems) action items") }
        return parts.joined(separator: " · ")
    }
}

private extension Font {
    /// The next meeting's title: the page titles' type, a size down.
    static var heroTitle: Font {
        UserDefaults.standard.bool(forKey: "sansTitles")
            ? .system(size: 24, weight: .semibold)
            : .system(size: 26, weight: .medium, design: .serif)
    }
}

/// Each person's colour on a meeting page: yours blue, a voice with no name ("Person 2", "Them") grey, and
/// everyone else one of the palette's, in order of who spoke most, so the people in one meeting don't share one.
struct SpeakerColors {
    var order: [String] = []
    static let palette: [Color] = [.orange, .purple, .teal, .pink, .green, .indigo, .brown, .mint, .red, .cyan]

    static func unnamed(_ name: String) -> Bool { name == "Them" || name.hasPrefix("Person ") }

    func color(_ name: String) -> Color {
        if name == "You" { return .blue }
        if Self.unnamed(name) { return Color(nsColor: .systemGray) }
        let named = order.filter { $0 != "You" && !Self.unnamed($0) }
        // Someone who didn't speak (an action item's owner): the same colour every time.
        let i = named.firstIndex(of: name) ?? name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        // More people than colours: the two who spoke most keep theirs to themselves.
        let n = Self.palette.count
        return Self.palette[i < n ? i : 2 + (i - n) % (n - 2)]
    }
}

extension EnvironmentValues {
    @Entry var speakerColors = SpeakerColors()
}

/// A speaker's initials in a circle of their colour.
private struct SpeakerAvatar: View {
    let name: String
    var size: CGFloat = 28
    @Environment(\.speakerColors) private var colors

    private var initials: String {
        if name.hasPrefix("Person "), let n = Int(name.dropFirst(7)) { return "\(n)" }
        let words = name.split(separator: " ").prefix(2)
        return words.compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * (initials.count > 1 ? 0.36 : 0.44), weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(colors.color(name).gradient, in: .circle)
    }
}

// MARK: Detail

private struct MeetingDetail: View {
    let meeting: MeetingFile
    let live: Bool
    var note: String?
    @Binding var find: String
    /// A time to show in the transcript, from an Ask answer.
    @Binding var seek: String?
    let changed: () -> Void
    let trash: () -> Void
    /// Where it was, from Calendar, for notes written before the location was saved in them.
    @State private var foundLocation: String?
    @State private var copied = false
    /// The transcript line a recap point was clicked for: scrolled to, and lit for a moment.
    @State private var jump: Int?
    @State private var lit: Int?
    /// Writing the follow-up email, or adding to Reminders: the share button spins meanwhile.
    @State private var working = false
    /// The call's audio, when it was kept.
    @State private var recording: URL?
    @State private var followUp = false
    /// The Improve and ⋯ panels, and where their buttons are.
    @State private var improving = false
    @State private var more = false
    @State private var actionsFrame: CGRect = .zero

    private enum Block: Hashable {
        case section(String), heading(String), bullet(String), task(String, done: Bool, line: Int)
        case line(time: String, speaker: String, text: String, line: Int), note(String), text(String)
    }

    /// The page read from the file once per change of its text: clicking around redraws it many times.
    @MainActor private static var parsed: (text: String, blocks: [Block])?

    private var blocks: [Block] {
        if let p = Self.parsed, p.text == meeting.text { return p.blocks }
        let b = parse()
        Self.parsed = (meeting.text, b)
        return b
    }

    private func parse() -> [Block] {
        var out: [Block] = []
        var titleSeen = false
        for (i, raw) in meeting.text.components(separatedBy: "\n").enumerated() {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("<!--") { continue }
            if l.hasPrefix("# ") && !titleSeen { titleSeen = true; continue }
            if l.hasPrefix("## ") { out.append(.section(String(l.dropFirst(3)))) }
            else if l.hasPrefix("### ") { out.append(.heading(String(l.dropFirst(4)))) }
            else if l.hasPrefix("- [ ] ") { out.append(.task(String(l.dropFirst(6)), done: false, line: i)) }
            else if l.lowercased().hasPrefix("- [x] ") { out.append(.task(String(l.dropFirst(6)), done: true, line: i)) }
            else if l.hasPrefix("- ") || l.hasPrefix("* ") { out.append(.bullet(String(l.dropFirst(2)))) }
            else if l.hasPrefix("**"), let end = l.range(of: ":**") {
                let head = l[l.index(l.startIndex, offsetBy: 2)..<end.lowerBound].split(separator: " ", maxSplits: 1)
                out.append(.line(time: head.first.map(String.init) ?? "", speaker: head.count > 1 ? String(head[1]) : "Them",
                                 text: String(l[end.upperBound...]).trimmingCharacters(in: .whitespaces), line: i))
            }
            else if l.hasPrefix("_") && l.hasSuffix("_") { out.append(.note(String(l.dropFirst().dropLast()))) }
            else if out.isEmpty { continue } // the date line, shown in the header
            else { out.append(.text(l)) }
        }
        return out
    }

    /// The page in parts: the recap grouped under its headings, the transcript, and anything else as it is.
    private enum Part {
        case recap([Group]), transcript([Block]), plain(Block)
    }

    private struct Group {
        var title: String?
        var items: [Block] = []
        var isPair: Bool {
            guard let t = title?.lowercased() else { return false }
            return t.contains("decision") || t.contains("question")
        }
    }

    private var parts: [Part] {
        var out: [Part] = []
        for b in blocks {
            if case let .section(s) = b {
                let s = s.lowercased()
                if s == "recap" { out.append(.recap([])); continue }
                if s == "transcript" { out.append(.transcript([])); continue }
                out.append(.plain(b)); continue
            }
            switch out.last {
            case var .recap(groups)?:
                if case let .heading(h) = b { groups.append(Group(title: h)) }
                else if groups.isEmpty { groups.append(Group(title: nil, items: [b])) }
                else { groups[groups.count - 1].items.append(b) }
                out[out.count - 1] = .recap(groups)
            case var .transcript(lines)?:
                lines.append(b)
                out[out.count - 1] = .transcript(lines)
            default:
                out.append(.plain(b))
            }
        }
        return out
    }

    /// Everyone in the transcript, in order of first line.
    private var speakers: [String] {
        var out: [String] = []
        for case let .line(_, s, _, _) in blocks where !out.contains(s) { out.append(s) }
        return out
    }

    /// How much each person spoke, by words, most first.
    private var shares: [(name: String, share: Double)] {
        var words: [String: Int] = [:]
        for case let .line(_, s, t, _) in blocks { words[s, default: 0] += t.split(separator: " ").count }
        let total = Double(words.values.reduce(0, +))
        guard total > 0 else { return [] }
        return words.map { ($0.key, Double($0.value) / total) }.sorted { $0.share > $1.share }
    }

    private var location: String? { meeting.location ?? foundLocation }

    var body: some View {
        let keys = keyLines
        ScrollViewReader { proxy in
            ScrollView {
                // Lazy: a long call has hundreds of lines, and laying them all out made scrolling stutter.
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                    if let i = MeetingImport.shared.improved, i.url.standardizedFileURL == meeting.url.standardizedFileURL {
                        improved(before: i.before, after: i.after).padding(.top, 18)
                    }
                    if !find.trimmingCharacters(in: .whitespaces).isEmpty {
                        found(find.trimmingCharacters(in: .whitespaces))
                    } else {
                        if shares.count > 1 { spoke.padding(.top, 18) }
                        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                            switch part {
                            case let .recap(groups): recap(groups)
                            case let .transcript(lines): transcript(lines, keys: keys)
                            case let .plain(b): view(b)
                            }
                        }
                    }
                }
                .font(.system(size: 14.5))
                .frame(maxWidth: 1200, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
            .onChange(of: jump) { _, line in
                guard let line else { return }
                jump = nil
                proxy.scrollTo(line, anchor: .center)
                lit = line
                Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    if lit == line { withAnimation(.smooth) { lit = nil } }
                }
            }
        }
        .coordinateSpace(.named("detail"))
        .dropdown(isPresented: $improving, anchor: actionsFrame) { improvePanel }
        .dropdown(isPresented: $more, anchor: actionsFrame) { morePanel }
        .environment(\.speakerColors, SpeakerColors(order: shares.map(\.name)))
        .onChange(of: seek, initial: true) { _, time in
            guard let time else { return }
            seek = nil
            find = ""
            guard let l = line(at: time) else { return }
            // After the sheet has gone, so the scroll is seen.
            Task { try? await Task.sleep(for: .milliseconds(250)); jump = l }
        }
        .safeAreaInset(edge: .bottom) {
            if let r = recording, NotePlayer.shared.url == r { PlayerBar().padding(.horizontal, 36).padding(.bottom, 14) }
        }
        .onDisappear { if NotePlayer.shared.url == recording { NotePlayer.shared.stop() } }
        .task(id: meeting.url) {
            recording = live ? nil : MeetingRecording.existing(for: meeting.started)
            if meeting.location == nil { foundLocation = MeetingCalendar.location(at: meeting.started.addingTimeInterval(60)) }
        }
    }

    // MARK: Search

    /// The lines that say what's searched for. Click one to see it in the whole transcript.
    @ViewBuilder private func found(_ q: String) -> some View {
        let hits: [(time: String, speaker: String, text: String, line: Int)] = blocks.compactMap {
            guard case let .line(time, speaker, text, line) = $0,
                  text.localizedCaseInsensitiveContains(q) || speaker.localizedCaseInsensitiveContains(q) else { return nil }
            return (time, speaker, text, line)
        }
        Text(hits.isEmpty ? "Nothing in this meeting says “\(q)”." : hits.count == 1 ? "1 line" : "\(hits.count) lines")
            .font(.callout).foregroundStyle(.secondary)
            .padding(.top, 28).padding(.bottom, 6)
        ForEach(hits, id: \.line) { h in
            Button {
                find = ""
                Task { try? await Task.sleep(for: .milliseconds(80)); jump = h.line }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    SpeakerAvatar(name: h.speaker).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(h.speaker).font(.callout.weight(.semibold))
                            Text(h.time).font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                        }
                        Text(Self.highlight(h.text, q)).lineSpacing(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .background(.fill.quinary, in: .rect(cornerRadius: 10))
            .padding(.horizontal, -10).padding(.bottom, 6)
            .help("Show it in the transcript")
        }
    }

    private static func highlight(_ text: String, _ q: String) -> AttributedString {
        var s = AttributedString(text)
        var from = s.startIndex
        while from < s.endIndex, let r = s[from...].range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
            s[r].backgroundColor = Color.yellow.opacity(0.35)
            s[r].foregroundColor = .primary
            from = r.upperBound
        }
        return s
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            MeetingIcon(bundleID: meeting.bundleID, service: meeting.service, size: 46)
            VStack(alignment: .leading, spacing: 5) {
                Text(meeting.title).font(.pageTitle).lineLimit(2)
                HStack(spacing: 6) {
                    if let note {
                        ProgressView().controlSize(.small)
                        Text("\(note). The transcript fills in as it goes.")
                    } else if live {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text("Taking notes now. The transcript fills in as you talk.")
                    } else {
                        Text(meeting.started.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().hour().minute()))
                        if let l = meeting.length { Text("·"); Text(l) }
                    }
                    if location != nil || !live {
                        Text("·")
                        PlaceField(place: location, save: setLocation)
                    }
                }
                .lineLimit(1)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            actions
                .padding(.top, 6)
                .sheet(isPresented: $followUp) { FollowUpView(meeting: meeting) }
                #if DEBUG
                // -demoFollowUp / -demoMore / -demoImprove YES: the follow-up email's window, or a panel open.
                .onAppear {
                    let d = UserDefaults.standard
                    if d.bool(forKey: "demoFollowUp") { followUp = true }
                    if d.bool(forKey: "demoMore") { more = true }
                    if d.bool(forKey: "demoImprove") { improving = true }
                }
                #endif
        }
    }

    /// Copy, Improve and the rest, as three icons in one glass capsule like the toolbar's. Improve and ⋯ drop
    /// a panel under them.
    private var actions: some View {
        HStack(spacing: 0) {
            Button {
                Paster.copy(MeetingExport.markdown(meeting))
                withAnimation { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation { copied = false }
                }
            } label: {
                ActionIcon(symbol: copied ? "checkmark" : "doc.on.doc")
            }
            .help("Copy the recap and the transcript, to paste anywhere")
            Button { withAnimation(.snappy(duration: 0.22)) { improving.toggle(); more = false } } label: {
                ActionIcon(symbol: "wand.and.stars", on: improving)
            }
            .disabled(live)
            .help("Improve: make these notes again")
            Button { withAnimation(.snappy(duration: 0.22)) { more.toggle(); improving = false } } label: {
                if working { ProgressView().controlSize(.small).frame(width: 40, height: 32) }
                else { ActionIcon(symbol: "ellipsis", on: more) }
            }
            .help("Follow-up email, Reminders, save as a file, Move to Trash")
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detail")) } action: { actionsFrame = $0 }
    }

    private var improvePanel: some View {
        DropPanel {
            DropNote(text: "Make these notes again")
            DropRow(symbol: "waveform", tint: Color(nsColor: .systemPurple), title: "From a Better Recording…",
                    detail: "Like the video Zoom or Drive keeps. Names and times carry over.") {
                MeetingImport.shared.pickImprove(meeting)
            }
            DropRow(symbol: "person.text.rectangle", tint: Color(nsColor: .systemIndigo), title: "Names and Recap Again",
                    detail: "Same transcript: who said what, and a new recap.") {
                MeetingImport.shared.improve(meeting, with: nil)
            }
            DropDivider()
            DropNote(text: "The note as it is now goes to the Trash first, in case you liked it better.")
        }
    }

    private var morePanel: some View {
        let todo = openItems
        return DropPanel {
            DropRow(symbol: "envelope.fill", tint: Color(nsColor: .systemBlue), title: "Follow-up Email…",
                    detail: "Thanks, decisions and who does what, to read before it goes to Mail.") { followUp = true }
                .disabled(live)
            DropRow(symbol: "checklist", tint: Color(nsColor: .systemOrange), title: "Add to Reminders",
                    detail: todo.isEmpty ? "No open action items." : todo.count == 1 ? "The open action item." : "The \(todo.count) open action items.") {
                run {
                    let n = try await MeetingCalendar.remind(todo, from: meeting.title, on: meeting.started, note: meeting.url)
                    if n == 0 { MeetingImport.shared.lastError = "They're in Reminders already." }
                }
            }
            .disabled(todo.isEmpty || working)
            if let r = recording {
                DropRow(symbol: "play.fill", tint: Color(nsColor: .systemPink), title: "Play the Recording",
                        detail: "Or hover a line of the transcript to hear it.") { NotePlayer.shared.play(r, at: 0) }
            }
            DropDivider()
            HStack(spacing: 6) {
                Text("Save as").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                ForEach(MeetingExport.Format.allCases, id: \.self) { f in
                    SaveChip(title: f.rawValue) { more = false; MeetingExport.save(meeting, as: f) }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .disabled(live)
            DropRow(symbol: "folder.fill", tint: Color(nsColor: .systemGray), title: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([meeting.url])
            }
            DropRow(symbol: "square.and.pencil", tint: Color(nsColor: .systemGray), title: "Open in Editor") {
                NSWorkspace.shared.open(meeting.url)
            }
            DropDivider()
            DropRow(symbol: "trash.fill", tint: Color(nsColor: .systemRed), title: "Move to Trash", destructive: true, action: trash)
        }
    }

    /// What Improve changed, until it's closed.
    private func improved(before: String, after: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wand.and.stars").foregroundStyle(.secondary).padding(.top, 2)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                GridRow {
                    Text("Before").foregroundStyle(.secondary)
                    Text(before).foregroundStyle(.secondary)
                }
                GridRow {
                    Text("Now").fontWeight(.medium)
                    Text(after)
                }
                Text("The note as it was is in the Trash, if this one came out worse.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .gridCellColumns(2)
                    .padding(.top, 3)
            }
            .font(.callout)
            Spacer(minLength: 8)
            Button { MeetingImport.shared.improved = nil } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .help("Close")
        }
        .padding(14)
        .boxed(12)
    }

    /// A thin bar of who spoke how much, and the numbers under it.
    private var spoke: some View {
        let shares = shares
        let colors = SpeakerColors(order: shares.map(\.name))
        var legend = AttributedString()
        for (i, s) in shares.enumerated() {
            var dot = AttributedString("● ")
            dot.foregroundColor = colors.color(s.name)
            var label = AttributedString("\(s.name) \(Int((s.share * 100).rounded()))%" + (i < shares.count - 1 ? "    " : ""))
            label.foregroundColor = .secondary
            legend += dot + label
        }
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(shares, id: \.name) { s in
                        Capsule().fill(colors.color(s.name).gradient)
                            .frame(width: max(3, (geo.size.width - CGFloat(shares.count - 1) * 2) * s.share))
                    }
                }
            }
            .frame(height: 6)
            Text(legend).font(.caption).monospacedDigit().lineSpacing(3)
        }
    }

    // MARK: Recap

    @ViewBuilder private func recap(_ groups: [Group]) -> some View {
        Text("Recap").font(.title3.weight(.semibold)).padding(.top, 28).padding(.bottom, 2)
        ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
            if !g.isPair { group(g) }
        }
        let pair = groups.filter { $0.isPair && !$0.items.isEmpty }
        if !pair.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(pair.enumerated()), id: \.offset) { _, g in
                    VStack(alignment: .leading, spacing: 0) {
                        if let t = g.title { heading(t).padding(.bottom, 6) }
                        ForEach(Array(g.items.enumerated()), id: \.offset) { _, b in view(b) }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .boxed(12)
                }
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder private func group(_ g: Group) -> some View {
        if let t = g.title { heading(t).padding(.top, 18).padding(.bottom, 6) }
        let tasks = g.items.compactMap { b -> (String, Bool, Int)? in
            if case let .task(t, done, line) = b { return (t, done, line) }
            return nil
        }
        if !tasks.isEmpty && tasks.count == g.items.count {
            VStack(spacing: 0) {
                ForEach(Array(tasks.enumerated()), id: \.offset) { i, task in
                    if i > 0 { Divider() }
                    taskRow(task.0, done: task.1, line: task.2)
                }
            }
            .boxed(12)
        } else {
            ForEach(Array(g.items.enumerated()), id: \.offset) { _, b in view(b) }
        }
    }

    private static func icon(_ heading: String) -> (name: String, color: Color) {
        let l = heading.lowercased()
        return l.contains("summary") ? ("text.alignleft", .secondary)
            : l.contains("decision") ? ("checkmark.seal.fill", .green)
            : l.contains("action") ? ("checklist", .orange)
            : l.contains("question") ? ("questionmark.circle", .secondary) : ("number", .secondary)
    }

    private func heading(_ t: String) -> some View {
        let icon = Self.icon(t)
        return Label {
            Text(t).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: icon.name).foregroundStyle(icon.color)
        }
        .font(.callout.weight(.semibold))
    }

    // MARK: Key points

    /// "… sales were almost zero (8:17)" → the point, and the times in the transcript it comes from.
    static func cited(_ t: String) -> (text: String, times: [String]) {
        let time = "\\d{1,2}:\\d{2}(?::\\d{2})?"
        guard let r = t.range(of: "\\s*\\((\(time))(\\s*[,;]\\s*\(time))*\\)\\s*$", options: .regularExpression) else { return (t, []) }
        let times = t[r].components(separatedBy: CharacterSet(charactersIn: "0123456789:").inverted).filter { $0.contains(":") }
        return (String(t[..<r.lowerBound]), times)
    }

    private static func seconds(_ time: String) -> Int? {
        let p = time.split(separator: ":").compactMap { Int($0) }
        guard p.count == time.split(separator: ":").count, (2...3).contains(p.count) else { return nil }
        return p.reduce(0) { $0 * 60 + $1 }
    }

    /// The transcript line a time falls in: the last one that starts by then.
    private func line(at time: String) -> Int? {
        guard let t = Self.seconds(time) else { return nil }
        var best: Int?
        for case let .line(start, _, _, line) in blocks {
            guard let s = Self.seconds(start) else { continue }
            if s <= t { best = line } else { break }
        }
        return best
    }

    /// The lines the recap's points come from, with what the recap says about them.
    private var keyLines: [Int: KeyPoint] {
        var out: [Int: KeyPoint] = [:]
        for case let .recap(groups) in parts {
            for g in groups {
                let icon = Self.icon(g.title ?? "")
                for item in g.items {
                    let t: String
                    switch item {
                    case let .bullet(b): t = b
                    case let .task(b, _, _): t = b
                    default: continue
                    }
                    let c = Self.cited(t)
                    for time in c.times {
                        guard let l = line(at: time) else { continue }
                        if let k = out[l] { out[l] = KeyPoint(icon: k.icon, color: k.color, text: k.text + "\n" + c.text) }
                        else { out[l] = KeyPoint(icon: icon.name, color: icon.color, text: c.text) }
                    }
                }
            }
        }
        return out
    }

    private func bullet(_ t: String) -> some View {
        let c = Self.cited(t)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(inline(c.text))
            chips(c.times)
        }
        .padding(.vertical, 2)
    }

    /// The times a point was said: click one to see it in the transcript.
    private func chips(_ times: [String]) -> some View {
        ForEach(times, id: \.self) { time in
            if let l = line(at: time) {
                Button { jump = l } label: {
                    Text(time).font(.caption.weight(.medium)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.fill.tertiary, in: .capsule)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Show it in the transcript")
                .fixedSize()
            }
        }
    }

    /// "Paolo: Send the hoodie" → whose it is, and what.
    private func owner(_ t: String) -> (who: String?, what: String) {
        guard let r = t.range(of: ": ") else { return (nil, t) }
        let who = t[..<r.lowerBound].replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces)
        guard !who.isEmpty, who.count <= 30, who.split(separator: " ").count <= 3 else { return (nil, t) }
        return (who, String(t[r.upperBound...]))
    }

    private func taskRow(_ t: String, done: Bool, line: Int) -> some View {
        let c = Self.cited(t)
        let o = owner(c.text)
        return HStack(spacing: 10) {
            Button { toggle(line) } label: {
                Image(systemName: done ? "checkmark.square.fill" : "square").foregroundStyle(done ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            Text(inline(o.what)).strikethrough(done).foregroundStyle(done ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            chips(c.times)
            if let who = o.who {
                SpeakerAvatar(name: who, size: 22).help(who)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    // MARK: Transcript

    /// The names people say, to show in the colour of whoever they mean: full names, and a first name when
    /// only one person on the call has it ("Luca", not "Simone" with two Simones).
    private func mentions(_ colors: SpeakerColors) -> [(name: String, color: Color)] {
        let named = speakers.filter { $0 != "You" && !SpeakerColors.unnamed($0) }
        let firsts = named.compactMap { $0.split(separator: " ").first.map(String.init) }
        var out = named.map { (name: $0, color: colors.color($0)) }
        for n in named {
            let words = n.split(separator: " ")
            guard words.count > 1, let first = words.first.map(String.init), first.count >= 3,
                  firsts.filter({ $0 == first }).count == 1 else { continue }
            out.append((first, colors.color(n)))
        }
        return out.sorted { $0.name.count > $1.name.count }
    }

    @ViewBuilder private func transcript(_ lines: [Block], keys: [Int: KeyPoint]) -> some View {
        let colors = SpeakerColors(order: shares.map(\.name))
        let mentions = mentions(colors)
        Text("Transcript").font(.title3.weight(.semibold)).padding(.top, 30).padding(.bottom, 4)
        ForEach(Array(lines.enumerated()), id: \.offset) { i, b in
            if case let .line(time, speaker, text, line) = b {
                let continued: Bool = {
                    guard i > 0, case let .line(_, prev, _, _) = lines[i - 1] else { return false }
                    return prev == speaker
                }()
                TranscriptLine(time: time, speaker: speaker, text: text, speakers: speakers, editable: !live, continued: continued,
                               mentions: mentions.filter { !speaker.hasPrefix($0.name) }, key: keys[line], lit: lit == line,
                               rename: { rename(speaker, to: $0) },
                               edit: { setLine(line, text: $0) },
                               saidBy: { setSpeaker(line, time: time, to: $0) },
                               delete: { removeLine(line) },
                               play: recording.map { url in { NotePlayer.shared.play(url, at: Self.seconds(time).map(Double.init) ?? 0) } })
                .id(line)
            } else {
                view(b)
            }
        }
    }

    @ViewBuilder private func view(_ b: Block) -> some View {
        switch b {
        case let .section(t):
            Text(t).font(.title3.weight(.semibold)).padding(.top, 26).padding(.bottom, 8)
        case let .heading(t):
            heading(t).padding(.top, 14).padding(.bottom, 4)
        case let .bullet(t):
            bullet(t)
        case let .task(t, done, line):
            taskRow(t, done: done, line: line).padding(.horizontal, -14)
        case .line:
            EmptyView()
        case let .note(t):
            Text(t).foregroundStyle(.secondary).italic().padding(.vertical, 2)
        case let .text(t):
            Text(inline(t)).padding(.vertical, 2)
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s)) ?? AttributedString(s)
    }

    /// Puts a name on a voice everywhere in the file: transcript labels and the recap.
    private func rename(_ old: String, to new: String) {
        let new = new.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: "")
        guard !new.isEmpty, new != old, new != "You" else { return }
        let parts = meeting.text.components(separatedBy: "\n## Transcript")
        guard parts.count == 2 else { return }
        let escaped = NSRegularExpression.escapedPattern(for: old)
        // In the recap: the label as a whole word ("Person 1", not "Person 10").
        let recap = parts[0].replacingOccurrences(of: "(?<![\\w#])\(escaped)(?![\\w])", with: NSRegularExpression.escapedTemplate(for: new),
                                                  options: .regularExpression)
        // In the transcript: only the speaker labels, "**1:23 Person 1:**".
        let transcript = parts[1].replacingOccurrences(of: "(\\*\\*[0-9:]+ )\(escaped)(:\\*\\*)", with: "$1\(NSRegularExpression.escapedTemplate(for: new))$2",
                                                       options: .regularExpression)
        try? (recap + "\n## Transcript" + transcript).write(to: meeting.url, atomically: true, encoding: .utf8)
        VoiceBook.renamed(old, to: new, in: meeting.url)
        changed()
    }

    /// Action items not done yet: yours as they are, others' with their name in front.
    private var openItems: [String] {
        let me = NSFullUserName().split(separator: " ").first.map { String($0).lowercased() }
        return blocks.compactMap { b in
            guard case let .task(t, done, _) = b, !done else { return nil }
            let o = owner(Self.cited(t).text.replacingOccurrences(of: "**", with: ""))
            let what = o.what.trimmingCharacters(in: .whitespaces)
            guard let who = o.who, who.lowercased() != "you", who.lowercased() != me else { return what }
            return "\(who): \(what)"
        }
    }

    /// Something that takes a moment, with the spinner, and its error in the page's alert.
    private func run(_ job: @escaping @MainActor () async throws -> Void) {
        working = true
        Task { @MainActor in
            do { try await job() } catch { MeetingImport.shared.lastError = error.localizedDescription }
            working = false
        }
    }

    /// Puts the place in the note's header, where the list and the next launch read it. Empty takes it out.
    private func setLocation(_ place: String) {
        var lines = meeting.text.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.hasPrefix("<!-- verbatim ") }) else { return }
        var head = lines[i].replacingOccurrences(of: " location=[^ ]*", with: "", options: .regularExpression)
        let place = place.trimmingCharacters(in: .whitespaces)
        if !place.isEmpty, let encoded = MeetingFile.encode(place) {
            head = head.replacingOccurrences(of: " -->", with: " location=\(encoded) -->")
        }
        lines[i] = head
        foundLocation = nil
        save(lines)
    }

    // MARK: Editing one line

    private func setLine(_ i: Int, text: String) {
        var lines = meeting.text.components(separatedBy: "\n")
        guard lines.indices.contains(i), let end = lines[i].range(of: ":**") else { return }
        let t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return removeLine(i) }
        lines[i] = String(lines[i][..<end.upperBound]) + " " + t
        save(lines)
    }

    /// One line was said by someone else. The voice book isn't taught from a single line.
    private func setSpeaker(_ i: Int, time: String, to name: String) {
        var lines = meeting.text.components(separatedBy: "\n")
        guard lines.indices.contains(i), let end = lines[i].range(of: ":**") else { return }
        lines[i] = "**\(time) \(name):**" + lines[i][end.upperBound...]
        save(lines)
    }

    private func removeLine(_ i: Int) {
        var lines = meeting.text.components(separatedBy: "\n")
        guard lines.indices.contains(i) else { return }
        lines.remove(at: i)
        // And the blank line that separated it.
        if lines.indices.contains(i), lines[i].trimmingCharacters(in: .whitespaces).isEmpty { lines.remove(at: i) }
        else if i > 0, lines[i - 1].trimmingCharacters(in: .whitespaces).isEmpty { lines.remove(at: i - 1) }
        save(lines)
    }

    private func save(_ lines: [String]) {
        try? lines.joined(separator: "\n").write(to: meeting.url, atomically: true, encoding: .utf8)
        changed()
    }

    /// Ticks an action item in the file itself.
    private func toggle(_ line: Int) {
        var lines = meeting.text.components(separatedBy: "\n")
        guard line < lines.count else { return }
        if lines[line].contains("- [ ] ") { lines[line] = lines[line].replacingOccurrences(of: "- [ ] ", with: "- [x] ") }
        else { lines[line] = lines[line].replacingOccurrences(of: "- [x] ", with: "- [ ] ").replacingOccurrences(of: "- [X] ", with: "- [ ] ") }
        try? lines.joined(separator: "\n").write(to: meeting.url, atomically: true, encoding: .utf8)
        changed()
    }
}

/// One icon in a meeting's actions: all the same size, whatever the symbol.
private struct ActionIcon: View {
    let symbol: String
    /// Its panel is open.
    var on = false
    @State private var hover = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 40, height: 32)
            .contentShape(.rect)
            .background(on ? Color.primary.opacity(0.14) : hover ? Color.primary.opacity(0.08) : .clear, in: .capsule)
            .onHover { hover = $0 }
    }
}

/// "Markdown", "PDF"…: a small button in the ⋯ panel.
private struct SaveChip: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Color.primary.opacity(hover ? 0.14 : 0.07), in: .capsule)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Where the meeting was, in the header. Click to change it, or to add one.
private struct PlaceField: View {
    let place: String?
    let save: (String) -> Void
    @State private var editing = false
    @State private var draft = ""
    @State private var hover = false

    var body: some View {
        Button { draft = place ?? ""; editing = true } label: {
            Label(place ?? "Add Place", systemImage: "mappin.and.ellipse")
                .lineLimit(1)
                .underline(hover && place != nil, color: .secondary)
                .foregroundStyle(place == nil ? .tertiary : .secondary)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(place == nil ? "Add where it was" : "Change where it was")
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Where was it?").font(.headline)
                TextField("Place", text: $draft, prompt: Text("Address or place"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
                    .onSubmit(done)
                HStack {
                    if place != nil {
                        Button("Remove", role: .destructive) { editing = false; save("") }
                    }
                    Spacer()
                    Button("Cancel") { editing = false }
                    Button("Save", action: done).keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
        }
    }

    private func done() {
        editing = false
        if draft != place { save(draft) }
    }
}

/// Playing the call's recording: pause, 15 s back and on, where it is, close.
private struct PlayerBar: View {
    private var player: NotePlayer { .shared }

    var body: some View {
        HStack(spacing: 12) {
            Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
                .help("Back 15 seconds")
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 16)
            }
            .help(player.playing ? "Pause" : "Play")
            Button { player.skip(15) } label: { Image(systemName: "goforward.15") }
                .help("On 15 seconds")
            Text(Self.clock(player.time)).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { player.time }, set: { player.seek(to: $0) }), in: 0...max(1, player.length))
                .controlSize(.small)
            Text(Self.clock(player.length)).monospacedDigit().foregroundStyle(.tertiary)
            Button { player.stop() } label: { Image(systemName: "xmark") }
                .help("Stop")
        }
        .buttonStyle(.plain)
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: 640)
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// A transcript line the recap takes a point from.
private struct KeyPoint {
    let icon: String
    let color: Color
    /// What the recap says, for the tooltip.
    let text: String
}

/// One line of the transcript. Right-click (or the pencil) to fix what was heard, give it to another speaker,
/// or delete it.
private struct TranscriptLine: View {
    let time: String
    let speaker: String
    let text: String
    let speakers: [String]
    let editable: Bool
    /// The same person as the line before: no initial or name again.
    var continued = false
    /// Names said in the line, shown in their person's colour.
    var mentions: [(name: String, color: Color)] = []
    /// The recap takes a point from this line: highlighted, with the point on hover.
    var key: KeyPoint?
    /// Just jumped to from the recap.
    var lit = false
    let rename: (String) -> Void
    let edit: (String) -> Void
    let saidBy: (String) -> Void
    let delete: () -> Void
    /// Plays the call's recording from this line, when there is one.
    var play: (() -> Void)?
    @State private var editing = false
    @State private var draft = ""
    @State private var hover = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let play, hover {
                // Over the avatar while the pointer is on the line: hear it.
                Button(action: play) {
                    Image(systemName: "play.circle.fill").font(.system(size: 24)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("Play from here")
            } else if continued {
                Color.clear.frame(width: 28, height: 1)
            } else {
                SpeakerAvatar(name: speaker).padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 2) {
                if !continued || key != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if !continued {
                            SpeakerName(name: speaker, canRename: speaker != "You" && editable,
                                        others: speakers.filter { $0 != speaker && $0 != "You" }, rename: rename)
                        }
                        Spacer(minLength: 8)
                        if let key {
                            Label("Key point", systemImage: key.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(key.color)
                                .help(key.text)
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if editing {
                        TextField("What was said", text: $draft, axis: .vertical)
                            .textFieldStyle(.plain)
                            .focused($focused)
                            .onSubmit(save)
                            .onExitCommand { editing = false }
                            .onChange(of: focused) { if !focused && editing { save() } }
                            .onAppear { focused = true }
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.quaternary, in: .rect(cornerRadius: 6))
                            .padding(.horizontal, -6).padding(.vertical, -3)
                    } else {
                        Text(marked).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading)
                        if editable {
                            Button { start() } label: { Image(systemName: "pencil").foregroundStyle(.secondary) }
                                .buttonStyle(.plain)
                                .help("Edit this line")
                                .opacity(hover ? 1 : 0)
                        }
                    }
                }
            }
            // When it was said: always on the right, like the times in the recap.
            Text(time).font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(minWidth: 36, alignment: .trailing)
                .padding(.top, 3)
        }
        .padding(.horizontal, 10).padding(.vertical, key == nil ? 0 : 6)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(lit ? Color.accentColor.opacity(0.18) : key != nil ? Color.primary.opacity(0.045) : .clear)
        }
        .overlay(alignment: .leading) {
            if let key {
                Capsule().fill(key.color.opacity(0.5)).frame(width: 3).padding(.vertical, 6)
            }
        }
        .padding(.horizontal, -10)
        .padding(.top, continued ? 4 : 12)
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu {
            if editable {
                Button("Edit Line") { start() }
                Menu("Said By") {
                    ForEach(speakers.filter { $0 != speaker }, id: \.self) { s in Button(s) { saidBy(s) } }
                }
                .disabled(speakers.count < 2)
                Divider()
                Button("Delete Line", role: .destructive, action: delete)
            }
        }
    }

    /// The text with the names people say in their colour.
    private var marked: AttributedString {
        var s = AttributedString(text)
        for m in mentions {
            var from = s.startIndex
            while from < s.endIndex, let r = s[from...].range(of: m.name) {
                let before = r.lowerBound > s.startIndex ? s.characters[s.characters.index(before: r.lowerBound)] : " "
                let after = r.upperBound < s.endIndex ? s.characters[r.upperBound] : " "
                if !before.isLetter && !after.isLetter {
                    s[r].foregroundColor = m.color
                }
                from = r.upperBound
            }
        }
        return s
    }

    private func start() {
        draft = text
        editing = true
    }

    private func save() {
        editing = false
        if draft != text { edit(draft) }
    }
}

/// A speaker's name in the transcript. Click a voice from the other side to put a real name on it, or to say
/// it's the same person as another voice (the call split one person in two).
private struct SpeakerName: View {
    let name: String
    var color: Color = .primary
    let canRename: Bool
    var others: [String] = []
    let rename: (String) -> Void
    @State private var editing = false
    @State private var draft = ""
    @State private var hover = false

    var body: some View {
        let text = Text(name).font(.callout.weight(.semibold)).foregroundStyle(color)
            .lineLimit(1).truncationMode(.tail)
        if canRename {
            Button { draft = name.hasPrefix("Person ") || name == "Them" ? "" : name; editing = true } label: {
                text.underline(hover, color: .secondary)
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Rename \(name)")
            .popover(isPresented: $editing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Who is \(name)?").font(.headline)
                    TextField("Name", text: $draft, prompt: Text("Name"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .onSubmit(save)
                    Text("Changes it everywhere in this meeting.").font(.caption).foregroundStyle(.secondary)
                    if !others.isEmpty {
                        Divider()
                        Text("Or the same person as").font(.caption).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(others, id: \.self) { other in
                                Button(other) { editing = false; rename(other) }.buttonStyle(.link)
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Cancel") { editing = false }
                        Button("Rename", action: save).keyboardShortcut(.defaultAction)
                            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(14)
            }
        } else {
            text
        }
    }

    private func save() {
        editing = false
        rename(draft)
    }
}
