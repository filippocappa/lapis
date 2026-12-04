import AppKit
import SwiftUI

/// The assistant's answer (⌥⌥ and a question) or a brief ("brief me"), dropping down out of the notch like a
/// black island; on a screen without a notch it hangs from the menu bar. It takes the keyboard without bringing
/// Verbatim forward, so Esc closes it, and it goes away when you click anywhere else.
final class AnswerPanel: NSPanel {
    static let width: CGFloat = 460
    /// Room at the sides for the island's top corners, which flare out into the menu bar.
    static let flare: CGFloat = 8
    /// Kept while it shows: the view is its.
    private var host: NSViewController?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        // Above the menu bar, so it can grow out of the notch.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Allowed to cover the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }

    func show(question: String, answer: String) {
        present(AnswerView(question: question, answer: answer) { [weak self] in self?.orderOut(nil) }, tallest: 380)
    }

    func show(brief: MeetingBrief.Card) {
        present(BriefView(card: brief) { [weak self] in self?.orderOut(nil) }, tallest: 460)
    }

    private func present(_ view: some View, tallest: CGFloat) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        // The notch's height, or the menu bar's on a screen without one.
        let top = screen.safeAreaInsets.top > 0 ? screen.safeAreaInsets.top : max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
        let host = NSHostingController(rootView: view.environment(\.islandTop, top))
        host.sizingOptions = []
        // Asked of the view itself: a hosting view's fittingSize can come back 0 tall before it's in a window.
        let outer = Self.width + 2 * Self.flare
        let fit = host.sizeThatFits(in: CGSize(width: outer, height: 10_000))
        let size = NSSize(width: outer, height: min(max(fit.height, top + 60), tallest + top))
        host.view.frame = NSRect(origin: .zero, size: size)
        contentViewController = nil
        contentView = host.view
        self.host = host
        setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                        width: size.width, height: size.height), display: true)
        makeKeyAndOrderFront(nil)
    }
}

extension EnvironmentValues {
    /// How tall the notch (or the menu bar) is where the island hangs.
    @Entry var islandTop: CGFloat = 32
}

/// The panel's top row: a symbol in a coloured circle, a title and a line under it, Copy and close.
private struct PanelHeader: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String?
    let copy: String
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(tint.gradient, in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            RoundIcon(symbol: copied ? "checkmark" : "doc.on.doc", help: copied ? "Copied" : "Copy") {
                Paster.copy(copy)
                copied = true
            }
            RoundIcon(symbol: "xmark", help: "Close (Esc)", action: close)
                .keyboardShortcut(.cancelAction)
        }
    }
}

private struct RoundIcon: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(hover ? .primary : .secondary)
                .frame(width: 22, height: 22)
                .background(.white.opacity(hover ? 0.16 : 0.08), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The island: black like the notch it comes out of, flaring into the menu bar at the top, and dropping down
/// from it when it appears.
private struct PanelIsland: ViewModifier {
    @Environment(\.islandTop) private var top
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .padding(.top, top)
            .frame(width: AnswerPanel.width)
            .background(NotchShape(bottomRadius: 22, topRadius: AnswerPanel.flare).fill(.black))
            .padding(.horizontal, AnswerPanel.flare)
            .scaleEffect(x: shown ? 1 : 0.35, y: shown ? 1 : 0.1, anchor: .top)
            .opacity(shown ? 1 : 0)
            .frame(maxHeight: .infinity, alignment: .top)
            .environment(\.colorScheme, .dark)
            .onAppear { withAnimation(.spring(duration: 0.4, bounce: 0.2)) { shown = true } }
    }
}

private struct AnswerView: View {
    let question: String
    let answer: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(symbol: "sparkles", tint: .purple, title: question, subtitle: nil, copy: answer, close: close)
            ScrollView {
                Text(styled)
                    .font(.callout)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(PanelIsland())
    }

    /// Bold and links, with list dashes shown as bullets.
    private var styled: AttributedString {
        let text = answer.components(separatedBy: "\n").map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") || t.hasPrefix("* ") ? "•  " + t.dropFirst(2) : line
        }.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// "Brief me": the events coming up, each with what was said last time, then what's still open.
private struct BriefView: View {
    let card: MeetingBrief.Card
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(symbol: "calendar", tint: .red, title: card.title, subtitle: card.subtitle, copy: card.text, close: close)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let note = card.note {
                        Text(note)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !card.events.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(card.events) { EventRow(event: $0) }
                        }
                    }
                    if !card.open.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(card.openHeading.uppercased())
                                .font(.caption.weight(.semibold))
                                .tracking(0.6)
                                .foregroundStyle(.secondary)
                            ForEach(card.open) { OpenRow(item: $0) }
                        }
                        .padding(.top, card.events.isEmpty ? 0 : 2)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(PanelIsland())
    }
}

private struct EventRow: View {
    let event: MeetingBrief.Card.Event

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                if let day = event.day {
                    Text(day)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
                // An all-day event says so here, with no end: smaller, over two lines if it needs them.
                Text(event.start)
                    .font(event.end.isEmpty ? .caption.weight(.semibold) : .callout.weight(.semibold).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                Text(event.end)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 42, alignment: .trailing)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(.red.opacity(0.8))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .font(.callout.weight(.semibold))
                if let detail = event.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let last = event.last {
                    Text(last)
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.top, 4)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(9)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 11))
    }
}

private struct OpenRow: View {
    let item: MeetingBrief.Card.Item

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Group {
                if let who = item.who {
                    Text("\(Text(who).fontWeight(.semibold))  \(item.what)")
                } else {
                    Text(item.what)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.from)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}
