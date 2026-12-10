import SwiftUI

/// Ask a question across every meeting, or about the one that's open. The answer links to where it came from.
struct MeetingAskView: View {
    /// Only this meeting; nil asks across all of them.
    var meeting: MeetingFile? = nil
    /// A time in the answer was clicked: show that moment of the meeting.
    var seek: (String) -> Void = { _ in }
    /// Closes it when it's shown over the page rather than as a sheet.
    var close: (() -> Void)? = nil
    /// Where the Ask button that opened it is on screen (iPhone): the bar grows out of it and goes back into it.
    var from: CGRect? = nil
    /// A meeting to open, at a moment of it when one was cited.
    let open: (MeetingFile, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var asked = ""
    @State private var answer: MeetingAsk.Answer?
    @State private var error: String?
    @State private var job: Task<Void, Never>?
    @FocusState private var focused: Bool
    /// How tall the answer is, so the window grows with it up to a point and then scrolls.
    @State private var answerHeight: CGFloat = 0
    /// The iPhone's bar has grown out of the button it opened from.
    @State private var grown = false
    /// Where this view sits on screen, to put the button's twin over the button.
    @State private var origin: CGPoint?
    @Namespace private var morph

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
                            if !answer.cited.isEmpty { sourceList(answer).padding(.top, 4) }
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
    /// It opens out of the Ask button in the bar at the top: a twin of the button drops down and widens into
    /// the bar, and goes back up into it on closing.
    private var phoneBody: some View {
        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(.black.opacity(0.35))
                .ignoresSafeArea()
                .onTapGesture { finish() }
                .opacity(grown ? 1 : 0)
            AskGlow(thinking: busy)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .opacity(grown ? 1 : 0)
            VStack(spacing: 10) {
                if grown {
                    if asked.isEmpty {
                        suggestions
                    } else {
                        card
                    }
                    inputBar
                } else {
                    Color.clear.frame(height: 54)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            if !grown, let from, let origin {
                seed(from.size)
                    .position(x: from.midX - origin.x, y: from.midY - origin.y)
            }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        .environment(\.openURL, links)
        .task {
            restore()
            if from != nil {
                // A frame with the twin over the button first, then off it goes.
                try? await Task.sleep(for: .milliseconds(30))
                withAnimation(.spring(duration: 0.5, bounce: 0.18)) { grown = true }
            } else {
                grown = true
            }
            if asked.isEmpty { focused = true }
        }
    }

    /// The Ask button's twin, where the bar starts from and goes back to.
    private func seed(_ size: CGSize) -> some View {
        Image(systemName: "sparkles")
            .font(.body.weight(.semibold))
            .foregroundStyle(Self.sparkle)
            .frame(width: max(size.width, 44), height: max(size.height, 44))
            .matchedGeometryEffect(id: "bar", in: morph)
            .glassEffect(.regular, in: .rect(cornerRadius: 27))
            .overlay { RoundedRectangle(cornerRadius: 27).strokeBorder(Self.aura, lineWidth: 1).opacity(0.5) }
    }

    private func finish() {
        job?.cancel()
        focused = false
        #if os(iOS)
        if from != nil, grown {
            // Back up into the button, then gone.
            withAnimation(.spring(duration: 0.4, bounce: 0.1)) { grown = false } completion: {
                if let close { close() } else { dismiss() }
            }
            return
        }
        #endif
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
                    if !answer.cited.isEmpty { sourceList(answer) }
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

    /// Typed at the bottom, like Siri, the edge lit softly in Ask's colours.
    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.body.weight(.semibold))
                .foregroundStyle(Self.sparkle)
                .padding(.bottom, 15)
            TextField(meeting == nil ? "Ask your meetings" : "Ask about this meeting", text: $question, axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(ask)
                .padding(.vertical, 14)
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
        .padding(.leading, 17).padding(.trailing, 9)
        .frame(maxWidth: .infinity, minHeight: 54)
        .matchedGeometryEffect(id: "bar", in: morph)
        .glassEffect(.regular, in: .rect(cornerRadius: 27))
        .overlay {
            RoundedRectangle(cornerRadius: 27).strokeBorder(Self.aura, lineWidth: 1).opacity(0.5)
        }
        .background {
            RoundedRectangle(cornerRadius: 27).fill(Self.aura).blur(radius: 14).opacity(0.18)
        }
    }

    /// Ask's colours: a quiet indigo to blue, not the whole rainbow.
    static let aura = AngularGradient(colors: [.indigo, .purple, .blue, .indigo], center: .center)
    #endif

    private var reading: String { meeting == nil ? "Reading your meetings…" : "Reading this meeting…" }

    private var privacy: String {
        meeting == nil
            ? "Claude reads your notes and transcripts to answer, and links to where it found it. They're sent to Anthropic for this."
            : "Claude reads this meeting to answer, and gives the minute each thing was said: tap one to see it. It's sent to Anthropic for this."
    }

    private func answerText(_ answer: MeetingAsk.Answer) -> some View {
        Text(styled(answer))
            .tint(.accentColor)
            .textSelection(.enabled)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A mark in the answer shows its moment; a meeting's name opens it.
    private var links: OpenURLAction {
        OpenURLAction { url in
            let target = String(url.absoluteString.drop { $0 != ":" }.dropFirst())
            switch url.scheme {
            case "seek":
                seek(target)
            case "cite":
                guard let n = Int(target), let source = answer?.source(n) else { return .discarded }
                go(source)
            case "meeting":
                guard let answer, let i = Int(target), answer.meetings.indices.contains(i) else { return .discarded }
                open(answer.meetings[i], nil)
            default:
                return .systemAction
            }
            return .handled
        }
    }

    private func go(_ source: MeetingAsk.Source) {
        if meeting != nil, let time = source.time { seek(time) } else { open(source.meeting, source.time) }
    }

    /// Where the answer comes from: each numbered moment with the words said there, then the meetings it names
    /// as a whole. Each one opens the meeting at that moment.
    private func sourceList(_ answer: MeetingAsk.Answer) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach(answer.sources) { source in
                Button { go(source) } label: { SourceRow(source: source, inOne: meeting != nil) }
                    .buttonStyle(.plain)
            }
            ForEach(answer.named.filter { m in !answer.sources.contains { $0.meeting == m } }) { m in
                Button { open(m, nil) } label: {
                    SourceRow(source: MeetingAsk.Source(number: 0, meeting: m, time: nil, speaker: nil, quote: nil), inOne: false)
                }
                .buttonStyle(.plain)
            }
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

    /// Markdown links and bold, with list dashes shown as bullets, and each cited moment a small raised number.
    private func styled(_ answer: MeetingAsk.Answer) -> AttributedString {
        let text = answer.shown.components(separatedBy: "\n").map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") || t.hasPrefix("* ") ? "•  " + t.dropFirst(2) : line
        }.joined(separator: "\n")
        // An answer that still writes "(12:34)" about the open meeting: those times link too.
        let linked = meeting == nil ? text : Self.linkTimes(text)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var out = (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(linked)
        for run in out.runs where run.link?.scheme == "cite" {
            out[run.range].font = .caption.weight(.semibold)
            out[run.range].baselineOffset = 5
        }
        return out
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

/// One source under an answer: its number, the meeting and the moment, and the words said there.
private struct SourceRow: View {
    let source: MeetingAsk.Source
    /// Asked about one meeting: no need to name it.
    let inOne: Bool
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if source.number > 0 {
                    Text("\(source.number)").font(.caption.weight(.bold).monospacedDigit())
                } else {
                    Image(systemName: "doc.text").font(.caption)
                }
            }
            .foregroundStyle(Color.accentColor)
            .frame(minWidth: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(heading).font(.callout.weight(.medium)).lineLimit(1)
                if let quote = source.quote {
                    Text("“\(quote)”").font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(.fill.tertiary.opacity(hovering ? 1 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }

    private var heading: String {
        var parts: [String] = []
        if !inOne {
            parts.append(source.meeting.title)
            parts.append(source.meeting.started.formatted(.dateTime.day().month(.abbreviated)))
        }
        if let t = source.time { parts.append(t) }
        if let s = source.speaker { parts.append(s) }
        return parts.joined(separator: " · ")
    }
}

#if os(iOS)
/// The glow round the screen's edge while Ask is open, as Siri does. Still while you type; it turns slowly
/// only while the answer is being written, and stops with it.
struct AskGlow: View {
    let thinking: Bool
    @State private var turn = 0.0
    @State private var shown = false

    var body: some View {
        let colors: [Color] = [.indigo, .purple, .blue, .indigo]
        ZStack {
            ContainerRelativeShape()
                .strokeBorder(AngularGradient(colors: colors, center: .center, angle: .degrees(turn)), lineWidth: 12)
                .blur(radius: 22)
            ContainerRelativeShape()
                .strokeBorder(AngularGradient(colors: colors, center: .center, angle: .degrees(turn)), lineWidth: 2)
                .blur(radius: 1.5)
                .opacity(0.6)
        }
        .opacity(shown ? (thinking ? 0.6 : 0.32) : 0)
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
