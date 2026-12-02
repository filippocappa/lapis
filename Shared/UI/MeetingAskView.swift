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
    /// How tall the answer is, so the window grows with it up to a point and then scrolls.
    @State private var answerHeight: CGFloat = 0

    private var busy: Bool { job != nil }

    /// The last answer for each meeting (and for all of them, under ""), so clicking a time and coming back
    /// doesn't lose it.
    @MainActor private static var last: [String: (question: String, answer: MeetingAsk.Answer)] = [:]
    private var key: String { meeting?.url.path ?? "" }

    /// Ask's own mark: the app's accent is graphite, and this is the one place with AI in it.
    static let sparkle = LinearGradient(colors: [.purple, .blue],
                                        startPoint: .topLeading, endPoint: .bottomTrailing)

    private var examples: [String] {
        meeting == nil
            ? ["What did we decide about pricing?", "What did I say I'd do this week?", "When did we last talk about hiring?"]
            : ["What was decided?", "What do I have to do?", "What did they say about money?"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(Self.sparkle)
                TextField(meeting == nil ? "Ask about your meetings" : "Ask about this meeting", text: $question)
                    .textFieldStyle(.plain)
                    .font(.title2)
                    .focused($focused)
                    .onSubmit(ask)
                if busy {
                    ProgressView().controlSize(.small)
                } else if !question.isEmpty {
                    Button(action: ask) {
                        Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(Self.sparkle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .help("Ask (Return)")
                }
                Button { job?.cancel(); dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
            }
            .padding(.horizontal, 18).padding(.vertical, 16)

            if busy || error != nil || answer != nil {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if busy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(meeting == nil ? "Reading your meetings…" : "Reading this meeting…")
                            }
                            .foregroundStyle(.secondary)
                        } else if let error {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        } else if let answer {
                            Text(styled(answer))
                                .tint(.blue)
                                .textSelection(.enabled)
                                .lineSpacing(4)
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
                                        #if os(macOS)
                                        .buttonStyle(.link)
                                        #endif
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { answerHeight = $0 }
                }
                .frame(height: min(max(answerHeight, 56), 460))
                .scrollBounceBehavior(.basedOnSize)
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
            } else {
                // Nothing asked yet: a few questions to start from.
                VStack(alignment: .leading, spacing: 10) {
                    FlowLayout(spacing: 8) {
                        ForEach(examples, id: \.self) { q in
                            Button { question = q; ask() } label: {
                                Text(q).font(.callout)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(.fill.tertiary, in: .capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text(meeting == nil
                         ? "Claude reads your notes and transcripts to answer, and links to where it found it. They're sent to Anthropic for this."
                         : "Claude reads this meeting to answer, and gives the minute each thing was said: tap one to see it. It's sent to Anthropic for this.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 18).padding(.bottom, 16)
            }
        }
        #if os(macOS)
        .frame(width: 640)
        #else
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        .onAppear {
            focused = true
            if let l = Self.last[key] { asked = l.question; question = l.question; answer = l.answer }
            #if DEBUG
            // -demoAskQuestion "…": asks it as soon as the window opens, for checking the answer's look.
            if let q = UserDefaults.standard.string(forKey: "demoAskQuestion") { question = q; ask() }
            #endif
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
