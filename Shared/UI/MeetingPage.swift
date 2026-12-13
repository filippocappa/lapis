import NaturalLanguage
import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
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
        } else if let service, let app = Self.apps[service], Self.has(app) {
            AppIconView(bundleID: app, size: size)
        } else if let service, let logo = ServiceLogos.shared.image(service) {
            Image(platform: logo).resizable().interpolation(.high).frame(width: size * 0.8, height: size * 0.8)
                .clipShape(.rect(cornerRadius: size * 0.18)).frame(width: size, height: size)
        } else if let bundleID, !bundleID.isEmpty {
            AppIconView(bundleID: bundleID, size: size)
        } else {
            symbol("calendar")
        }
    }

    /// The app is on this Mac, or the Mac sent its icon to the iPhone.
    private static func has(_ bundleID: String) -> Bool {
        #if os(macOS)
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        #else
        AppIconCache.shared.icon(for: bundleID) != nil
        #endif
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


struct MeetingCard: View {
    let meeting: MeetingFile
    let live: Bool
    var note: String?
    /// Picking meetings to join: a tick in front of each, filled on the picked ones.
    var selecting = false
    var selected = false
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 14) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .frame(width: 30, height: 30)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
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
        .accessibilityAddTraits(selecting && selected ? .isSelected : [])
    }

    private var meta: String {
        var parts = [meeting.started.shortTime]
        if let l = meeting.length { parts.append(l) }
        if meeting.actionItems > 0 { parts.append(meeting.actionItems == 1 ? "1 action item" : "\(meeting.actionItems) action items") }
        return parts.joined(separator: " · ")
    }
}

/// Under the list while meetings are being picked to join: how many, Join and Cancel.
struct JoinBar: View {
    let count: Int
    /// The recordings are coming down from iCloud before the join starts.
    var preparing = false
    let join: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(count == 0 ? "Pick the parts" : count == 1 ? "1 meeting" : "\(count) meetings")
                    .font(.headline)
                Text(preparing ? "Downloading the recordings…" : "Joined in the order they were recorded.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Cancel", action: cancel)
                .buttonStyle(.glass)
            if preparing {
                ProgressView().controlSize(.small).padding(.horizontal, 8)
            } else {
                Button("Join", action: join)
                    .buttonStyle(.glassProminent)
                    .disabled(count < 2)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
    }

    /// What the confirmation says before joining.
    static func message(_ count: Int) -> String {
        "One note with the \(count) transcripts one after the other, your notes, one recording, and a new recap with names. The notes as they are now go to the Trash."
    }
}

extension Font {
    /// The next meeting's title: the page titles' type, a size down.
    static var heroTitle: Font {
        UserDefaults.standard.bool(forKey: "sansTitles")
            ? .system(size: 24, weight: .semibold)
            : .system(size: 26, weight: .medium, design: .serif)
    }
}

/// Each person's colour on a meeting page: yours blue, "Them" grey, a numbered voice ("Voice 2", "Person 2")
/// the palette's colour for its number, and a name the colour its voice had (`slots`, from the note), so the
/// colours don't change when the names come. Anyone else takes one left over, in order of who spoke most.
struct SpeakerColors {
    var order: [String] = []
    var slots: [String: Int] = [:]
    static let palette: [Color] = [.orange, .purple, .teal, .pink, .green, .indigo, .brown, .mint, .red, .cyan]

    static func unnamed(_ name: String) -> Bool { name == "Them" || name.hasPrefix("Person ") || voice(name) != nil }

    /// "Voice 2": a voice told apart live, while the notes are being taken. The same colour as in the Live panel.
    static func voice(_ name: String) -> Int? {
        name.hasPrefix("Voice ") ? Int(name.dropFirst(6)) : nil
    }

    /// The number in "Voice 2" or "Person 2".
    static func number(_ name: String) -> Int? {
        voice(name) ?? (name.hasPrefix("Person ") ? Int(name.dropFirst(7)) : nil)
    }

    func color(_ name: String) -> Color {
        if name == "You" { return .blue }
        if let n = Self.number(name) ?? slots[name], n > 0 { return Self.palette[(n - 1) % Self.palette.count] }
        if Self.unnamed(name) { return .gray }
        // The colours not already someone's.
        let taken = Set(order.compactMap { Self.number($0) ?? slots[$0] }.map { ($0 - 1) % Self.palette.count })
        let free = Self.palette.indices.filter { !taken.contains($0) }
        let pool = free.isEmpty ? Array(Self.palette.indices) : free
        let named = order.filter { $0 != "You" && !Self.unnamed($0) && slots[$0] == nil }
        // Someone who didn't speak (an action item's owner): the same colour every time.
        let i = named.firstIndex(of: name) ?? name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        // More people than colours: the two who spoke most keep theirs to themselves.
        let n = pool.count
        return Self.palette[pool[i < n ? i : n > 2 ? 2 + (i - n) % (n - 2) : i % n]]
    }
}

extension EnvironmentValues {
    @Entry var speakerColors = SpeakerColors()
}

/// A speaker's initials in a circle of their colour.
struct SpeakerAvatar: View {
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

struct MeetingDetail: View {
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
    /// While the notes are taken: the page keeps the newest line in view, like a chat. Scrolling up to read
    /// stops it; scrolling back to the bottom starts it again.
    @State private var following = true
    /// Writing the follow-up email, or adding to Reminders: the share button spins meanwhile.
    @State private var working = false
    /// The call's audio, when it was kept.
    @State private var recording: URL?
    @State private var followUp = false
    /// The Improve and ⋯ panels, and where their buttons are.
    @State private var improving = false
    @State private var more = false
    /// The iPhone's box for saying how to write the recap again.
    @State private var askingRecap = false
    @State private var recapWish = ""
    /// Your notes, changed after the meeting: the recap is written again on them.
    @State private var editingNotes = false
    /// A word fixed in one line that the rest of the note still has wrong: asked whether to fix it everywhere.
    @State private var wordFix: WordFix?
    @State private var actionsFrame: CGRect = .zero

    /// The transcript's newest line, by its line in the file (each line's id on the page).
    private var lastLine: Int? {
        for b in blocks.reversed() { if case let .line(_, _, _, line) = b { return line } }
        return nil
    }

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

    #if os(macOS)
    static let margin: CGFloat = 36
    static let iconSize: CGFloat = 46
    static let bodyFont = Font.system(size: 14.5)
    #else
    static let margin: CGFloat = 18
    static let iconSize: CGFloat = 40
    static let bodyFont = Font.body
    #endif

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
                .font(Self.bodyFont)
                .frame(maxWidth: 1200, alignment: .leading)
                .padding(.horizontal, Self.margin)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
            .onScrollPhaseChange { old, new, context in
                // Only the person's own scrolling decides it, not the page moving itself to a new line.
                guard new == .idle, old == .interacting || old == .decelerating else { return }
                let g = context.geometry
                following = g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 120
            }
            .onChange(of: lastLine) { _, line in
                guard live, following, let line else { return }
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(line, anchor: .bottom) }
            }
            .task(id: live) {
                // Opened while the notes are being taken: start at the newest line.
                guard live else { return }
                following = true
                try? await Task.sleep(for: .milliseconds(300))
                if let line = lastLine { proxy.scrollTo(line, anchor: .bottom) }
            }
            .onChange(of: jump) { _, line in
                guard let line else { return }
                jump = nil
                following = false
                proxy.scrollTo(line, anchor: .center)
                lit = line
                Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    if lit == line { withAnimation(.smooth) { lit = nil } }
                }
            }
        }
        .coordinateSpace(.named("detail"))
        #if os(iOS)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .alert("Recap Again, Your Way", isPresented: $askingRecap) {
            TextField("Only what Marco has to do…", text: $recapWish)
            Button("Cancel", role: .cancel) { recapWish = "" }
            Button("Write") {
                let wish = recapWish.trimmingCharacters(in: .whitespacesAndNewlines)
                recapWish = ""
                if !wish.isEmpty { MeetingImport.shared.improve(meeting, with: nil, instruction: wish) }
            }
        } message: {
            Text("Same names and transcript, a new recap written as you ask.")
        }
        #endif
        #if os(macOS)
        .dropdown(isPresented: $improving, anchor: actionsFrame) { improvePanel }
        .dropdown(isPresented: $more, anchor: actionsFrame) { morePanel }
        #endif
        .environment(\.speakerColors, SpeakerColors(order: shares.map(\.name), slots: meeting.colors))
        .alert(wordFix.map { "Change “\($0.old)” to “\($0.new)” Everywhere?" } ?? "",
               isPresented: Binding(get: { wordFix != nil }, set: { if !$0 { wordFix = nil } }), presenting: wordFix) { fix in
            Button("Change Everywhere") { fixEverywhere(fix) }
            Button("Only This Line", role: .cancel) {}
        } message: { fix in
            Text((fix.count == 1 ? "It's in 1 more place in this meeting" : "It's in \(fix.count) more places in this meeting")
                 + ", the recap included." + (fix.learnable ? " Lapis will also spell it this way from now on." : ""))
        }
        .sheet(isPresented: $editingNotes) {
            YourNotesSheet(typed: meeting.typed) { new in
                editingNotes = false
                if let new { MeetingImport.shared.improve(meeting, with: nil, typed: new) }
            }
        }
        .onChange(of: seek, initial: true) { _, time in
            guard let time else { return }
            seek = nil
            find = ""
            guard let l = line(at: time) else { return }
            // After the sheet has gone, so the scroll is seen.
            Task { try? await Task.sleep(for: .milliseconds(250)); jump = l }
        }
        .safeAreaInset(edge: .bottom) {
            if let r = recording, NotePlayer.shared.url == r { PlayerBar().padding(.horizontal, Self.margin).padding(.bottom, 14) }
        }
        .onDisappear { if NotePlayer.shared.url == recording { NotePlayer.shared.stop() } }
        .task(id: [meeting.url.path, live ? "live" : "done"]) {
            #if os(iOS)
            // On the iPhone the recording is downloaded when the meeting opens.
            if !live { recording = await CloudFiles.shared.recording(for: meeting.started) }
            #else
            recording = live ? nil : MeetingRecording.existing(for: meeting.started)
            #endif
            if meeting.location == nil {
                foundLocation = MeetingCalendar.location(at: meeting.started.addingTimeInterval(60),
                                                         as: .of(bundleID: meeting.bundleID, service: meeting.service))
            }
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
            MeetingIcon(bundleID: meeting.bundleID, service: meeting.service, size: Self.iconSize)
            VStack(alignment: .leading, spacing: 5) {
                Text(meeting.title).font(.pageTitle).lineLimit(3)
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
            #if os(macOS)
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
            #endif
        }
    }

    #if os(macOS)
    /// Copy, Improve and the rest, as three icons in one glass capsule like the toolbar's. Improve and ⋯ drop
    /// a panel under them.
    private var actions: some View {
        HStack(spacing: 0) {
            Button {
                Clipboard.copy(MeetingExport.markdown(meeting))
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
            RecapYourWay { MeetingImport.shared.improve(meeting, with: nil, instruction: $0) }
            DropRow(symbol: "pencil.line", tint: Color(nsColor: .systemOrange), title: meeting.typed.isEmpty ? "Add What's Missing…" : "Your Notes…",
                    detail: "What the recording missed: what was said before it started, a name, a number. The recap takes it in.") {
                editingNotes = true
            }
            if let r = recording {
                // Two voices alike can come out as one person: told how many there were, it finds them.
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("People who talked").font(.system(size: 12))
                        Spacer(minLength: 4)
                        ForEach(2...6, id: \.self) { n in
                            SaveChip(title: "\(n)") {
                                improving = false
                                MeetingImport.shared.improve(meeting, with: r, people: n)
                            }
                        }
                    }
                    Text("Two people came out as one? Say how many talked, you included, and the voices are told apart again from the recording.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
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
    #else
    /// On the iPhone: Copy, Share and the rest in the toolbar's ⋯ menu.
    private var menu: some View {
        Menu {
            Button { Clipboard.copy(meeting.markdown) } label: { Label("Copy Notes", systemImage: "doc.on.doc") }
            ShareLink(item: meeting.markdown, subject: Text(meeting.title)) { Label("Share", systemImage: "square.and.arrow.up") }
            if let r = recording {
                Button { NotePlayer.shared.play(r, at: 0) } label: { Label("Play the Recording", systemImage: "play.fill") }
            }
            let todo = openItems
            Button {
                run {
                    let n = try await MeetingCalendar.remind(todo, from: meeting.title, on: meeting.started, note: meeting.url)
                    if n == 0 { MeetingImport.shared.lastError = "They're in Reminders already." }
                }
            } label: { Label("Add to Reminders", systemImage: "checklist") }
            .disabled(todo.isEmpty || working || live)
            Button { MeetingImport.shared.improve(meeting, with: nil) } label: {
                Label("Names and Recap Again", systemImage: "wand.and.stars")
            }
            .disabled(live)
            Menu {
                ForEach([("Shorter", "Shorter"), ("Longer", "Longer, with more detail"), ("In English", "In English"),
                         ("In Italian", "In Italian")], id: \.0) { q in
                    Button(q.0) { MeetingImport.shared.improve(meeting, with: nil, instruction: q.1) }
                }
                Button("Your Own Words…") { askingRecap = true }
            } label: {
                Label("Recap Again, Your Way", systemImage: "text.badge.star")
            }
            .disabled(live)
            Button { editingNotes = true } label: {
                Label(meeting.typed.isEmpty ? "Add What's Missing" : "Your Notes", systemImage: "pencil.line")
            }
            .disabled(live)
            if let r = recording {
                // Two voices alike can come out as one person: told how many there were, it finds them.
                Menu {
                    ForEach(2...6, id: \.self) { n in
                        Button("\(n) people") { MeetingImport.shared.improve(meeting, with: r, people: n) }
                    }
                } label: {
                    Label("How Many People Talked?", systemImage: "person.2.badge.plus")
                }
                .disabled(live)
            }
            Divider()
            Button(role: .destructive, action: trash) { Label("Delete", systemImage: "trash") }
        } label: {
            if working { ProgressView() } else { Label("More", systemImage: "ellipsis") }
        }
    }
    #endif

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
        let colors = SpeakerColors(order: shares.map(\.name), slots: meeting.colors)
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
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { pairBoxes(pair, wide: true) }
                VStack(alignment: .leading, spacing: 12) { pairBoxes(pair, wide: false) }
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder private func pairBoxes(_ pair: [Group], wide: Bool) -> some View {
                ForEach(Array(pair.enumerated()), id: \.offset) { _, g in
                    VStack(alignment: .leading, spacing: 0) {
                        if let t = g.title { heading(t).padding(.bottom, 6) }
                        ForEach(Array(g.items.enumerated()), id: \.offset) { _, b in view(b) }
                    }
                    .padding(14)
                    .frame(minWidth: wide ? 320 : nil, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .boxed(12)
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
        let colors = SpeakerColors(order: shares.map(\.name), slots: meeting.colors)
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
                               about: { about(speaker) },
                               edit: { lineEdited(line, was: text, now: $0) },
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

    /// What the sheet for putting a name on `speaker` shows: what they said, and names it could be.
    private func about(_ speaker: String) -> SpeakerAbout {
        var said: [(at: Int, time: String, text: String)] = []
        var all = ""
        for case let .line(time, s, text, _) in blocks {
            all += text + "\n"
            if s == speaker { said.append((said.count, time, text)) }
        }
        let guess = speaker.hasSuffix("?") ? String(speaker.dropLast()) : nil
        let taken = Set(speakers.map { $0.hasSuffix("?") ? String($0.dropLast()) : $0 })
        var names: [String] = []
        let add = { (n: String) in
            let n = n.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty, n != "You", n != guess, !taken.contains(n), !names.contains(n) { names.append(n) }
        }
        MeetingCalendar.attendees(at: meeting.started).forEach(add)
        if let me = MeetingNotes.myName { add(me) }
        SpeakerAbout.mentioned(in: all).forEach(add)
        let free = (1...20).map { "Person \($0)" }.first { !speakers.contains($0) } ?? "Person 1"
        let quotes = said.sorted { $0.text.count > $1.text.count }.prefix(3).sorted { $0.at < $1.at }
        return SpeakerAbout(lines: said.count, quotes: quotes.map { ($0.time, $0.text) }, names: Array(names.prefix(8)),
                            guess: guess, unnamed: free,
                            play: recording.map { url in { time in NotePlayer.shared.play(url, at: Self.seconds(time).map(Double.init) ?? 0) } })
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
        // The colour goes with the name. The meta line is put back as it was first: the recap's replace reaches it too.
        let meta = MeetingFile.metaPattern
        var head = recap
        if let was = parts[0].range(of: meta, options: .regularExpression), let now = head.range(of: meta, options: .regularExpression) {
            head.replaceSubrange(now, with: parts[0][was])
        }
        head = MeetingFile.recolor(head, from: old, to: new, number: SpeakerColors.number(old))
        try? (head + "\n## Transcript" + transcript).write(to: meeting.url, atomically: true, encoding: .utf8)
        VoiceBook.renamed(old, to: new, in: meeting.url)
        changed()
    }

    /// Action items not done yet: yours as they are, others' with their name in front.
    private var openItems: [String] {
        #if os(macOS)
        let me = NSFullUserName().split(separator: " ").first.map { String($0).lowercased() }
        #else
        let me: String? = nil
        #endif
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
        guard let i = meeting.text.components(separatedBy: "\n").firstIndex(where: MeetingFile.isMeta),
              var lines = current(i) else { return }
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

    /// The file's lines as they are now, when line `i` is still the one the page shows. The page's text can be a few
    /// seconds old, and a line number from it would hit the wrong line if the file moved since. nil (and the page
    /// refreshed) when it did, and while the notes are being taken or written.
    private func current(_ i: Int) -> [String]? {
        guard !live else { return nil }
        let shown = meeting.text.components(separatedBy: "\n")
        let now = (try? String(contentsOf: meeting.url, encoding: .utf8))?.components(separatedBy: "\n")
        guard let now, now.indices.contains(i), shown.indices.contains(i), now[i] == shown[i] else { changed(); return nil }
        return now
    }

    private func setLine(_ i: Int, text: String) {
        guard var lines = current(i), let end = lines[i].range(of: ":**") else { return }
        let t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return removeLine(i) }
        lines[i] = String(lines[i][..<end.upperBound]) + " " + t
        save(lines)
    }

    /// A line fixed by hand. When it was a word or a name ("Luka" → "Luca") that's wrong elsewhere in the note too,
    /// asks whether to fix it everywhere.
    private func lineEdited(_ i: Int, was: String, now: String) {
        setLine(i, text: now)
        guard var fix = WordFix.between(was, now),
              let note = try? String(contentsOf: meeting.url, encoding: .utf8) else { return }
        fix.count = fix.occurrences(in: note)
        if fix.count > 0 { wordFix = fix }
    }

    /// The word fixed in the rest of the note: the other lines, the recap and your notes. A name or a term is
    /// learned too (the Dictionary), so the next meeting hears it right.
    private func fixEverywhere(_ fix: WordFix) {
        guard !live, let note = try? String(contentsOf: meeting.url, encoding: .utf8) else { return }
        let fixed = fix.apply(to: note)
        guard fixed != note else { return }
        try? fixed.write(to: meeting.url, atomically: true, encoding: .utf8)
        if fix.learnable { Vocabulary.add(word: fix.new, heardAs: fix.old) }
        changed()
    }

    /// One line was said by someone else. The voice book isn't taught from a single line.
    private func setSpeaker(_ i: Int, time: String, to name: String) {
        guard var lines = current(i), let end = lines[i].range(of: ":**") else { return }
        lines[i] = "**\(time) \(name):**" + lines[i][end.upperBound...]
        save(lines)
    }

    private func removeLine(_ i: Int) {
        guard var lines = current(i) else { return }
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
        guard var lines = current(line) else { return }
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

#if os(macOS)
/// In the Improve panel: the recap written again the way you ask, from a few quick choices or your own words.
/// The names and the transcript stay as they are.
private struct RecapYourWay: View {
    let write: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.closeDropdown) private var close

    /// What each quick choice asks for.
    static let quick: [(title: String, ask: String)] = [
        ("Shorter", "Shorter"), ("Longer", "Longer, with more detail"), ("English", "In English"), ("Italiano", "In Italian"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 11) {
                Image(systemName: "text.badge.star")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color(nsColor: .systemTeal).gradient, in: .rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Recap Again, Your Way").font(.system(size: 13, weight: .medium))
                    Text("Same names and transcript, a new recap written as you ask.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 5) {
                ForEach(Self.quick, id: \.title) { q in
                    SaveChip(title: q.title) { send(q.ask) }
                }
            }
            TextField("", text: $draft, prompt: Text("Or your own words: only Marco's tasks…"))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Color.primary.opacity(focused ? 0.1 : 0.06), in: .rect(cornerRadius: 8))
                .onSubmit { send(draft) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }

    private func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        close()
        write(t)
    }
}
#endif

/// Your notes on a meeting that's over: what the recording missed (what was said before it started, a name, a
/// number). Saved, the recap is written again with them, the same names and transcript; they stay under the recap
/// as "Your notes".
private struct YourNotesSheet: View {
    let typed: String
    /// The new notes, or nil to leave them as they were.
    let done: (String?) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var changed: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines) != typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            editor
                .padding(.horizontal, 16)
                .navigationTitle("Your Notes")
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    Text(Self.footnote).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.bottom, 8)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { done(nil) } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { done(changed ? draft : nil) }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        // Swiped away by mistake, the notes would be lost: Cancel or Done.
        .interactiveDismissDisabled(changed)
        .onAppear { draft = typed; focused = true }
        #else
        VStack(alignment: .leading, spacing: 12) {
            Text("Your Notes").font(.title3.weight(.semibold))
            Text(Self.footnote).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            editor
                .padding(8)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
                .frame(minHeight: 180)
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Done") { done(changed ? draft : nil) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 460)
        .onAppear { draft = typed; focused = true }
        #endif
    }

    private static let footnote = "What the recording missed: what was said before you started it, a name, a number, a decision. When you're done, the recap is written again with it, with the same names and transcript."

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if draft.isEmpty {
                Text("Before I started recording we'd agreed on the 15th. Marco is Marco Bianchi from Acme.")
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5).padding(.top, 8)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $draft)
                .scrollContentBackground(.hidden)
                .focused($focused)
                .accessibilityLabel("Your notes")
        }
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
                .lineLimit(1).fixedSize()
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
            .presentationCompactAdaptation(.popover)
        }
    }

    private func done() {
        editing = false
        if draft != place { save(draft) }
    }
}

/// Playing the call's recording: pause, 15 s back and on, where it is, close.
struct PlayerBar: View {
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
    var about: () -> SpeakerAbout = { SpeakerAbout() }
    let edit: (String) -> Void
    let saidBy: (String) -> Void
    let delete: () -> Void
    /// Plays the call's recording from this line, when there is one.
    var play: (() -> Void)?
    @State private var editing = false
    @State private var draft = ""
    @State private var hover = false
    @FocusState private var focused: Bool
    /// A pointer that hovers: the Mac. On the iPhone, long-press a line for the same things.
    #if os(macOS)
    static let hovers = true
    #else
    static let hovers = false
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let play, hover, Self.hovers {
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
                                        others: speakers.filter { $0 != speaker && $0 != "You" }, about: about, rename: rename)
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
                            #if os(macOS)
                            .onExitCommand { editing = false }
                            #endif
                            .onChange(of: focused) { if !focused && editing { save() } }
                            .onAppear { focused = true }
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.quaternary, in: .rect(cornerRadius: 6))
                            .padding(.horizontal, -6).padding(.vertical, -3)
                    } else {
                        Text(marked).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading)
                        if editable && Self.hovers {
                            Button { start() } label: { Image(systemName: "pencil").foregroundStyle(.secondary) }
                                .buttonStyle(.plain)
                                .help("Edit this line")
                                .opacity(hover ? 1 : 0)
                        }
                    }
                }
            }
            // When it was said: always on the right, like the times in the recap. On the iPhone, with a
            // recording, a tap plays it from there.
            #if os(iOS)
            if let play {
                Button(action: play) {
                    Label(time, systemImage: "play.fill").labelStyle(TimeLabel())
                }
                .buttonStyle(.plain)
                .padding(.top, 3)
            } else {
                timeText
            }
            #else
            timeText
            #endif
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

    private var timeText: some View {
        Text(time).font(.caption).monospacedDigit().foregroundStyle(.tertiary)
            .lineLimit(1)
            .frame(minWidth: 36, alignment: .trailing)
            .padding(.top, 3)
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

/// A speaker's name in the transcript. Tap a voice from the other side to put a real name on it, confirm a
/// guess ("Luca?"), or say it's the same person as another voice (the call split one person in two).
private struct SpeakerName: View {
    let name: String
    var color: Color = .primary
    let canRename: Bool
    var others: [String] = []
    var about: () -> SpeakerAbout = { SpeakerAbout() }
    let rename: (String) -> Void
    @State private var shown: SpeakerAbout?
    @State private var hover = false
    #if DEBUG
    @MainActor private static var opened = false
    #endif

    var body: some View {
        let guess = name.hasSuffix("?")
        let text = HStack(spacing: 4) {
            Text(guess ? String(name.dropLast()) : name).font(.callout.weight(.semibold)).foregroundStyle(color)
                .lineLimit(1).truncationMode(.tail)
            if guess {
                // A guess from what was said: a small mark asking to confirm it.
                Image(systemName: "questionmark.circle.fill").font(.caption).foregroundStyle(.orange)
            }
        }
        if canRename {
            Button { shown = about() } label: {
                text.underline(hover, color: .secondary)
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help(guess ? "Is this \(name.dropLast())?" : "Rename \(name)")
            #if DEBUG
            // -nameSheet "Luca?": opens that voice's sheet once, for checking it.
            .task {
                if UserDefaults.standard.string(forKey: "nameSheet") == name, !Self.opened {
                    Self.opened = true
                    try? await Task.sleep(for: .seconds(1))
                    shown = about()
                }
            }
            #endif
            #if os(iOS)
            .sheet(item: $shown) { a in
                SpeakerSheet(name: name, about: a, others: others) { new in
                    shown = nil
                    if let new { rename(new) }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            #else
            .popover(item: $shown, arrowEdge: .bottom) { a in
                SpeakerSheet(name: name, about: a, others: others) { new in
                    shown = nil
                    if let new { rename(new) }
                }
                .frame(width: 380)
            }
            #endif
        } else {
            text
        }
    }
}

/// What the sheet for naming a voice shows.
struct SpeakerAbout: Identifiable {
    let id = UUID()
    var lines = 0
    /// Their longest few lines, in order: time and text.
    var quotes: [(time: String, text: String)] = []
    /// Names it could be: the people invited, yours, and names said in the meeting, none of them taken.
    var names: [String] = []
    /// "Luca", when the note guessed "Luca?".
    var guess: String?
    /// The label to go back to when the guess is wrong: "Person 3".
    var unnamed = "Person 1"
    /// Plays the recording from a time, when there is one.
    var play: ((String) -> Void)?

    /// People's names said in the meeting, most said first.
    static func mentioned(in text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var count: [String: Int] = [:]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if tag == .personalName {
                let n = String(text[range])
                if n.first?.isUppercase == true, n.count > 1 { count[n, default: 0] += 1 }
            }
            return true
        }
        // What Apple's tagger misses, mostly Italian: someone spoken to ("Marco, did we…", "grazie Luca",
        // "come ha detto Sara").
        let cue = /(?:^|[.?!]\s+)(\p{Lu}\p{Ll}{2,}),|(?i:grazie|bravo|brava|ciao|con|detto|thanks|thank you|hi|hey|with)\s+(\p{Lu}\p{Ll}{2,})\b/
        for m in text.matches(of: cue) {
            guard let n = (m.output.1 ?? m.output.2).map(String.init), !Self.notNames.contains(n.lowercased()) else { continue }
            count[n, default: 0] += 1
        }
        return count.sorted { $0.value > $1.value }.map(\.key)
    }

    /// Words that start a sentence with a comma after them but aren't names.
    private static let notNames: Set<String> = ["allora", "quindi", "però", "ecco", "comunque", "cioè", "infatti", "okay",
        "sì", "no", "bene", "certo", "perfetto", "beh", "dunque", "anyway", "well", "yes", "yeah", "so", "now", "right",
        "also", "but", "and", "then", "sure", "poi", "ma", "anche", "inoltre", "invece", "insomma", "praticamente"]
}

/// Putting a name on a voice: who it sounds like, what they said (and hear it), names it could be, or the same
/// person as another voice. A sheet on the iPhone, a popover on the Mac.
private struct SpeakerSheet: View {
    let name: String
    let about: SpeakerAbout
    let others: [String]
    /// The new name, or nil to leave it as it is.
    let done: (String?) -> Void
    @State private var draft = ""
    @FocusState private var typing: Bool

    private var title: String { about.guess ?? name }
    private var trimmed: String { draft.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            ScrollView { content.padding(.horizontal, 20).padding(.bottom, 20) }
                .scrollBounceBehavior(.basedOnSize)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { done(nil) }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) { done(trimmed) }
                            .disabled(trimmed.isEmpty)
                    }
                }
        }
        #else
        VStack(alignment: .leading, spacing: 0) {
            ScrollView { content.padding(18) }
                .frame(maxHeight: 520)
                .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Rename") { done(trimmed) }.keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
            .padding(14)
        }
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                SpeakerAvatar(name: name, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(about.guess != nil ? "Is this \(title)?" : "Who is \(name)?").font(.title3.weight(.semibold))
                    Text(about.lines == 1 ? "1 line in this meeting" : "\(about.lines) lines in this meeting")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 6)

            if let guess = about.guess {
                VStack(alignment: .leading, spacing: 12) {
                    Text("A guess from what was said: someone called them \(guess). Changes it everywhere in this meeting.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button { done(guess) } label: {
                            Label("Yes, it's \(guess)", systemImage: "checkmark").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        Button { done(about.unnamed) } label: {
                            Text("No").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                    .controlSize(.large)
                }
                .padding(14)
                .background(.orange.opacity(0.1), in: .rect(cornerRadius: 18))
            }

            if !about.quotes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    heading("What they said")
                    ForEach(Array(about.quotes.enumerated()), id: \.offset) { _, q in
                        HStack(alignment: .top, spacing: 10) {
                            Text("“\(q.text)”")
                                .font(.callout)
                                .lineLimit(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let play = about.play {
                                Button { play(q.time) } label: {
                                    Label(q.time, systemImage: "play.fill")
                                        .font(.caption.weight(.medium)).monospacedDigit()
                                        .padding(.horizontal, 9).padding(.vertical, 5)
                                        .background(.fill.tertiary, in: .capsule)
                                }
                                .buttonStyle(.plain)
                                .help("Hear it")
                            } else {
                                Text(q.time).font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                            }
                        }
                        .padding(12)
                        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                heading(about.guess != nil ? "Or someone else" : "Name")
                if !about.names.isEmpty {
                    FlowLayout(spacing: 8) {
                        ForEach(about.names, id: \.self) { n in
                            Button { draft = n; typing = false } label: { chip(n, on: trimmed == n) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                TextField("Another name", text: $draft)
                    .focused($typing)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .onSubmit { if !trimmed.isEmpty { done(trimmed) } }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 12))
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    #endif
            }

            if !others.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    heading("Or the same person as")
                    FlowLayout(spacing: 8) {
                        ForEach(others, id: \.self) { o in
                            Button { done(o) } label: {
                                HStack(spacing: 6) {
                                    SpeakerAvatar(name: o, size: 20)
                                    Text(o).font(.callout.weight(.medium))
                                }
                                .padding(.leading, 5).padding(.trailing, 12).padding(.vertical, 5)
                                .background(.fill.tertiary, in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("Their lines become one voice.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func chip(_ n: String, on: Bool) -> some View {
        Text(n).font(.callout.weight(.medium))
            .padding(.horizontal, 13).padding(.vertical, 7)
            .foregroundStyle(on ? Color.white : .primary)
            .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: .capsule)
    }
}

/// "▶ 3:09" in the transcript, small and grey.
private struct TimeLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 8))
            configuration.title.font(.caption).monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(.fill.tertiary, in: .capsule)
    }
}
