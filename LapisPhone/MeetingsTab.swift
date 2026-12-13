import SwiftUI

/// The Mac's Meetings page on the iPhone: the notes in Lapis's iCloud folder by day, as the same cards,
/// opening the same page. Ask and search work across all of them.
struct MeetingsTab: View {
    #if DEBUG
    private static var autoRecorded = false
    #endif
    @State private var meetings: [MeetingFile] = []
    @State private var search = ""
    @State private var path: [URL] = []
    @State private var asking = false
    @State private var showRecorder = false
    @State private var importing = false
    @State private var choosing = false
    @State private var confirmDelete: MeetingFile?
    @State private var background: UIBackgroundTaskIdentifier?
    /// Where the Ask button is, for the bar to grow out of.
    @State private var askFrame: CGRect?
    /// A meeting opened from a source in an Ask answer, and the moment to show.
    @State private var openAt: (url: URL, time: String)?
    /// Picking meetings to join into one: Select to Join in a card's menu, then tap the others.
    @State private var picking = false
    @State private var picked: Set<URL> = []
    @State private var confirmJoin = false
    /// Bringing the picked meetings' recordings down from iCloud, before they're joined.
    @State private var preparingJoin: Task<Void, Never>?
    private let cloud = CloudFiles.shared
    private let meeting = PhoneMeeting.shared
    private let importer = MeetingImport.shared

    private var askOverlay: some View {
        MeetingAskView(close: { asking = false }, from: askFrame) { m, time in
            asking = false
            search = ""
            openAt = time.map { (m.url, $0) }
            path = [m.url]
        }
    }

    private var filtered: [MeetingFile] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? meetings : meetings.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    private var sections: [(day: Date, items: [MeetingFile])] {
        var out: [(Date, [MeetingFile])] = []
        for m in filtered {
            let day = Calendar.current.startOfDay(for: m.started)
            if out.last?.0 == day { out[out.count - 1].1.append(m) } else { out.append((day, [m])) }
        }
        return out
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let file = importer.file {
                        ImportRow(name: file.deletingPathExtension().lastPathComponent, status: importer.status)
                            .padding(.top, 12)
                    }
                    ForEach(sections, id: \.day) { section in
                        Text(header(section.day))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, 22).padding(.bottom, 8).padding(.leading, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(section.items.enumerated()), id: \.element.id) { i, m in
                                if i > 0 { Divider().padding(.leading, 58) }
                                card(m)
                            }
                        }
                        .boxed()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .modifier(Joining(picking: picking, picked: picked, preparing: preparingJoin != nil, confirm: $confirmJoin,
                              join: joinPicked, cancel: stopPicking))
            .overlay {
                if meetings.isEmpty, importer.file == nil {
                    ContentUnavailableView {
                        Label { Text("No meetings yet") } icon: { StrokeMark() }
                    } description: {
                        Text(MeetingNotes.inCloud
                             ? "Tap Take Notes to record a meeting in the room or transcribe a recording. Notes taken on your Mac show up here too."
                             : "Sign in to iCloud to see the notes taken on your Mac.")
                    }
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Meetings")
            .onChange(of: path) { _, new in if new.isEmpty { openAt = nil } }
            .navigationDestination(for: URL.self) { url in
                if let m = meetings.first(where: { $0.url == url }) {
                    MeetingScreen(meeting: m, startAt: openAt?.url == url ? openAt?.time : nil, changed: reload, trash: { confirmDelete = m })
                }
            }
            .toolbarTitleDisplayMode(.inlineLarge)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search meetings")
            .toolbar(asking ? .hidden : .automatic, for: .tabBar)
            .toolbar {
                if !meetings.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        AskButton(frame: $askFrame) { asking = true }
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if meeting.busy {
                        // Recording, or writing the note: back to it.
                        Button { showRecorder = true } label: {
                            if meeting.isRecording, let started = meeting.started {
                                RecordingBadge(started: started)
                            } else {
                                Label("Writing Notes", systemImage: "ellipsis").labelStyle(.titleAndIcon)
                            }
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.red.opacity(0.75))
                    } else {
                        // A button, not a Menu: a menu in the bar loses the red.
                        Button { choosing = true } label: {
                            Label("Take Notes", systemImage: "record.circle").labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.red.opacity(0.75))
                        .confirmationDialog("Take Notes", isPresented: $choosing) {
                            Button("Record in the Room") {
                                // The screen first, then the mic: it comes on while the screen slides up.
                                showRecorder = true
                                Task { await meeting.start() }
                            }
                            Button("Transcribe a Recording…") { importing = true }
                        } message: {
                            Text("Record a meeting around you, or pick a voice memo, an audio or a video file.")
                        }
                    }
                }
            }
            .fullScreenCover(isPresented: $showRecorder) { RecordingScreen() }
            .modifier(CutOffAlert())
            #if DEBUG
            .task {
                if let what = UserDefaults.standard.string(forKey: "demoRecording") {
                    meeting.demo(what)
                    showRecorder = true
                }
                if UserDefaults.standard.bool(forKey: "demoAsk") {
                    // Once the Ask button is in the bar, so it opens out of it.
                    try? await Task.sleep(for: .seconds(1))
                    asking = true
                }
                // -removeTestFiles "a|b": deletes files left by test runs, paths inside Application Support.
                if let list = UserDefaults.standard.string(forKey: "removeTestFiles") {
                    for path in list.split(separator: "|") {
                        let url = URL.applicationSupportDirectory.appending(path: String(path))
                        let ok = (try? FileManager.default.removeItem(at: url)) != nil
                        print("remove \(path): \(ok ? "done" : "failed")")
                    }
                }
                // -recoverCutOff YES: writes the notes of a cut-off recording without asking.
                if UserDefaults.standard.bool(forKey: "recoverCutOff"), meeting.cutOff != nil { meeting.recoverCutOff(true) }
                // -autoRecord YES: starts recording in the room straight away, for testing with real sound.
                // Once a launch: this runs again each time the list shows, after every meeting too.
                if UserDefaults.standard.bool(forKey: "autoRecord"), !Self.autoRecorded {
                    Self.autoRecorded = true
                    await meeting.start()
                    showRecorder = true
                    // -cancelAfter 50: and throws it away after that many seconds, so a test leaves nothing behind.
                    let after = UserDefaults.standard.integer(forKey: "cancelAfter")
                    if after > 0 {
                        try? await Task.sleep(for: .seconds(after))
                        meeting.cancel()
                    }
                    // -stopAfter 150: or stops it then, as the Live Activity's Stop does, and the notes get written.
                    let stop = UserDefaults.standard.integer(forKey: "stopAfter")
                    if after == 0, stop > 0 {
                        try? await Task.sleep(for: .seconds(stop))
                        print("stopAfter: stopping")
                        meeting.stop()
                    }
                }
            }
            #endif
            .fileImporter(isPresented: $importing, allowedContentTypes: MeetingImport.types, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { importer.add(urls) }
            }
            .onChange(of: meeting.phase) { _, phase in
                if case .saved(let url) = phase {
                    showRecorder = false
                    meeting.reset()
                    reload()
                    search = ""
                    path = [url]
                }
            }
            // A recording being transcribed: the screen stays on, and a locked phone gets a little time to finish.
            .onChange(of: importer.file) { old, new in
                UIApplication.shared.isIdleTimerDisabled = new != nil || meeting.busy
                if new != nil, old == nil {
                    background = UIApplication.shared.beginBackgroundTask(withName: "Transcribing a recording")
                } else if new == nil {
                    reload()
                    if let b = background { UIApplication.shared.endBackgroundTask(b); background = nil }
                }
            }
            .alert("Couldn't finish it", isPresented: Binding(get: { importer.lastError != nil },
                                                                 set: { if !$0 { importer.lastError = nil } })) {
                Button("OK") {}
            } message: {
                Text(importer.lastError ?? "")
            }
            .confirmationDialog("Delete “\(confirmDelete?.title ?? "")”?", isPresented: Binding(
                get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let m = confirmDelete {
                        try? FileManager.default.removeItem(at: m.url)
                        path.removeAll { $0 == m.url }
                    }
                    confirmDelete = nil
                    reload()
                }
            } message: {
                Text("It's deleted from iCloud, on your Mac too.")
            }
            .refreshable { reload() }
            .onChange(of: cloud.version, initial: true) { reload() }
            #if DEBUG
            // -openMeeting 0: opens the newest meeting once the list is in.
            .onChange(of: meetings.count) { old, new in
                let i = UserDefaults.standard.integer(forKey: "openMeeting")
                if old == 0, UserDefaults.standard.object(forKey: "openMeeting") != nil, meetings.indices.contains(i) {
                    path = [meetings[i].url]
                }
                // -redoMeeting 0: names and recap again on that meeting, for checking the names.
                let r = UserDefaults.standard.integer(forKey: "redoMeeting")
                if old == 0, UserDefaults.standard.object(forKey: "redoMeeting") != nil, meetings.indices.contains(r) {
                    importer.improve(meetings[r], with: nil)
                }
            }
            #endif
        }
        .overlay { if asking { askOverlay } }
    }

    /// One meeting in the list: opens it, or picks it while picking meetings to join.
    private func card(_ m: MeetingFile) -> some View {
        MeetingCard(meeting: m, live: false, selecting: picking, selected: picked.contains(m.url)) {
            if picking { pick(m) } else { path.append(m.url) }
        }
        .contextMenu {
            Button { pick(m) } label: {
                Label(picked.contains(m.url) ? "Deselect" : "Select to Join", systemImage: "rectangle.stack.badge.plus")
            }
            .disabled(importer.file == m.url)
            ShareLink(item: m.markdown, subject: Text(m.title)) { Label("Share", systemImage: "square.and.arrow.up") }
            Button { Clipboard.copy(m.markdown) } label: { Label("Copy Notes", systemImage: "doc.on.doc") }
            Divider()
            Button(role: .destructive) { confirmDelete = m } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// A meeting picked to join, or taken out again. One being written can't be.
    private func pick(_ m: MeetingFile) {
        guard importer.file != m.url else { return }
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

    private func reload() {
        let fresh = MeetingFile.all()
        if fresh != meetings { meetings = fresh }
    }

    private func header(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

/// One meeting: the Mac's page, with Ask and the ⋯ menu in the bar.
private struct MeetingScreen: View {
    let meeting: MeetingFile
    let changed: () -> Void
    let trash: () -> Void
    @State private var find = ""
    @State private var seek: String?

    init(meeting: MeetingFile, startAt: String? = nil, changed: @escaping () -> Void, trash: @escaping () -> Void) {
        self.meeting = meeting
        self.changed = changed
        self.trash = trash
        _seek = State(initialValue: startAt)
    }
    @State private var asking = false
    @State private var askFrame: CGRect?

    var body: some View {
        MeetingDetail(meeting: meeting, live: false, find: $find, seek: $seek, changed: changed, trash: trash)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AskButton(frame: $askFrame) { asking = true }
                }
            }
            .toolbar(asking ? .hidden : .automatic, for: .tabBar)
            .overlay {
                if asking {
                    MeetingAskView(meeting: meeting, seek: { time in
                        asking = false
                        seek = time
                    }, close: { asking = false }, from: askFrame) { _, _ in asking = false }
                }
            }
            .onDisappear { NotePlayer.shared.stop() }
            #if DEBUG
            // -seekTo 0:45: shows that moment of the transcript, for checking it.
            .task {
                if let t = UserDefaults.standard.string(forKey: "seekTo") {
                    try? await Task.sleep(for: .seconds(1))
                    seek = t
                }
            }
            #endif
    }
}

/// A recording being made into notes: its name and how far along.
private struct ImportRow: View {
    let name: String
    let status: String

    var body: some View {
        HStack(spacing: 14) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline).lineLimit(1)
                Text(status.isEmpty ? "Starting" : status).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            Button("Stop", role: .cancel) { MeetingImport.shared.cancel() }
                .buttonStyle(.glass)
        }
        .padding(16)
        .boxed()
    }
}

/// Ask in the bar at the top: its sparkles in Ask's colours. Knows where it is on screen, so the bar at the
/// bottom can grow out of it.
struct AskButton: View {
    @Binding var frame: CGRect?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "sparkles")
                .foregroundStyle(MeetingAskView.sparkle)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        }
        .accessibilityLabel("Ask")
    }
}

/// A recording cut off when Lapis was closed: write its notes, or throw it away.
private struct CutOffAlert: ViewModifier {
    private let meeting = PhoneMeeting.shared

    func body(content: Content) -> some View {
        content.alert("A recording was cut off", isPresented: Binding(get: { meeting.cutOff != nil },
                                                                     set: { if !$0, meeting.cutOff != nil { meeting.recoverCutOff(false) } })) {
            Button("Write the Notes") { meeting.recoverCutOff(true) }
            Button("Throw It Away", role: .destructive) { meeting.recoverCutOff(false) }
        } message: {
            Text("Lapis was closed while it was recording, \(meeting.cutOff?.minutes ?? 0) min in. Make the notes from what it heard?")
        }
    }
}

/// The Join bar under the list while meetings are being picked, and the question before joining them.
private struct Joining: ViewModifier {
    let picking: Bool
    let picked: Set<URL>
    let preparing: Bool
    @Binding var confirm: Bool
    let join: () -> Void
    let cancel: () -> Void

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if picking {
                    JoinBar(count: picked.count, preparing: preparing, join: { confirm = true }, cancel: cancel)
                        .padding(.horizontal, 16).padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sensoryFeedback(.selection, trigger: picked)
            .confirmationDialog("Join \(picked.count) Meetings into One?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Join", action: join)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(JoinBar.message(picked.count))
            }
    }
}
