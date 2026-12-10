import SwiftUI
import SwiftData

struct MenuBarLabel: View {
    @Environment(DictationController.self) private var controller
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            // While taking meeting notes: a record dot and the time, so it's clear the call is being heard.
            // (Not a TimelineView: inside the menu bar label it redraws in a loop and freezes the app.)
            if MeetingController.shared.isRecording {
                let s = MeetingController.shared.elapsed
                Label(s >= 3600 ? "\(s / 3600)h \(s / 60 % 60)m" : "\(s / 60):\(String(format: "%02d", s % 60))",
                      systemImage: "record.circle")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
            } else if controller.isPaused {
                Image(systemName: "pause.circle")
            } else {
                // Stays the same while recording: the pill already shows that, and a changing icon
                // makes the menu bar jump. The l of the app icon, drawn in the menu bar's own colour.
                Image("LapisMark")
            }
        }
            .onAppear {
                WindowRouter.openWindow = openWindow
                WindowRouter.openSettings = openSettings
            }
    }
}

struct MenuBarView: View {
    @Environment(DictationController.self) private var controller
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.Key.language) private var language = "auto"
    @Query(sort: \Dictation.date, order: .reverse) private var history: [Dictation]

    var body: some View {
        @Bindable var controller = controller
        let todayWords = history.prefix { Calendar.current.isDateInToday($0.date) }.reduce(0) { $0 + $1.words }

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Format.number(todayWords)) words today")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                    EngineStatus()
                }
                Spacer()
            }

            Picker("Language", selection: $language) {
                Text("Auto").tag("auto")
                Text("English").tag("en")
                Text("Italian").tag("it")
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if let last = history.first {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Last dictation").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(last.date, format: .relative(presentation: .named))
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    Text(last.text)
                        .lineLimit(3)
                        .font(.callout)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button("Copy") { Paster.copy(last.text) }
                        Button("Paste again") { dismiss(); controller.pasteLast() }
                    }
                    .controlSize(.small)
                    .buttonStyle(.glass)
                }
                .padding(10)
                .background(.fill.quaternary, in: .rect(cornerRadius: 10))
            }

            MeetingRow()

            Divider()

            VStack(spacing: 2) {
                MenuRow(title: "Open \(AppInfo.name)", shortcut: nil) {
                    dismiss(); NSApp.activate(); openWindow(id: WindowID.main)
                }
                MenuRow(title: "Settings…", shortcut: "⌘,") {
                    dismiss(); NSApp.activate(); openSettings()
                }
                MenuRow(title: controller.isPaused ? "Resume dictation" : "Pause dictation", shortcut: nil) {
                    controller.isPaused.toggle()
                }
                MenuRow(title: "Quit \(AppInfo.name)", shortcut: "⌘Q") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

/// Taking notes right now (the call, the time, Open and Stop), or the last meeting and the buttons to start one.
private struct MeetingRow: View {
    @Environment(\.dismiss) private var dismiss
    @State private var last: MeetingFile?
    /// The next meeting in Calendar, when it's on now or starts in the next 12 hours.
    @State private var next: MeetingCalendar.Upcoming?
    private var meetings: MeetingController { .shared }

    var body: some View {
        VStack(spacing: 12) {
            if meetings.isRecording || meetings.bot != nil || next != nil || last != nil { card }
            // Starting notes isn't about the meeting above: its own row.
            if !meetings.isRecording, meetings.bot == nil {
                HStack(spacing: 8) {
                    Button { dismiss(); meetings.start() } label: {
                        Label("Take Notes", systemImage: "record.circle").frame(maxWidth: .infinity)
                    }
                    .help("For a call on this Mac it didn't notice")
                    Button { dismiss(); meetings.startInPerson() } label: {
                        Label("In Person", systemImage: "person.2").frame(maxWidth: .infinity)
                    }
                    .help("A meeting in the room: only the mic, and the voices told apart at the end")
                }
                .buttonStyle(.glass).controlSize(.regular)
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: meetings.isRecording) { refresh() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case let .recording(call, started) = meetings.state {
                HStack(spacing: 10) {
                    AppIcon(bundleID: call.app.bundleID, service: call.service)
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(.red).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(.background, lineWidth: 1.5))
                                .offset(x: 3, y: 3)
                        }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(call.title).font(.callout.weight(.medium)).lineLimit(1)
                        HStack(spacing: 0) {
                            Text(meetings.bot == nil ? "Taking notes · " : "The bot is taking notes · ")
                            Text(started, style: .timer).monospacedDigit()
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                }
                HStack(spacing: 8) {
                    Button {
                        if let f = meetings.lastFile { dismiss(); MeetingLink.open(f) }
                    } label: { Label("Live Transcript", systemImage: "text.alignleft").frame(maxWidth: .infinity) }
                    Button { meetings.stop() } label: { Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                        .tint(.red)
                }
                .buttonStyle(.glass).controlSize(.small)
            } else if let bot = meetings.bot {
                HStack(spacing: 10) {
                    AppIcon(bundleID: "", service: meetings.bot?.platform.service ?? "meet.google.com")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(meetings.botEvent?.title ?? meetings.bot?.platform.name ?? "Google Meet").font(.callout.weight(.medium)).lineLimit(1)
                        Text(bot.state == .waiting ? "The bot is waiting to be let in" : "The bot is joining")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button("Call Back") { meetings.recallBot() }
                        .buttonStyle(.glass).controlSize(.small)
                }
            } else if next != nil || last != nil {
                Text("Meetings").font(.caption).foregroundStyle(.secondary)
                if let next {
                    HStack(spacing: 10) {
                        AppIcon(bundleID: "", service: next.service)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(next.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text(next.when).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if next.botCanJoin {
                            if meetings.botBooked.contains(next.id) {
                                Button { meetings.unbookBot(next) } label: { Image(systemName: "person.badge.clock.fill") }
                                    .help("The bot joins at \(next.start.shortTime). Click to cancel.")
                            } else {
                                Button("Send Bot") { meetings.sendBot(to: next) }
                                    .help("The bot joins this call for you and takes the notes")
                            }
                        }
                        if next.link != nil {
                            Button("Join") { dismiss(); next.join() }
                        }
                    }
                    .buttonStyle(.glass).controlSize(.small)
                }
                if let last {
                    Button {
                        dismiss(); MeetingLink.open(last.url)
                    } label: {
                        HStack(spacing: 10) {
                            AppIcon(bundleID: last.bundleID ?? "", service: last.service)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(last.title).font(.callout.weight(.medium)).lineLimit(1)
                                (Text(last.started, format: .relative(presentation: .named)) + Text(" · " + recap(last)))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Open these notes")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 10))
    }

    private func refresh() {
        let all = MeetingFile.all()
        // The last meeting stays for 3 hours after it ended, then it's in the app's Meetings page.
        last = all.first.flatMap { ended($0) > Date().addingTimeInterval(-3 * 3600) ? $0 : nil }
        next = MeetingCalendar.upcoming(days: 1).first {
            $0.start < Date().addingTimeInterval(12 * 3600) && (meetings.isRecording || !$0.hadNotes(in: all))
        }
    }

    /// When a meeting ended: its start plus its length.
    private func ended(_ m: MeetingFile) -> Date { m.started.addingTimeInterval(m.seconds ?? 0) }

    /// The recap's first point, or how long it was.
    private func recap(_ m: MeetingFile) -> String {
        let lines = m.text.components(separatedBy: "\n")
        if let i = lines.firstIndex(of: "## Recap"),
           let point = lines[(i + 1)...].prefix(while: { !$0.hasPrefix("## ") }).first(where: { $0.hasPrefix("- ") }) {
            return String(point.dropFirst(2))
        }
        return m.length.map { "\($0), no recap" } ?? "No recap"
    }
}

/// "Ready" with a green dot, plus which engine is in use.
struct EngineStatus: View {
    @Environment(DictationController.self) private var controller
    // Read so it redraws when the service or its model changes in Settings.
    @AppStorage(Prefs.Key.speechEngine) private var engine = "groq"
    @AppStorage("speechModel") private var groqModel = ""
    @AppStorage("speechModel.openrouter") private var openRouterModel = ""

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var hasKey: Bool { SpeechService.cloud != nil }

    private var color: Color {
        if controller.phase == .listening { return .red }
        if controller.isPaused || !controller.accessibilityTrusted { return .orange }
        return .green
    }

    private var label: String {
        if controller.phase == .listening { return "Listening" }
        if controller.isPaused { return "Paused" }
        if !controller.accessibilityTrusted { return "Needs Accessibility" }
        if let local = LocalModels.shared.active, Prefs.localOnly || !controller.connectivity.isOnline || !hasKey {
            return "Ready, \(local == .parakeet ? "Parakeet" : "Whisper") on this Mac"
        }
        if !controller.connectivity.isOnline || !hasKey { return "Ready, on this Mac" }
        if let service = controller.keyRejected { return "Ready, \(service) key rejected" }
        let _ = (engine, groqModel, openRouterModel)
        guard let service = SpeechService.cloud?.service else { return "Ready" }
        return "Ready, " + (service.modelName.map { "\($0) on \(service.name)" } ?? service.name)
    }
}

private struct MenuRow: View {
    let title: String
    let shortcut: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let shortcut { Text(shortcut).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(hover ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct KeyCaps: View {
    let keys: [String]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                Text(k)
                    .font(.system(size: 11, weight: .medium))
                    .frame(minWidth: 18, minHeight: 18)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 4))
            }
        }
        .foregroundStyle(.secondary)
    }
}
