import SwiftUI

/// The Mac's Meetings page on the iPhone: the notes in Verbatim's iCloud folder by day, as the same cards,
/// opening the same page. Ask and search work across all of them.
struct MeetingsTab: View {
    @State private var meetings: [MeetingFile] = []
    @State private var search = ""
    @State private var path: [URL] = []
    @State private var asking = false
    @State private var showRecorder = false
    @State private var importing = false
    @State private var choosing = false
    @State private var confirmDelete: MeetingFile?
    @State private var background: UIBackgroundTaskIdentifier?
    private let cloud = CloudFiles.shared
    private let meeting = PhoneMeeting.shared
    private let importer = MeetingImport.shared

    private var askOverlay: some View {
        MeetingAskView(close: { withAnimation(.snappy) { asking = false } }) { m in
            asking = false
            search = ""
            path = [m.url]
        }
        .transition(.opacity)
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
                                MeetingCard(meeting: m, live: false) { path.append(m.url) }
                                    .contextMenu {
                                        ShareLink(item: m.markdown, subject: Text(m.title)) { Label("Share", systemImage: "square.and.arrow.up") }
                                        Button { Clipboard.copy(m.markdown) } label: { Label("Copy Notes", systemImage: "doc.on.doc") }
                                        Divider()
                                        Button(role: .destructive) { confirmDelete = m } label: { Label("Delete", systemImage: "trash") }
                                    }
                            }
                        }
                        .boxed()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .overlay {
                if meetings.isEmpty, importer.file == nil {
                    ContentUnavailableView("No meetings yet", systemImage: "person.2.wave.2",
                                           description: Text(MeetingNotes.inCloud
                                                             ? "Tap Take Notes to record a meeting in the room or transcribe a recording. Notes taken on your Mac show up here too."
                                                             : "Sign in to iCloud to see the notes taken on your Mac."))
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Meetings")
            .navigationDestination(for: URL.self) { url in
                if let m = meetings.first(where: { $0.url == url }) {
                    MeetingScreen(meeting: m, changed: reload, trash: { confirmDelete = m })
                }
            }
            .searchable(text: $search, prompt: "Search meetings")
            .safeAreaInset(edge: .bottom) {
                if !meetings.isEmpty, !asking {
                    AskBar(title: "Ask your meetings") { withAnimation(.snappy) { asking = true } }
                }
            }
            .toolbar(asking ? .hidden : .automatic, for: .tabBar)
            .toolbar {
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
                                Task {
                                    await meeting.start()
                                    showRecorder = true
                                }
                            }
                            Button("Transcribe a Recording…") { importing = true }
                        } message: {
                            Text("Record a meeting around you, or pick a voice memo, an audio or a video file.")
                        }
                    }
                }
            }
            .overlay { if asking { askOverlay } }
            .fullScreenCover(isPresented: $showRecorder) { RecordingScreen() }
            .modifier(CutOffAlert())
            #if DEBUG
            .task {
                if let what = UserDefaults.standard.string(forKey: "demoRecording") {
                    meeting.demo(what)
                    showRecorder = true
                }
                if UserDefaults.standard.bool(forKey: "demoAsk") { asking = true }
                // -recoverCutOff YES: writes the notes of a cut-off recording without asking.
                if UserDefaults.standard.bool(forKey: "recoverCutOff"), meeting.cutOff != nil { meeting.recoverCutOff(true) }
                // -autoRecord YES: starts recording in the room straight away, for testing with real sound.
                if UserDefaults.standard.bool(forKey: "autoRecord") {
                    await meeting.start()
                    showRecorder = true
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
            .alert("Couldn't transcribe it", isPresented: Binding(get: { importer.lastError != nil },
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
            }
            #endif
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
    @State private var asking = false

    var body: some View {
        MeetingDetail(meeting: meeting, live: false, find: $find, seek: $seek, changed: changed, trash: trash)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { withAnimation(.snappy) { asking = true } } label: { Label("Ask", systemImage: "sparkles") }
                }
            }
            .toolbar(asking ? .hidden : .automatic, for: .tabBar, .navigationBar)
            .overlay {
                if asking {
                    MeetingAskView(meeting: meeting, seek: { time in
                        asking = false
                        seek = time
                    }, close: { withAnimation(.snappy) { asking = false } }) { _ in asking = false }
                    .transition(.opacity)
                }
            }
            .onDisappear { NotePlayer.shared.stop() }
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

/// The way into Ask from a list: a bar at the bottom lit in Siri's colours, saying what it does.
struct AskBar: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(MeetingAskView.sparkle)
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(height: 48)
            .glassEffect(.regular.interactive(), in: .capsule)
            .overlay { Capsule().strokeBorder(MeetingAskView.siri, lineWidth: 1.2).opacity(0.8) }
            .background { Capsule().fill(MeetingAskView.siri).blur(radius: 12).opacity(0.3) }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

/// A recording cut off when Verbatim was closed: write its notes, or throw it away.
private struct CutOffAlert: ViewModifier {
    private let meeting = PhoneMeeting.shared

    func body(content: Content) -> some View {
        content.alert("A recording was cut off", isPresented: Binding(get: { meeting.cutOff != nil },
                                                                     set: { if !$0, meeting.cutOff != nil { meeting.recoverCutOff(false) } })) {
            Button("Write the Notes") { meeting.recoverCutOff(true) }
            Button("Throw It Away", role: .destructive) { meeting.recoverCutOff(false) }
        } message: {
            Text("Verbatim was closed while it was recording, \(meeting.cutOff?.minutes ?? 0) min in. Make the notes from what it heard?")
        }
    }
}
