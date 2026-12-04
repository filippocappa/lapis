import SwiftUI

/// The ways to start notes, dropped under the Take Notes button.
struct TakeNotesPanel: View {
    let call: () -> Void
    let inPerson: () -> Void
    let recording: () -> Void
    let bot: () -> Void

    var body: some View {
        DropPanel(width: 290) {
            DropRow(symbol: "video.fill", tint: Color(nsColor: .systemBlue), title: "Call on This Mac",
                    detail: "Zoom, Meet, Teams: both sides.", action: call)
            DropRow(symbol: "person.2.fill", tint: Color(nsColor: .systemGreen), title: "In Person",
                    detail: "Everyone in the room, through the mic.", action: inPerson)
            DropRow(symbol: "person.badge.clock.fill", tint: Color(nsColor: .systemPurple), title: "Send the Bot…",
                    detail: "Joins a Meet call for you.", action: bot)
            DropDivider()
            DropRow(symbol: "waveform", tint: Color(nsColor: .systemOrange), title: "From a Recording…",
                    detail: "An audio or video file.", action: recording)
        }
    }
}

/// A call link for the bot: pasted, or already on the clipboard.
struct SendBotSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    /// A Meet link, or just its code ("abc-defg-hij").
    private var link: URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: #"^[a-z]{3}-[a-z]{4}-[a-z]{3}$"#, options: .regularExpression) != nil {
            return URL(string: "https://meet.google.com/\(t)")
        }
        let full = t.hasPrefix("http") ? t : "https://" + t
        guard let url = URL(string: full), MeetingBot.canJoin(url), url.path.count > 1 else { return nil }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Send the Bot").font(.title3.weight(.semibold))
            Text("It joins in its own Chrome window with the mic and camera off, and says in the chat that it's taking notes. The notes start once someone lets it in, and are written when the call ends.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("meet.google.com/abc-defg-hij", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(send)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Send", action: send).keyboardShortcut(.defaultAction).disabled(link == nil)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            // A Meet link just copied is almost always the one.
            if let s = NSPasteboard.general.string(forType: .string), s.contains("meet.google.com/") { text = s }
        }
    }

    private func send() {
        guard let link else { return }
        MeetingController.shared.sendBot(to: link)
        dismiss()
    }
}
