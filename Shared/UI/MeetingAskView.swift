import SwiftUI

/// Ask a question across every meeting, or about the one that's open. The answer links to where it came from.
struct MeetingAskView: View {
    /// Only this meeting; nil asks across all of them.
    var meeting: MeetingFile? = nil
    /// A time in the answer was clicked: show that moment of the meeting.
    var seek: (String) -> Void = { _ in }
    /// Closes it when it's shown over the page rather than as a sheet.
    var close: (() -> Void)? = nil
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
    /// The iPhone's bar has grown out of the round button it opened from.
    @State private var grown = false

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
    /// The iPhone: like Siri, a glowing bar at the bottom over the page, the answer in a card just above it.
    /// No sheet to slide up, so the keyboard comes up at once without a stutter. Tap outside to close.
    private var phoneBody: some View {
        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(.black.opacity(0.35))
                .ignoresSafeArea()
                .onTapGesture { finish() }
            AskGlow(thinking: busy)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 10) {
                if asked.isEmpty {
                    suggestions
                } else {
                    card
                }
                inputBar
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .environment(\.openURL, links)
        .onAppear {
            restore()
            if asked.isEmpty { focused = true }
            withAnimation(.spring(duration: 0.45, bounce: 0.2)) { grown = true }
        }
    }

    private func finish() {
        job?.cancel()
        focused = false
        if let close { close() } else { dismiss() }
    }

    /// Nothing asked yet: a few questions to start from, as chips over the page.
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(examples, id: \.self) { q in
                Button { question = q; ask() } label: {
                    Text(q)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// The question, the answer, and where it came from.
    private var card: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(asked)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button { finish() } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(.fill.tertiary, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                if busy {
                    Text(reading).foregroundStyle(.secondary)
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else if let answer {
                    answerText(answer)
                    if !answer.cited.isEmpty { sources(answer.cited) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { answerHeight = $0 }
        }
        .frame(height: min(max(answerHeight, 60), 440))
        .scrollBounceBehavior(.basedOnSize)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// The meetings the answer came from, as chips that open them.
    private func sources(_ cited: [MeetingFile]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(cited) { m in
                    Button { open(m) } label: { SourceChip(meeting: m) }
                        .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
        .padding(.top, 2)
    }

    /// Typed at the bottom, like Siri: the edge lit in its colours. Opens out of the round button: it starts that
    /// size in the corner and grows to the width of the screen.
    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.body.weight(.semibold))
                .foregroundStyle(Self.sparkle)
                .padding(.bottom, 15)
            if grown {
                TextField(meeting == nil ? "Ask your meetings" : "Ask about this meeting", text: $question, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(ask)
                    .padding(.vertical, 14)
                    .transition(.opacity)
                if !question.trimmingCharacters(in: .whitespaces).isEmpty, !busy {
                    Button(action: ask) {
                        Image(systemName: "arrow.up")
                            .font(.body.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Self.sparkle, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 9)
                    .accessibilityLabel("Ask")
                }
            }
        }
        .padding(.leading, grown ? 17 : 0).padding(.trailing, grown ? 9 : 0)
        .frame(minWidth: 54, maxWidth: grown ? .infinity : 54, minHeight: 54)
        .glassEffect(.regular, in: .rect(cornerRadius: 27))
        .overlay {
            RoundedRectangle(cornerRadius: 27).strokeBorder(Self.siri, lineWidth: 1.5).opacity(0.85)
        }
        .background {
            RoundedRectangle(cornerRadius: 27).fill(Self.siri).blur(radius: 12).opacity(0.3)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Siri's colours, round the edge.
    static let siri = AngularGradient(colors: [.orange, .pink, .purple, .blue, .cyan, .orange], center: .center)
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

#if os(iOS)
private struct SourceChip: View {
    let meeting: MeetingFile

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text")
            Text(meeting.title).lineLimit(1)
            Text(meeting.started.formatted(.dateTime.day().month(.abbreviated))).foregroundStyle(.secondary)
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.fill.tertiary, in: .capsule)
    }
}

/// The glow round the screen's edge while Ask is open, as Siri does. Still while you type; it turns slowly
/// only while the answer is being written, and stops with it.
struct AskGlow: View {
    let thinking: Bool
    @State private var turn = 0.0
    @State private var shown = false

    var body: some View {
        let colors: [Color] = [.orange, .pink, .purple, .blue, .cyan, .orange]
        ZStack {
            ContainerRelativeShape()
                .strokeBorder(AngularGradient(colors: colors, center: .center, angle: .degrees(turn)), lineWidth: 12)
                .blur(radius: 22)
            ContainerRelativeShape()
                .strokeBorder(AngularGradient(colors: colors, center: .center, angle: .degrees(turn)), lineWidth: 2)
                .blur(radius: 1.5)
                .opacity(0.6)
        }
        .opacity(shown ? (thinking ? 0.75 : 0.45) : 0)
        .drawingGroup()
        .onAppear { withAnimation(.easeOut(duration: 0.5)) { shown = true } }
        .task(id: thinking) {
            guard thinking else { return }
            // A turn every two seconds, for as long as it's thinking.
            while !Task.isCancelled {
                withAnimation(.linear(duration: 2)) { turn += 360 }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
#endif
