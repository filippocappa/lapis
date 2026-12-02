import SwiftUI

/// The meeting being recorded in the room: how long, the room's sound, the newest lines as they're written,
/// and Stop. Can be put away while it records or writes; Meetings opens the note once it's written.
/// Only the small views that draw the sound read it, so ten updates a second redraw just those.
struct RecordingScreen: View {
    @Environment(\.dismiss) private var dismiss
    private var meeting = PhoneMeeting.shared
    @State private var confirmCancel = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if meeting.isRecording { status }
                HStack {
                    if meeting.busy {
                        Button { dismiss() } label: {
                            Label("Hide", systemImage: "chevron.down")
                                .font(.body.weight(.semibold))
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                    }
                    Spacer()
                    if meeting.isRecording {
                        Button("Cancel") { confirmCancel = true }
                            .font(.body.weight(.semibold))
                            .buttonStyle(.glass)
                            .controlSize(.large)
                    }
                }
            }
            .frame(height: 52)
            .padding(.horizontal, 16)
            .confirmationDialog("Throw this recording away?", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Throw It Away", role: .destructive) {
                    meeting.cancel()
                    dismiss()
                }
                Button("Keep Recording", role: .cancel) {}
            } message: {
                Text("No notes are written and nothing is kept.")
            }

            switch meeting.phase {
            case .recording: recording
            case .writing(let step): writing(step)
            case .failed(let message): failed(message)
            case .saved, .idle: Spacer()
            }
        }
    }

    // MARK: Recording

    /// Recording, or paused for a phone call.
    private var status: some View {
        HStack(spacing: 7) {
            Circle().fill(meeting.paused ? .orange : .red).frame(width: 8, height: 8)
            Text(meeting.paused ? "PAUSED" : "REC")
                .font(.caption.weight(.bold))
                .tracking(1.2)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
    }

    private var recording: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text(meeting.title)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let place = meeting.place {
                    Label(place, systemImage: "mappin.and.ellipse").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)

            if let started = meeting.started {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    Text(clock(t.date.timeIntervalSince(started)))
                        .font(.system(size: 54, weight: .thin, design: .rounded))
                        .monospacedDigit()
                }
                .padding(.top, 10)
            }
            Waveform(meeting: meeting)
                .frame(height: 44)
                .padding(.top, 6)

            Captions(meeting: meeting)
                .padding(.top, 20)

            VStack(spacing: 8) {
                Button { meeting.stop() } label: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.white)
                        .frame(width: 22, height: 22)
                        .frame(width: 64, height: 64)
                        .background(.red, in: .circle)
                        .padding(4)
                        .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop and write the notes")
                Text("Stop and write the notes")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
    }

    // MARK: After

    private static let steps = ["Finishing the transcript", "Telling the voices apart", "Writing the recap"]

    /// The three steps after Stop, ticked off as they go.
    private func writing(_ step: String) -> some View {
        let now = Self.steps.firstIndex(of: step) ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Image(systemName: "doc.text")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(.red.gradient, in: .rect(cornerRadius: 16))
            Text("Writing your notes")
                .font(.heroTitle)
                .padding(.top, 18)
            Text(meeting.title)
                .font(.title3)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, name in
                    HStack(spacing: 14) {
                        ZStack {
                            if i < now {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else if i == now {
                                ProgressView()
                            } else {
                                Image(systemName: "circle").foregroundStyle(.quaternary)
                            }
                        }
                        .font(.title2)
                        .frame(width: 28)
                        Text(name)
                            .font(.body.weight(i == now ? .semibold : .regular))
                            .foregroundStyle(i > now ? .secondary : .primary)
                    }
                }
            }
            .padding(.top, 30)
            .animation(.snappy, value: now)
            Spacer()
            Label("Keep Verbatim open for a minute or two. The note opens here when it's ready, and it's on your Mac too.",
                  systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "mic.slash")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 72, height: 72)
                .background(.fill.tertiary, in: .circle)
            Text("Couldn't record").font(.title2.bold())
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal, 40)
            Spacer()
            Button {
                meeting.reset()
                dismiss()
            } label: {
                Text("Close").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(.horizontal, 24).padding(.bottom, 16)
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The room's loudness over the last few seconds, fading in from the left. Drawn straight, ten times a
/// second, with nothing animating in between.
private struct Waveform: View {
    let meeting: PhoneMeeting

    var body: some View {
        let levels = meeting.levels
        let quiet = meeting.paused
        Canvas { ctx, size in
            let n = levels.count
            guard n > 0 else { return }
            let step = size.width / CGFloat(n)
            let bar = max(2, step * 0.5)
            for (i, l) in levels.enumerated() {
                let h = max(bar, size.height * CGFloat(min(1, l * 1.1)))
                let rect = CGRect(x: CGFloat(i) * step + (step - bar) / 2, y: (size.height - h) / 2, width: bar, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 2),
                         with: .color(quiet ? .orange.opacity(0.5) : .red.opacity(0.25 + 0.75 * Double(i) / Double(n))))
            }
        }
        .padding(.horizontal, 32)
        .accessibilityHidden(true)
    }
}

/// What's been said, as captions: the newest at the bottom, the ones before it scrolling up and fading. Lines
/// come from the transcriber in bunches every ten seconds or so; they're shown one at a time, so it reads
/// like someone typing rather than a block dropping in.
private struct Captions: View {
    let meeting: PhoneMeeting
    @State private var shown = 0

    var body: some View {
        let lines = meeting.recent
        let hidden = max(0, min(lines.count, meeting.heard - shown))
        let visible = Array(lines.dropLast(hidden))
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if visible.isEmpty {
                    Text(meeting.heard == 0 ? "What's said shows up here in a few seconds. You can lock the phone: it keeps listening." : "")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(Array(visible.enumerated()), id: \.offset) { i, line in
                        let newest = i == visible.count - 1
                        Text(line)
                            .font(.title3.weight(newest ? .medium : .regular))
                            .foregroundStyle(newest ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 60)
            .padding(.bottom, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.hidden)
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3)],
                           startPoint: .top, endPoint: .bottom)
        }
        .onAppear { shown = meeting.heard }
        .task(id: meeting.heard) {
            while shown < meeting.heard, !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.5)) { shown += 1 }
                try? await Task.sleep(for: .milliseconds(900))
            }
        }
    }
}

/// The Take Notes button while a meeting is being recorded: the time, in red. Opens the recording again.
struct RecordingBadge: View {
    let started: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let s = max(0, Int(t.date.timeIntervalSince(started)))
            Label(String(format: "%d:%02d", s / 60, s % 60), systemImage: "record.circle.fill")
                .labelStyle(.titleAndIcon)
                .monospacedDigit()
        }
    }
}
