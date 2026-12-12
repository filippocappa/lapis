import AppKit
import SwiftUI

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
    @State private var sendingBot = false
    /// Picking meetings to join into one: ⌘-click a card, or Select to Join in its menu.
    @State private var picking = false
    @State private var picked: Set<URL> = []
    @State private var confirmJoin = false
    /// Bringing the picked meetings' recordings down from iCloud, before they're joined.
    @State private var preparingJoin: Task<Void, Never>?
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
                    Label { Text("No meetings yet") } icon: { StrokeMark() }
                } description: {
                    Text("When a call starts in Zoom, Meet, Teams or another call app, \(AppInfo.name) offers to take notes. For a meeting in the room, start In Person and leave the Mac on the table. Each meeting gets a recap and a transcript here. You can also drop a recording here.")
                } actions: {
                    HStack {
                        Button("Take Notes Now") { controller.start() }
                        Button("In Person") { controller.startInPerson() }
                        Button("Send the Bot…") { sendingBot = true }
                        Button("Transcribe a Recording…") { importer.pick() }
                    }
                    .buttonStyle(.glass)
                }
            } else if let m = opened {
                MeetingDetail(meeting: m, live: isLive(m), note: note(m), find: $find, seek: $seek, changed: reload, trash: { confirmDelete = m })
                    .id(m.url)
                    .safeAreaInset(edge: .bottom) {
                        if controller.isRecording, controller.lastFile == m.url {
                            VStack(spacing: 8) {
                                TypedNotes(controller: controller)
                                LiveWords(controller: controller)
                            }
                            .onWindowVisible { controller.liveShown("page", $0) }
                        }
                    }
            } else {
                feed
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pageFrame = $0 }
        .dropdown(isPresented: $starting, anchor: startFrame.offsetBy(dx: -pageFrame.minX, dy: -pageFrame.minY), edge: .leading) {
            TakeNotesPanel(call: { controller.start() }, inPerson: { controller.startInPerson() }, recording: { importer.pick() },
                           bot: { starting = false; sendingBot = true })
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
                    .help(controller.bot == nil ? "Stop and write the recap" : "Call the bot back and write the recap")
                } else if controller.bot != nil {
                    Button { controller.recallBot() } label: {
                        Label("Call Back the Bot", systemImage: "xmark").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glass)
                    .help("The bot hasn't been let in yet")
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
            // -autoInPerson YES: notes in the room straight away, opened, to see the live words.
            // -autoCall YES: the same for a call (the other side from the Mac's sound, you from the mic).
            let call = UserDefaults.standard.bool(forKey: "autoCall")
            if call || UserDefaults.standard.bool(forKey: "autoInPerson"), !controller.isRecording {
                if call { controller.start() } else { controller.startInPerson() }
                reload()
                open = controller.lastFile
                // -stopAfter N: and stops after N seconds, to see the note written.
                let after = UserDefaults.standard.integer(forKey: "stopAfter")
                if after > 0 {
                    Task { try? await Task.sleep(for: .seconds(after)); _ = controller.stop() }
                }
            }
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
        .sheet(isPresented: $sendingBot) { SendBotSheet() }
        .sheet(isPresented: $asking) {
            MeetingAskView(meeting: opened, seek: { time in
                asking = false
                seek = time
            }) { m, time in
                search = ""
                open = m.url
                asking = false
                if let time { seek = time }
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
                            MeetingCard(meeting: m, live: isLive(m), note: note(m), selecting: picking, selected: picked.contains(m.url)) {
                                if picking || NSEvent.modifierFlags.contains(.command) { pick(m) } else { open = m.url }
                            }
                                .contextMenu {
                                    Button(picked.contains(m.url) ? "Deselect" : "Select to Join") { pick(m) }
                                        .disabled(isLive(m))
                                    Divider()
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
        .safeAreaInset(edge: .bottom) {
            if picking {
                JoinBar(count: picked.count, preparing: preparingJoin != nil, join: { confirmJoin = true }, cancel: stopPicking)
                    .frame(maxWidth: 520)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onExitCommand { if picking { stopPicking() } }
        .confirmationDialog("Join \(picked.count) Meetings into One?", isPresented: $confirmJoin) {
            Button("Join") { joinPicked() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(JoinBar.message(picked.count))
        }
    }

    /// A meeting picked to join, or taken out again. One being written can't be.
    private func pick(_ m: MeetingFile) {
        guard !isLive(m) else { return }
        withAnimation(.snappy) {
            picking = true
            if picked.contains(m.url) { picked.remove(m.url) } else { picked.insert(m.url) }
        }
    }

    private func stopPicking() {
        preparingJoin?.cancel()
        preparingJoin = nil
        withAnimation(.snappy) { picking = false; picked = [] }
    }

    /// The recordings are downloaded from iCloud first, so the joined one has them all.
    private func joinPicked() {
        let list = meetings.filter { picked.contains($0.url) }
        preparingJoin = Task {
            let recordings = await MeetingRecording.downloaded(for: list.map(\.started))
            guard !Task.isCancelled else { return }
            preparingJoin = nil
            stopPicking()
            guard let recordings else {
                importer.lastError = "The recordings are still coming from iCloud: try again in a minute."
                return
            }
            importer.join(list, recordings: recordings)
        }
    }

    private func isLive(_ m: MeetingFile) -> Bool {
        ((controller.isRecording && controller.lastFile == m.url) || controller.finishing == m.url) || importer.file == m.url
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
                    if event.botCanJoin { BotButton(event: event, large: true) }
                    if event.link != nil {
                        Button { event.join() } label: { Text("Join").padding(.horizontal, 10) }
                            .buttonStyle(.glassProminent).controlSize(.extraLarge).tint(.accentColor)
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

/// The bot for a Calendar meeting: send it (now, or booked for when the meeting starts), or see it's going.
private struct BotButton: View {
    let event: MeetingCalendar.Upcoming
    let large: Bool
    private var controller: MeetingController { .shared }

    var body: some View {
        Group {
            if controller.botEvent?.id == event.id {
                Button { controller.recallBot() } label: { label("Call Back Bot", "xmark") }
                    .help("The bot is on this call for you")
            } else if controller.botBooked.contains(event.id) {
                Button { controller.unbookBot(event) } label: { label("Bot at \(event.start.shortTime)", "checkmark") }
                    .help("The bot joins this call when it starts. Click to cancel.")
            } else {
                Button { controller.sendBot(to: event) } label: { label("Send Bot", "person.badge.clock") }
                    .help(event.start.timeIntervalSinceNow < 120
                          ? "Send the bot in your place: it joins, takes the notes and leaves when the call ends"
                          : "The bot joins this call for you when it starts")
                    .disabled(controller.bot != nil)
            }
        }
        .buttonStyle(.glass)
        .controlSize(large ? .extraLarge : .small)
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).labelStyle(.titleAndIcon)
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
            if event.botCanJoin { BotButton(event: event, large: false) }
            if event.link != nil {
                Button("Join") { event.join() }.buttonStyle(.glass).controlSize(.small)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// A past meeting in the list: what it was, when, and the recap's first point.

/// Notes you type while the meeting is recorded, at the bottom of its page. They're kept under the recap, and the
/// recap is built on them: a few words ("pricing: Q2?", "Luca sends deck") come back filled in from the transcript.
private struct TypedNotes: View {
    @Bindable var controller: MeetingController
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "pencil.line")
                .foregroundStyle(focused ? Color.accentColor : .secondary)
                .padding(.top, 1)
            TypedNotesField(text: $controller.typed, focused: $focused)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: 1000)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .help("Notes for the recap. They're saved with the meeting as you type.")
        .padding(.horizontal, 32)
    }
}

/// What's being said now, word by word, at the bottom of the meeting being recorded: who's talking and their
/// newest words, two lines at most. What was said before is in the transcript above, by voice too.
private struct LiveWords: View {
    let controller: MeetingController

    var body: some View {
        if controller.mineLive.on || controller.theirsLive.on {
            LiveNowLine(controller: controller)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: 1000)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .help("What's being said now. The transcript above fills in a few seconds later, and is the better one.")
                .padding(.horizontal, 32)
                .padding(.bottom, 16)
        }
    }
}
