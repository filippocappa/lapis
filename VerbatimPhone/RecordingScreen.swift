import SwiftUI

/// The meeting being recorded in the room: how long, the room's sound, the newest lines as they're written,
/// and Stop. Can be put away while it records or writes; Meetings opens the note once it's written.
/// Only the small views that draw the sound read it, so ten updates a second redraw just those.
struct RecordingScreen: View {
    @Environment(\.dismiss) private var dismiss
    private var meeting = PhoneMeeting.shared

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if meeting.isRecording { status }
                HStack {
                    if meeting.busy {
                        Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)) }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .accessibilityLabel("Hide")
                    }
                    Spacer()
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 20)

            switch meeting.phase {
            case .recording: recording
            case .writing(let step): writing(step)
            case .failed(let message): failed(message)
            case .saved, .idle: Spacer()
            }
        }
        .background {
            if meeting.isRecording { RoomGlow(meeting: meeting).ignoresSafeArea() }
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
            VStack(spacing: 8) {
                Text(meeting.title)
                    .font(.heroTitle)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let place = meeting.place {
                    Label(place, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)

            if let started = meeting.started {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    Text(clock(t.date.timeIntervalSince(started)))
                        .font(.system(size: 64, weight: .thin, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                .padding(.top, 22)
            }
            Waveform(meeting: meeting)
                .frame(height: 76)
                .padding(.top, 14)
            Text(meeting.paused ? "Paused while the phone call is on" : "Listening to the room")
                .font(.footnote.weight(.medium))
                .foregroundStyle(meeting.paused ? .orange : .secondary)
                .padding(.top, 12)

            Spacer(minLength: 16)
            captions
                .padding(.horizontal, 24)
            Spacer(minLength: 16)

            Button { meeting.stop() } label: {
                Label("Stop and write the notes", systemImage: "stop.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
            .controlSize(.large)
            .padding(.horizontal, 24)
            Text("You can lock the phone: it keeps listening.")
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.top, 10)
                .padding(.bottom, 16)
        }
    }

    /// The newest lines as captions, the newest biggest, older ones fading away above it.
    private var captions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Live transcript", systemImage: "text.quote")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                Spacer(minLength: 0)
                if meeting.recent.isEmpty {
                    Text("What's said shows up here every half minute or so.")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(Array(meeting.recent.enumerated()), id: \.element) { i, line in
                        let newest = i == meeting.recent.count - 1
                        Text(line)
                            .font(newest ? .title3.weight(.medium) : .body)
                            .foregroundStyle(newest ? .primary : .secondary)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
            }
            .lineSpacing(3)
            .frame(maxWidth: .infinity, maxHeight: 200, alignment: .bottomLeading)
            .clipped()
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.35)],
                               startPoint: .top, endPoint: .bottom)
            }
            .animation(.easeOut(duration: 0.35), value: meeting.recent)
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

/// The room's loudness over the last few seconds, mirrored around the middle, fading in from the left.
private struct Waveform: View {
    let meeting: PhoneMeeting

    var body: some View {
        let levels = meeting.levels
        Canvas { ctx, size in
            let n = levels.count
            guard n > 0 else { return }
            let step = size.width / CGFloat(n)
            let bar = max(2, step * 0.5)
            let quiet = meeting.paused
            for (i, l) in levels.enumerated() {
                let h = max(bar, size.height * CGFloat(min(1, l * 1.1)))
                let rect = CGRect(x: CGFloat(i) * step + (step - bar) / 2, y: (size.height - h) / 2, width: bar, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 2),
                         with: .color(quiet ? .orange.opacity(0.5) : .red))
            }
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.5), location: 0.35),
                                   .init(color: .black, location: 0.85)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .padding(.horizontal, 24)
        .animation(.linear(duration: 0.1), value: levels)
        .accessibilityHidden(true)
    }
}

/// A red light behind the screen that swells with the room's sound.
private struct RoomGlow: View {
    let meeting: PhoneMeeting

    var body: some View {
        let level = Double(meeting.paused ? 0 : meeting.levels.suffix(4).max() ?? 0)
        RadialGradient(colors: [.red.opacity(0.10 + 0.22 * level), .clear],
                       center: UnitPoint(x: 0.5, y: 0.3), startRadius: 0, endRadius: 360 + 80 * level)
            .animation(.easeOut(duration: 0.2), value: level)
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
