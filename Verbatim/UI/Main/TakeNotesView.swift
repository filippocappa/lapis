import SwiftUI

/// The ways to start notes, each with what it does in a line: shown under the Take Notes button.
struct TakeNotesChoices: View {
    let call: () -> Void
    let inPerson: () -> Void
    let recording: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Take Notes")
                .font(.headline)
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 6)
            Choice(symbol: "video.fill", color: .systemBlue, title: "Call on This Mac",
                   detail: "Zoom, Meet, Teams… Hears you through the mic and the others through the Mac.",
                   action: call)
            Choice(symbol: "person.2.fill", color: .systemGreen, title: "In Person",
                   detail: "A meeting in the room. Leave the Mac on the table, it listens to everyone.",
                   action: inPerson)
            Divider().padding(.horizontal, 10).padding(.vertical, 4)
            Choice(symbol: "waveform", color: .systemOrange, title: "From a Recording…",
                   detail: "An audio or video file you already have. You can also drop it on this page.",
                   action: recording)
        }
        .padding(10)
        .frame(width: 340)
    }

    private struct Choice: View {
        let symbol: String
        let color: NSColor
        let title: String
        let detail: String
        let action: () -> Void
        @State private var hover = false

        var body: some View {
            Button(action: action) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color(nsColor: color).gradient, in: .rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body.weight(.medium))
                        Text(detail).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(hover ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
        }
    }
}
