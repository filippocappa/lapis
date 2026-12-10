import SwiftUI

/// The follow-up email for a meeting, written from its recap, to read and change before it goes to Mail.
/// Says who it's for and where they came from, so it's never a mystery.
struct FollowUpView: View {
    let meeting: MeetingFile
    @Environment(\.dismiss) private var dismiss
    @State private var to = ""
    @State private var subject = ""
    @State private var text = ""
    @State private var event: String?
    @State private var writing = true
    @State private var error: String?
    @State private var copied = false

    /// The drafts already written, so closing and opening again doesn't write a new one.
    @MainActor private static var drafts: [URL: (subject: String, body: String)] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "envelope.fill")
                    .font(.title3).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color(nsColor: .systemBlue).gradient, in: .rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow-up Email").font(.headline)
                    Text("Written from the recap of “\(meeting.title)”. Read it, change what you like, then send it from Mail.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow(alignment: .firstTextBaseline) {
                    Text("To").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Who to send it to", text: $to).textFieldStyle(.roundedBorder)
                        Text(whereFrom).font(.caption).foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                GridRow(alignment: .firstTextBaseline) {
                    Text("Subject").foregroundStyle(.secondary)
                    TextField("", text: $subject).textFieldStyle(.roundedBorder).disabled(writing)
                }
            }
            .padding(.horizontal, 20).padding(.top, 16)

            ZStack {
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(.background, in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                    .disabled(writing)
                    .opacity(writing || error != nil ? 0 : 1)
                if writing {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Writing it from the recap…").foregroundStyle(.secondary)
                    }
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            .frame(minHeight: 260)
            .padding(20)

            Divider()

            HStack {
                Button("Write Again") { Self.drafts[meeting.url] = nil; write() }
                    .disabled(writing)
                    .help("Write a new version from the recap")
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    Paster.copy("Subject: \(subject)\n\n\(text)")
                    withAnimation { copied = true }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(writing || text.isEmpty)
                Button {
                    do {
                        try MeetingFollowUp.open(to: addresses, subject: subject, body: text)
                        dismiss()
                    } catch {
                        MeetingImport.shared.lastError = error.localizedDescription
                        dismiss()
                    }
                } label: {
                    Label("Open in Mail", systemImage: "paperplane")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(writing || text.isEmpty)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 600)
        .onAppear {
            let r = MeetingFollowUp.recipients(meeting)
            event = r.event
            to = r.emails.joined(separator: ", ")
            write()
        }
    }

    private var addresses: [String] {
        to.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("@") }
    }

    /// Where the addresses came from, or why there are none.
    private var whereFrom: String {
        if !MeetingCalendar.allowed || !Prefs.meetingCalendar {
            return "Turn on Calendar in Settings › Meetings and the people invited are filled in here."
        }
        guard let event else { return "No event in Calendar at this time: type the addresses." }
        let name = event.isEmpty ? "the Calendar event" : "“\(event)” in Calendar"
        return addresses.isEmpty && to.isEmpty
            ? "Nobody's address is in \(name): type them here."
            : "The people invited to \(name)."
    }

    private func write() {
        if let d = Self.drafts[meeting.url] {
            subject = d.subject; text = d.body; writing = false
            return
        }
        writing = true
        error = nil
        Task {
            do {
                let d = try await MeetingFollowUp.draft(meeting)
                Self.drafts[meeting.url] = d
                subject = d.subject
                text = d.body
            } catch {
                self.error = error.localizedDescription
            }
            writing = false
        }
    }
}
