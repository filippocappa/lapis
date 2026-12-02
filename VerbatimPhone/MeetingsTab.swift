import SwiftUI

/// The Mac's Meetings page on the iPhone: the notes in Verbatim's iCloud folder by day, as the same cards,
/// opening the same page. Ask and search work across all of them.
struct MeetingsTab: View {
    @State private var meetings: [MeetingFile] = []
    @State private var search = ""
    @State private var path: [URL] = []
    @State private var asking = false
    @State private var startNotes = false
    @State private var confirmDelete: MeetingFile?
    private let cloud = CloudFiles.shared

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
                if meetings.isEmpty {
                    ContentUnavailableView("No meetings yet", systemImage: "person.2.wave.2",
                                           description: Text(MeetingNotes.inCloud
                                                             ? "Notes taken on your Mac show up here."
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
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { asking = true } label: { Label("Ask", systemImage: "sparkles") }
                        .disabled(meetings.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { startNotes = true } label: {
                        Label("Take Notes", systemImage: "record.circle").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.red.opacity(0.75))
                }
            }
            .sheet(isPresented: $asking) {
                MeetingAskView { m in
                    asking = false
                    search = ""
                    path = [m.url]
                }
            }
            .alert("Taking notes on iPhone is coming next", isPresented: $startNotes) {
                Button("OK") {}
            } message: {
                Text("For now, start notes on your Mac. Here you'll soon record a meeting in the room or transcribe a voice memo.")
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
                    Button { asking = true } label: { Label("Ask", systemImage: "sparkles") }
                }
            }
            .sheet(isPresented: $asking) {
                MeetingAskView(meeting: meeting, seek: { time in
                    asking = false
                    seek = time
                }) { _ in asking = false }
            }
            .onDisappear { NotePlayer.shared.stop() }
    }
}
