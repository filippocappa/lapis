import SwiftUI

/// The meeting being recorded in the room: how long, the room's sound, the newest lines as they're written,
/// and Stop. Can be put away while it records or writes; Meetings opens the note once it's written.
struct RecordingScreen: View {
    @Environment(\.dismiss) private var dismiss
    private var meeting = PhoneMeeting.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if meeting.busy {
                    Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)) }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Hide")
                }
                Spacer()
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
    }

    // MARK: Recording

    private var recording: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text(meeting.title)
                    .font(.heroTitle)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let place = meeting.place {
                    Label(place, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)

            Spacer(minLength: 20)

            if let started = meeting.started {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    Text(clock(t.date.timeIntervalSince(started)))
                        .font(.system(size: 68, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            Waveform(levels: meeting.levels)
                .frame(height: 64)
                .padding(.horizontal, 28)
                .padding(.top, 14)
            Text(meeting.paused ? "Paused while the phone call is on" : "Listening to the room")
                .font(.footnote.weight(.medium))
                .foregroundStyle(meeting.paused ? .orange : .secondary)
                .padding(.top, 10)

            Spacer(minLength: 20)

            live
                .padding(.horizontal, 20)

            Spacer(minLength: 20)

            Button { meeting.stop() } label: {
                ZStack {
                    Circle().fill(.red).frame(width: 78, height: 78)
                    RoundedRectangle(cornerRadius: 7).fill(.white).frame(width: 28, height: 28)
                }
                .padding(6)
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 3))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop and write the notes")
            Text("Stop and write the notes").font(.footnote).foregroundStyle(.secondary).padding(.top, 10)
                .padding(.bottom, 24)
        }
    }

    /// The newest lines, older ones fading out at the top.
    private var live: some View {
        VStack(alignment: .leading, spacing: 8) {
            if meeting.recent.isEmpty {
                Text("What's said shows up here every half minute or so. You can lock the phone: it keeps listening.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(meeting.recent.enumerated()), id: \.offset) { i, line in
                    Text(line)
                        .opacity(0.4 + 0.6 * Double(i + 1) / Double(meeting.recent.count))
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        .font(.callout)
        .lineSpacing(2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .boxed()
        .animation(.easeOut(duration: 0.3), value: meeting.recent)
    }

    // MARK: After

    private func writing(_ step: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView().controlSize(.large)
            Text(step).font(.title3.weight(.semibold))
            Text("Keep Verbatim open for a minute or two: the note opens here when it's ready, and it's on your Mac too.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 40)
            Spacer()
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "mic.slash").font(.largeTitle).foregroundStyle(.secondary)
            Text(message).multilineTextAlignment(.center).padding(.horizontal, 40)
            Button("Close") {
                meeting.reset()
                dismiss()
            }
            .buttonStyle(.glass)
            Spacer()
        }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The room's loudness over the last few seconds, as bars.
private struct Waveform: View {
    let levels: [Float]

    var body: some View {
        Canvas { ctx, size in
            let n = levels.count
            guard n > 0 else { return }
            let step = size.width / CGFloat(n)
            let bar = max(2, step * 0.55)
            for (i, l) in levels.enumerated() {
                let h = max(bar, size.height * CGFloat(l))
                let rect = CGRect(x: CGFloat(i) * step + (step - bar) / 2, y: (size.height - h) / 2, width: bar, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 2),
                         with: .color(.red.opacity(0.35 + 0.65 * Double(i) / Double(n))))
            }
        }
        .animation(.linear(duration: 0.1), value: levels)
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
