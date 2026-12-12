import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct LapisLiveBundle: WidgetBundle {
    var body: some Widget {
        RecordingLiveActivity()
    }
}

/// The meeting being recorded: how long, and Stop.
struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingAttributes.self) { context in
            LockScreen(context: context)
                .activityBackgroundTint(Color(red: 0.16, green: 0.02, blue: 0.04).opacity(0.82))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(context.attributes.title).lineLimit(1)
                    } icon: {
                        Image(systemName: "waveform").foregroundStyle(.red)
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Clock(context: context)
                        .font(.title3.weight(.semibold))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Said(context: context)
                        Bottom(context: context)
                    }
                    .padding(.top, 6)
                }
            } compactLeading: {
                Image(systemName: context.state.writing == nil ? "waveform" : "doc.text")
                    .foregroundStyle(context.state.paused ? .orange : .red)
            } compactTrailing: {
                Clock(context: context)
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(.red)
            }
            .keylineTint(.red)
        }
    }
}

/// Minutes and seconds since it started, counted by the system: nothing runs in the app for it.
private struct Clock: View {
    let context: ActivityViewContext<RecordingAttributes>

    var body: some View {
        if context.state.writing != nil {
            Image(systemName: "ellipsis")
        } else {
            Text(timerInterval: context.attributes.started...Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(context.state.paused ? .orange : .red)
        }
    }
}

/// The newest thing said, while recording, when the phone follows the words live.
private struct Said: View {
    let context: ActivityViewContext<RecordingAttributes>

    var body: some View {
        if context.state.writing == nil, let line = context.state.line {
            Text("“\(line)”")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
        }
    }
}

/// Stop, or what's being done once it's stopped.
private struct Bottom: View {
    let context: ActivityViewContext<RecordingAttributes>

    var body: some View {
        if let step = context.state.writing {
            Label(step, systemImage: "doc.text")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Stale: the app hasn't said it's listening for ten minutes. Most likely it was closed, but a phone that
            // holds back updates can do it too (12 Dec 2026, "Stopped" on a meeting that went on fine), so it
            // asks to look rather than saying it stopped. Stop stays: it does nothing if the app isn't recording.
            let unsure = context.isStale
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(context.state.paused || unsure ? .orange : .red).frame(width: 7, height: 7)
                    Text(unsure ? "Open Lapis to check" : context.state.paused ? "Paused for the call" : "Listening to the room")
                }
                .font(.subheadline)
                .foregroundStyle(context.state.paused || unsure ? .orange : .secondary)
                Spacer()
                Button(intent: StopRecordingIntent()) {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .tint(.red)
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct LockScreen: View {
    let context: ActivityViewContext<RecordingAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(context.attributes.title).lineLimit(1)
                } icon: {
                    Image(systemName: "waveform").foregroundStyle(.red)
                }
                .font(.headline)
                Spacer()
                Clock(context: context)
                    .font(.title2.weight(.semibold))
                    .frame(maxWidth: 90, alignment: .trailing)
            }
            Said(context: context)
            Bottom(context: context)
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}
