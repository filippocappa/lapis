import SwiftUI

/// The floating pill. One Liquid Glass capsule that reshapes itself as the dictation moves along.
struct PillView: View {
    @Environment(DictationController.self) private var controller
    @Namespace private var glass
    @AppStorage(Prefs.Key.pillPlace) private var place = "pill"

    var body: some View {
        GlassEffectContainer {
            if controller.phase != .idle && place != "notch" {
                PillContent(phase: controller.phase, levels: controller.levels, startedAt: controller.startedAt,
                            command: controller.command, note: controller.writingNote, onUndo: controller.undoLearned,
                            live: controller.liveCard ? LiveText() : controller.live, escArmed: controller.escArmed)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("pill", in: glass)
                    .glassEffectTransition(.materialize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 18)
        .animation(.spring(duration: 0.38, bounce: 0.16), value: controller.phase)
    }
}

/// What's inside the capsule for each phase. Kept separate so previews can show every state.
struct PillContent: View {
    let phase: DictationController.Phase
    var levels: [Float] = []
    var startedAt: Date?
    var command: DictationController.CommandKind?
    var note: String?
    var onUndo: () -> Void = {}
    /// The words heard so far, with "Show words as you talk" on, when they can't be shown at the cursor.
    var live = LiveText()
    /// Smaller, for the notch.
    var compact = false
    /// Esc was pressed once: say a second one cancels.
    var escArmed = false

    private var tag: String? {
        switch command {
        case .rewrite: "Edit selection"
        case .action, .assistant: "Command"
        case .translate: Self.translateTarget(language)
        case nil: language == "auto" ? nil : language.uppercased()
        }
    }

    @AppStorage(Prefs.Key.language) private var language = "auto"

    /// The tag while recording a translation: where it's going, when the language is set.
    private static func translateTarget(_ language: String) -> String {
        switch language {
        case "it": "IT → EN"
        case "en": "EN → IT"
        default: "Translate"
        }
    }

    var body: some View {
        Group {
            switch phase {
            case .idle:
                EmptyView()

            case .listening:
                HStack(spacing: 12) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(.red)
                        .shadow(color: .red.opacity(0.7), radius: 4)
                        .symbolEffect(.pulse, options: .repeating)
                    Waveform(levels: levels)
                    if escArmed {
                        Text("Esc again to cancel")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    } else if !live.isEmpty && !compact {
                        (Text(live.flatSettled) + Text(live.flatGuess).foregroundStyle(.secondary)
                            + Text(live.send ? "  ↵" : "").foregroundStyle(.secondary))
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(maxWidth: 300, alignment: .trailing)
                            .contentTransition(.interpolate)
                            .animation(.easeOut(duration: 0.2), value: live)
                    }
                    Elapsed(since: startedAt ?? .now)
                    if let tag {
                        Text(tag)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: .capsule)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, tag != nil ? 9 : 16)

            case .writing:
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(command == .rewrite ? "Rewriting" : command == .action ? "Working" : command == .assistant ? "Thinking" : command == .translate ? "Translating" : "Writing")
                    if escArmed {
                        Text("Esc again to cancel").foregroundStyle(.secondary).fixedSize()
                    } else if let note {
                        Text(note).foregroundStyle(.secondary).transition(.opacity)
                    }
                }
                .padding(.horizontal, 16)

            case let .pasted(words, latencyMs, offline):
                HStack(spacing: 9) {
                    StatusBadge(symbol: "checkmark", fill: offline ? Color.secondary : Color.green)
                    Text(words == 1 ? "1 word" : "\(words) words")
                    Text(offline ? "offline, on this Mac" : Format.seconds(latencyMs))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.leading, 9)
                .padding(.trailing, 16)

            case .copied:
                HStack(spacing: 9) {
                    StatusBadge(symbol: "doc.on.clipboard", fill: .secondary)
                    Text("Copied")
                    Text("no text box here, press ⌘V to paste").foregroundStyle(.secondary)
                }
                .padding(.leading, 9)
                .padding(.trailing, 16)

            case let .learned(word):
                HStack(spacing: 9) {
                    Image(systemName: "character.book.closed")
                    Text("Learned \(Text(word).fontWeight(.semibold))")
                    PillButton(title: "Undo", action: onUndo)
                }
                .padding(.leading, 15)
                .padding(.trailing, 7)

            case let .done(symbol, title, detail):
                HStack(spacing: 9) {
                    StatusBadge(symbol: symbol, fill: symbol == "doc.on.clipboard" ? Color.secondary : Color.green)
                    Text(title)
                    if let detail {
                        Text(detail).foregroundStyle(.secondary)
                            .truncationMode(.tail).frame(maxWidth: 300, alignment: .leading)
                    }
                }
                .padding(.leading, 9)
                .padding(.trailing, 16)

            case let .notice(notice):
                NoticeContent(notice: notice)
            }
        }
        .font(.system(size: compact ? 12 : 13))
        .lineLimit(1)
        .frame(height: compact ? 30 : 40)
        .fixedSize()
    }
}

private struct NoticeContent: View {
    let notice: DictationController.Notice

    var body: some View {
        HStack(spacing: 9) {
            switch notice {
            case .nothingHeard:
                Image(systemName: "mic.slash").foregroundStyle(.secondary)
                Text("Didn't catch anything")
            case .micDenied:
                Image(systemName: "mic.slash").foregroundStyle(.orange)
                Text("Microphone is off for \(AppInfo.name)")
                PillButton(title: "Open Settings") { Permissions.openMicrophoneSettings() }
            case .needsAccessibility:
                Image(systemName: "lock").foregroundStyle(.orange)
                Text("Allow Accessibility to paste")
                PillButton(title: "Open Settings") { Permissions.requestAccessibility() }
            case let .failed(message):
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text(message).truncationMode(.tail).frame(maxWidth: 340, alignment: .leading)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, notice == .micDenied || notice == .needsAccessibility ? 7 : 16)
    }
}

struct StatusBadge: View {
    let symbol: String
    let fill: Color
    @Environment(\.controlSize) private var size

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size == .small ? 8.5 : 10, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: size == .small ? 18 : 22, height: size == .small ? 18 : 22)
            .background(fill, in: .circle)
    }
}

struct PillButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.controlSize) private var size

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: size == .small ? 11 : 12, weight: .medium))
                .padding(.horizontal, size == .small ? 9 : 11)
                .frame(height: size == .small ? 22 : 26)
                .background(.quaternary, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// Bars that follow the voice, newest on the right.
struct Waveform: View {
    let levels: [Float]
    var barWidth: CGFloat = 3
    var maxHeight: CGFloat = 22

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule()
                    .fill(Color.primary)
                    .frame(width: barWidth, height: 3 + CGFloat(levels[i]) * (maxHeight - 3))
                    .opacity(i < 3 ? 0.35 + Double(i) * 0.2 : 1)
            }
        }
        .frame(height: maxHeight)
        .animation(.linear(duration: 0.07), value: levels)
    }
}

private struct Elapsed: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            let s = max(0, Int(ctx.date.timeIntervalSince(since)))
            Text("\(s / 60):\(String(format: "%02d", s % 60))")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

#if DEBUG
extension DictationController.Phase {
    static let gallery: [DictationController.Phase] = [
        .listening, .writing, .pasted(words: 38, latencyMs: 412, offline: false),
        .learned(word: "Supabase"), .pasted(words: 38, latencyMs: 1630, offline: true), .notice(.nothingHeard),
    ]
}

let sampleLevels: [Float] = [0.1, 0.2, 0.35, 0.6, 0.45, 0.8, 0.55, 0.3, 0.7, 0.9, 0.5, 0.35, 0.6, 0.75, 0.4, 0.25, 0.5, 0.65, 0.3, 0.2, 0.15, 0.1]

#Preview("Pill states") {
    VStack(spacing: 18) {
        ForEach(Array(DictationController.Phase.gallery.enumerated()), id: \.offset) { _, phase in
            PillContent(phase: phase, levels: sampleLevels, startedAt: .now.addingTimeInterval(-14))
                .glassEffect(.regular, in: .capsule)
        }
    }
    .padding(40)
    .frame(width: 520)
}
#endif
