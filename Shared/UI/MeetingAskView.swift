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
        #if os(macOS)
        macBody
        #else
        phoneBody
        #endif
    }

    #if os(macOS)
    /// The Mac: a Spotlight-like bar, the answer growing under it.
    private var macBody: some View {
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
                                Text(reading)
                            }
                            .foregroundStyle(.secondary)
                        } else if let error {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        } else if let answer {
                            answerText(answer)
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
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { answerHeight = $0 }
                }
                .frame(height: min(max(answerHeight, 56), 460))
                .scrollBounceBehavior(.basedOnSize)
                .environment(\.openURL, links)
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
                    Text(privacy).font(.caption).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 18).padding(.bottom, 16)
            }
        }
        .frame(width: 640)
        .onAppear {
            focused = true
            restore()
        }
    }
    #else
    /// The iPhone: a page of its own, the question typed at the bottom like a message, the answer and where it
    /// came from as cards. The keyboard waits for a tap, so the page slides up without a stutter.
    private var phoneBody: some View {
        NavigationStack {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if asked.isEmpty {
                            welcome
                        } else {
                            Text(asked)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(Self.sparkle, in: .rect(cornerRadius: 18))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.leading, 48)
                            reply
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8).padding(.bottom, 24)
                    .id("top")
                }
                .scrollDismissesKeyboard(.interactively)
                .environment(\.openURL, links)
                .onChange(of: asked) { withAnimation { scroller.scrollTo("top", anchor: .top) } }
            }
            .safeAreaInset(edge: .bottom) { inputBar }
            .navigationTitle(meeting == nil ? "Ask" : "Ask this meeting")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { job?.cancel(); dismiss() }
                }
                if !asked.isEmpty, !busy {
                    ToolbarItem(placement: .primaryAction) {
                        Button("New question", systemImage: "square.and.pencil") {
                            withAnimation(.snappy) { asked = ""; question = ""; answer = nil; error = nil }
                            Self.last[key] = nil
                            focused = true
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear(perform: restore)
    }

    /// Nothing asked yet: what this is, and questions to start from.
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Self.sparkle, in: .rect(cornerRadius: 16))
                    .padding(.bottom, 4)
                Text(meeting == nil ? "Ask your meetings" : "Ask about \(meeting!.title)")
                    .font(.title.bold())
                Text(meeting == nil
                     ? "Anything that was said, decided or promised, in any of them. The answer says which meeting it came from."
                     : "Anything that was said, decided or promised. The answer gives the minute: tap it to hear that moment.")
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 12)
            VStack(alignment: .leading, spacing: 0) {
                Text("Try").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                ForEach(examples, id: \.self) { q in
                    Button { question = q; ask() } label: {
                        HStack(spacing: 12) {
                            Text(q).foregroundStyle(.primary).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 13)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if q != examples.last { Divider().padding(.leading, 16) }
                }
            }
            .background(.fill.quinary, in: .rect(cornerRadius: 18))
            Label(privacy, systemImage: "lock")
                .font(.footnote).foregroundStyle(.tertiary)
        }
    }

    /// The answer, or what's happening while it's written.
    @ViewBuilder private var reply: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Answer", systemImage: "sparkles")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Self.sparkle)
            if busy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(reading).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if let answer {
                answerText(answer)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.fill.quinary, in: .rect(cornerRadius: 20))
        .padding(.trailing, 24)

        if let answer, !busy, !answer.cited.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(answer.cited.count == 1 ? "Source" : "Sources")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 4)
                ForEach(answer.cited) { m in
                    Button { open(m) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(width: 34, height: 34)
                                .background(.fill.tertiary, in: .rect(cornerRadius: 9))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.title).font(.callout.weight(.medium)).lineLimit(1)
                                Text(m.started.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(10)
                        .background(.fill.quinary, in: .rect(cornerRadius: 14))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Typed at the bottom, like a message.
    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(meeting == nil ? "Ask about your meetings" : "Ask about this meeting", text: $question, axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(ask)
                .padding(.leading, 16).padding(.vertical, 11)
            Button(action: ask) {
                Image(systemName: busy ? "ellipsis" : "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(question.trimmingCharacters(in: .whitespaces).isEmpty || busy
                                ? AnyShapeStyle(Color.secondary.opacity(0.4)) : AnyShapeStyle(Self.sparkle), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            .padding(5)
            .accessibilityLabel("Ask")
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }
    #endif

    private var reading: String { meeting == nil ? "Reading your meetings…" : "Reading this meeting…" }

    private var privacy: String {
        meeting == nil
            ? "Claude reads your notes and transcripts to answer, and links to where it found it. They're sent to Anthropic for this."
            : "Claude reads this meeting to answer, and gives the minute each thing was said: tap one to see it. It's sent to Anthropic for this."
    }

    private func answerText(_ answer: MeetingAsk.Answer) -> some View {
        Text(styled(answer))
            .tint(.blue)
            .textSelection(.enabled)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A time in the answer shows that moment; a meeting's name opens it.
    private var links: OpenURLAction {
        OpenURLAction { url in
            if url.scheme == "seek" {
                seek(String(url.absoluteString.dropFirst("seek:".count)))
                return .handled
            }
            guard url.scheme == "meeting", let answer, let i = Int(url.absoluteString.dropFirst("meeting:".count)),
                  answer.meetings.indices.contains(i) else { return .systemAction }
            open(answer.meetings[i])
            return .handled
        }
    }

    private func restore() {
        if let l = Self.last[key] {
            asked = l.question
            answer = l.answer
            #if os(macOS)
            question = l.question
            #endif
        }
        #if DEBUG
        // -demoAskQuestion "…": asks it as soon as the window opens, for checking the answer's look.
        if let q = UserDefaults.standard.string(forKey: "demoAskQuestion") { question = q; ask() }
        #endif
    }

    private func ask() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        withAnimation(.snappy) { asked = q }
        #if os(iOS)
        question = ""
        focused = false
        #endif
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
