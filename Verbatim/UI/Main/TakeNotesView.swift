import SwiftUI

/// The ways to start notes, dropped under the Take Notes button.
struct TakeNotesPanel: View {
    let call: () -> Void
    let inPerson: () -> Void
    let recording: () -> Void

    var body: some View {
        DropPanel(width: 290) {
            DropRow(symbol: "video.fill", tint: Color(nsColor: .systemBlue), title: "Call on This Mac",
                    detail: "Zoom, Meet, Teams: both sides.", action: call)
            DropRow(symbol: "person.2.fill", tint: Color(nsColor: .systemGreen), title: "In Person",
                    detail: "Everyone in the room, through the mic.", action: inPerson)
            DropDivider()
            DropRow(symbol: "waveform", tint: Color(nsColor: .systemOrange), title: "From a Recording…",
                    detail: "An audio or video file.", action: recording)
        }
    }
}
