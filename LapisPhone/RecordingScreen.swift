import SwiftUI

/// The meeting being recorded in the room: how long, the room's sound, the newest lines as they're written,
/// and Stop. Can be put away while it records or writes; Meetings opens the note once it's written.
/// Only the small views that draw the sound read it, so ten updates a second redraw just those.
struct RecordingScreen: View {
    @Environment(\.dismiss) private var dismiss
    private var meeting = PhoneMeeting.shared
    @State private var confirmCancel = false
    @State private var typing = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if meeting.isRecording { status }
                HStack {
                    if meeting.busy {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.down")
                                .font(.body.weight(.semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Hide")
                    }
                    Spacer()
                    if meeting.isRecording {
                        Button { typing = true } label: {
                            Label(meeting.typed.isEmpty ? "Notes" : "Your notes", systemImage: "pencil.line")
                        }
                        .font(.subheadline.weight(.medium))
                        .buttonStyle(.glass)
                        .accessibilityHint("Type what matters; the recap is built on it")
                        Button("Cancel") { confirmCancel = true }
                            .font(.subheadline.weight(.medium))
                            .buttonStyle(.glass)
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
        .background { Backdrop(paused: meeting.paused, recording: meeting.isRecording || meeting.starting) }
        .sheet(isPresented: $typing) { TypedNotes(meeting: meeting) }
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
                    let elapsed = t.date.timeIntervalSince(started)
                    VStack(spacing: 2) {
                        Text(clock(elapsed))
                            .font(.system(size: 54, weight: .thin, design: .rounded))
                            .monospacedDigit()
                        // Like the Mac's pill: a word to the others, while the recording is new.
                        Text("Let the others in the room know")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .opacity(elapsed < 15 ? 1 : 0)
                            .animation(.easeOut(duration: 0.6), value: elapsed < 15)
                            .accessibilityHidden(elapsed >= 15)
                    }
                }
                .padding(.top, 10)
            }
            Waveform(meeting: meeting)
                .frame(height: 56)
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
            Label("Keep Lapis open for a minute or two. The note opens here when it's ready, and it's on your Mac too.",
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

/// A soft red light from the top while it records (orange while paused), so the screen isn't a black page.
/// Still: nothing moves.
private struct Backdrop: View {
    let paused: Bool
    let recording: Bool

    var body: some View {
        let tint: Color = paused ? .orange : .red
        ZStack {
            Color(.systemBackground)
            if recording {
                RadialGradient(colors: [tint.opacity(0.32), tint.opacity(0.08), .clear],
                               center: .init(x: 0.5, y: -0.05), startRadius: 0, endRadius: 520)
                LinearGradient(colors: [.clear, tint.opacity(0.10)], startPoint: .center, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: paused)
    }
}

/// The room's loudness over the last few seconds, a bar every 50 ms, sliding left as it's heard, like
/// Voice Memos. The mic hands over sound about ten times a second; drawn a fifth of a second behind, the bars
/// can glide in between instead of jumping. Reads the mic straight on each frame, and only while recording.
private struct Waveform: View {
    let meeting: PhoneMeeting
    private static let bars = 80
    private static let delay = 4.0  // in bars

    var body: some View {
        Group {
            if let recorder = meeting.recorder {
                TimelineView(.animation(paused: meeting.paused)) { t in
                    let now = t.date.timeIntervalSinceReferenceDate
                    let m = recorder.meter(last: Self.bars + 8)
                    let head = min(Double(m.total), Double(m.total) + (now - m.wall) * PhoneRecorder.meterRate - Self.delay)
                    canvas(m.levels, total: m.total, head: head, quiet: meeting.paused)
                }
            } else {
                canvas(meeting.levels, total: meeting.levels.count, head: Double(meeting.levels.count), quiet: false)
            }
        }
        .padding(.horizontal, 24)
        .accessibilityHidden(true)
    }

    /// `levels` are the newest slices, the last of them slice number `total - 1`; `head` is the one at the right edge.
    private func canvas(_ levels: [Float], total: Int, head: Double, quiet: Bool) -> some View {
        Canvas { ctx, size in
            let step = size.width / CGFloat(Self.bars)
            let bar = max(2, step * 0.55)
            let first = total - levels.count
            for (i, l) in levels.enumerated() {
                let back = head - Double(first + i)  // how many bars from the right edge
                guard back >= 0, back <= Double(Self.bars) else { continue }
                let x = size.width - CGFloat(back) * step - bar
                let h = max(bar, size.height * CGFloat(min(1, l * 1.1)))
                let rect = CGRect(x: x, y: (size.height - h) / 2, width: bar, height: h)
                let fade = 1 - back / Double(Self.bars)
                ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 2),
                         with: .color((quiet ? Color.orange : .red).opacity(quiet ? 0.5 : 0.15 + 0.85 * fade)))
            }
        }
    }
}

/// What's been said, as captions: the newest at the bottom, the ones before it scrolling up and fading.
/// Word by word when the phone has Apple's speech model for the language; otherwise the lines the pieces
/// bring every ten seconds or so, shown one at a time.
private struct Captions: View {
    let meeting: PhoneMeeting
    @State private var shown = 0

    var body: some View {
        let captions = meeting.captions
        // The live words once they come; until then (or without the speech model) the pieces' lines.
        let words = captions.on && !captions.blocks.isEmpty
        let hidden = max(0, min(meeting.recent.count, meeting.heard - shown))
        let lines = words ? [] : Array(meeting.recent.dropLast(hidden))
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if words {
                    LiveBlocks(captions.blocks)
                } else if lines.isEmpty {
                    Text(meeting.heard == 0 ? "What's said shows up here as it's said. You can lock the phone: it keeps listening." : "")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        let newest = i == lines.count - 1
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
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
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

/// Notes typed while the meeting records: what mattered to you. The recap is built on them and they're kept
/// under it, as "Your notes".
private struct TypedNotes: View {
    @Bindable var meeting: PhoneMeeting
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ZStack(alignment: .topLeading) {
                if meeting.typed.isEmpty {
                    Text("Type what matters, a few words each. The recap fills in the rest from what was said.")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5).padding(.top, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $meeting.typed)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .accessibilityLabel("Your notes")
            }
            .padding(.horizontal, 16)
            .navigationTitle("Your notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }
}
