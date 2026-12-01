import SwiftUI

/// Ask a question across every meeting, or about the one that's open. The answer links to where it came from.
struct MeetingAskView: View {
    /// Only this meeting; nil asks across all of them.
    var meeting: MeetingFile? = nil
    /// A time in the answer was clicked: show that moment of the meeting.
    var seek: (String) -> Void = { _ in }
    let open: (MeetingFile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var asked = ""
    @State private var answer: MeetingAsk.Answer?
    @State private var error: String?
    @State private var job: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var busy: Bool { job != nil }

    /// The last answer for each meeting (and for all of them, under ""), so clicking a time and coming back
    /// doesn't lose it.
    @MainActor private static var last: [String: (question: String, answer: MeetingAsk.Answer)] = [:]
    private var key: String { meeting?.url.path ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "text.magnifyingglass").foregroundStyle(.secondary)
                TextField(meeting == nil ? "Ask about your meetings, like “what did we decide about pricing?”"
                                          : "Ask about this meeting, like “what did they say about investors?”", text: $question)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit(ask)
                if busy { ProgressView().controlSize(.small) }
            }
            .padding(16)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if busy {
                        Text(meeting == nil ? "Reading your meetings…" : "Reading this meeting…").foregroundStyle(.secondary)
                    } else if let error {
                        Text(error).foregroundStyle(.secondary)
                    } else if let answer {
                        Text(asked).font(.headline)
                        Text(styled(answer))
                            .tint(Color(nsColor: .linkColor))
                            .textSelection(.enabled)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                        if !answer.cited.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("From").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                ForEach(answer.cited) { m in
                                    Button { open(m) } label: {
                                        HStack(spacing: 6) {
                                            Text(m.title)
                                            Text(m.started.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                                        }
                                    }
                                    .buttonStyle(.link)
                                }
                            }
                            .padding(.top, 6)
                        }
                    } else {
                        Text(meeting == nil
                             ? "Claude reads your meeting notes and transcripts to answer, and links to where it found it. They're sent to Anthropic for this."
                             : "Claude reads this meeting's notes and transcript to answer, with the time each thing was said. They're sent to Anthropic for this.")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .frame(minHeight: 160, maxHeight: 460)
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "seek" {
                    seek(String(url.absoluteString.dropFirst("seek:".count)))
                    return .handled
                }
                guard url.scheme == "meeting", let answer, let i = Int(url.absoluteString.dropFirst("meeting:".count)),
                      answer.meetings.indices.contains(i) else { return .systemAction }
                open(answer.meetings[i])
                return .handled
            })

            Divider()
            HStack {
                Spacer()
                Button("Close") { job?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Ask", action: ask)
                    .keyboardShortcut(.defaultAction)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            .padding(12)
        }
        .frame(width: 600)
        .onAppear {
            focused = true
            if let l = Self.last[key] { asked = l.question; question = l.question; answer = l.answer }
        }
    }

    private func ask() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        asked = q
        error = nil
        answer = nil
        job = Task {
            do {
                let a = try await MeetingAsk.answer(q, in: meeting.map { [$0] } ?? MeetingFile.all())
                answer = a
                Self.last[key] = (q, a)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            job = nil
        }
    }

    /// Markdown links and bold, with list dashes shown as bullets.
    private func styled(_ answer: MeetingAsk.Answer) -> AttributedString {
        let text = answer.text.components(separatedBy: "\n").map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") || t.hasPrefix("* ") ? "•  " + t.dropFirst(2) : line
        }.joined(separator: "\n")
        let linked = meeting == nil ? text : Self.linkTimes(text)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(linked)
    }

    /// "(12:34)" and "(8:17, 58:24)" → each time a link to that moment of the meeting.
    static func linkTimes(_ text: String) -> String {
        let time = "\\d{1,2}:\\d{2}(?::\\d{2})?"
        guard let group = try? NSRegularExpression(pattern: "\\((\(time)(?:\\s*[,;–-]\\s*\(time))*)\\)"),
              let one = try? NSRegularExpression(pattern: time) else { return text }
        let ns = text as NSString
        var out = ""
        var at = 0
        for m in group.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let inside = ns.substring(with: m.range(at: 1))
            out += "(" + one.stringByReplacingMatches(in: inside, range: NSRange(location: 0, length: (inside as NSString).length),
                                                     withTemplate: "[$0](seek:$0)") + ")"
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }
}
