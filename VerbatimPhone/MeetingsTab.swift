import SwiftUI

/// The meeting notes in the Verbatim folder of iCloud Drive, newest first.
struct MeetingsTab: View {
    @State private var meetings: [MeetingFile] = []
    @State private var search = ""
    private let cloud = CloudFiles.shared

    private var shown: [MeetingFile] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? meetings : meetings.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.text.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List(shown) { m in
                NavigationLink(value: m.url) { MeetingRow(m: m) }
            }
            .overlay {
                if meetings.isEmpty {
                    ContentUnavailableView("No meetings yet", systemImage: "person.2.wave.2",
                                           description: Text(MeetingNotes.inCloud
                                                             ? "Notes taken on your Mac show up here."
                                                             : "Sign in to iCloud to see the notes taken on your Mac."))
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Meetings")
            .navigationDestination(for: URL.self) { url in
                if let m = meetings.first(where: { $0.url == url }) { MeetingPage(m: m) }
            }
            .searchable(text: $search)
            .refreshable { reload() }
            .onChange(of: cloud.version, initial: true) { reload() }
        }
    }

    private func reload() {
        let fresh = MeetingFile.all()
        if fresh != meetings { meetings = fresh }
    }
}

private struct MeetingRow: View {
    let m: MeetingFile

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(m.title).font(.headline).lineLimit(2)
            Text([m.started == .distantPast ? nil : m.started.formatted(date: .abbreviated, time: .shortened), m.length]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let gist = m.gist {
                Text(gist).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

/// One meeting: the recap, then the transcript. With a recording, tapping a line plays it from there.
private struct MeetingPage: View {
    let m: MeetingFile
    private let cloud = CloudFiles.shared
    private let player = NotePlayer.shared
    @State private var part = Part.recap

    enum Part: String, CaseIterable { case recap = "Recap", transcript = "Transcript" }

    private var recordingName: String { MeetingRecording.url(for: m.started).lastPathComponent }
    /// The recording, once it's on this iPhone.
    private var recording: URL? {
        cloud.recordings[recordingName] == true ? MeetingRecording.existing(for: m.started) : nil
    }
    private var hasRecording: Bool { cloud.recordings[recordingName] != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                Picker("Show", selection: $part) {
                    ForEach(Part.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                switch part {
                case .recap: RecapView(blocks: Recap.blocks(of: m.text))
                case .transcript: transcript
                }
            }
            .padding()
        }
        .navigationTitle(m.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: m.markdown, subject: Text(m.title)) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        .safeAreaInset(edge: .bottom) {
            if let r = recording, player.url == r { PlayerBar().padding() }
        }
        .onAppear {
            if hasRecording, recording == nil { cloud.download(MeetingRecording.url(for: m.started)) }
        }
        .onDisappear { player.stop() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(m.title).font(.title2.bold())
            Text([m.started == .distantPast ? nil : m.started.formatted(date: .complete, time: .shortened), m.length, m.location]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if hasRecording {
                Label(recording == nil ? "Downloading the recording…" : "Tap a line of the transcript to hear it",
                      systemImage: "waveform")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
    }

    private var transcript: some View {
        let lines = MeetingImport.transcript(of: m.text)
        return LazyVStack(alignment: .leading, spacing: 14) {
            if lines.isEmpty {
                Text("No transcript in this note.").foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Button {
                    if let r = recording { player.play(r, at: line.at) }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(line.speaker).font(.subheadline.weight(.semibold)).foregroundStyle(Self.color(line.speaker))
                            Text(Self.clock(line.at)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            if recording != nil { Image(systemName: "play.fill").font(.caption2).foregroundStyle(.tertiary) }
                        }
                        Text(line.text).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(recording == nil)
            }
        }
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    /// The same colour for the same name, every time.
    static func color(_ speaker: String) -> Color {
        if speaker == "You" { return .accentColor }
        let palette: [Color] = [.orange, .teal, .purple, .pink, .green, .indigo, .brown, .cyan]
        let n = speaker.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[n % palette.count]
    }
}

/// Play, pause, skip and scrub the recording.
private struct PlayerBar: View {
    private let player = NotePlayer.shared

    var body: some View {
        HStack(spacing: 14) {
            Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
            Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.title2) }
            Button { player.skip(15) } label: { Image(systemName: "goforward.15") }
            Slider(value: Binding(get: { player.time }, set: { player.seek(to: $0) }), in: 0...max(player.length, 1))
            Text(MeetingPageClock.clock(player.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect()
    }
}

private enum MeetingPageClock {
    static func clock(_ s: Double) -> String {
        let t = Int(s)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - Recap

/// The recap part of a note, as blocks to draw: headings, bullets, to-dos and paragraphs.
enum Recap {
    enum Block: Hashable {
        case heading(String)
        case bullet(String)
        case todo(String, done: Bool)
        case text(String)
    }

    static func blocks(of note: String) -> [Block] {
        let lines = note.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix("## Recap") }) else { return [] }
        var out: [Block] = []
        for raw in lines[(start + 1)...] {
            if raw.hasPrefix("## ") { break }
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.hasPrefix("### ") { out.append(.heading(String(l.dropFirst(4)))) }
            else if l.hasPrefix("- [ ] ") { out.append(.todo(String(l.dropFirst(6)), done: false)) }
            else if l.lowercased().hasPrefix("- [x] ") { out.append(.todo(String(l.dropFirst(6)), done: true)) }
            else if l.hasPrefix("- ") { out.append(.bullet(String(l.dropFirst(2)))) }
            else { out.append(.text(l)) }
        }
        return out
    }
}

private struct RecapView: View {
    let blocks: [Recap.Block]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty {
                Text("No recap yet.").foregroundStyle(.secondary)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b {
                case .heading(let s):
                    Text(s).font(.headline).padding(.top, 8)
                case .bullet(let s):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(Self.inline(s))
                    }
                case .todo(let s, let done):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(.secondary)
                        Text(Self.inline(s)).strikethrough(done)
                    }
                case .text(let s):
                    Text(Self.inline(s)).foregroundStyle(.secondary)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// **bold** and _italic_ inside a line.
    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
