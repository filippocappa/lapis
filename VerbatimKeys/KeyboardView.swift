import SwiftUI
import UIKit

/// The Verbatim keyboard. It opens on the voice page: a wide capsule to talk, ⌫ and return under the thumbs, and
/// the last dictation word by word above, where a wrong word is fixed with a tap. The letters are one small
/// button away, for what's quicker to type.
struct KeyboardView: View {
    let model: KeyboardModel

    static let barHeight: CGFloat = 46

    var body: some View {
        Group {
            if model.typing && !model.talking {
                VStack(spacing: 0) {
                    TopBar(model: model)
                        .frame(height: Self.barHeight)
                    Keys(model: model)
                }
                .transition(.opacity)
            } else {
                VoicePage(model: model)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named(KeyboardModel.space))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.width = $0 }
        .overlay(alignment: .topLeading) { PopupView(model: model) }
        .animation(.easeOut(duration: 0.15), value: model.typing && !model.talking)
    }
}

// MARK: The voice page

private struct VoicePage: View {
    let model: KeyboardModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ZStack(alignment: .leading) { Color.clear; top }
                if !model.talking {
                    RoundButton(symbol: "keyboard", size: 36, label: "Show the letters") { model.showLetters() }
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 12)
            .padding(.top, 8)

            Spacer(minLength: 4)
            middle
                .frame(height: 60)
                .padding(.horizontal, 12)
                .background {
                    if model.fixing == nil { Glow(model: model) }
                }
            Spacer(minLength: 4)
            Status(model: model)
                .frame(height: 28)
                .padding(.bottom, 8)
        }
        .animation(.easeOut(duration: 0.15), value: model.talking)
        .animation(.easeOut(duration: 0.15), value: model.fixing)
    }

    /// The last dictation to fix, something written while the keyboard was away, or a line from the app.
    @ViewBuilder private var top: some View {
        if model.talking {
            EmptyView()
        } else if let pending = model.pending {
            BarChip(text: "“\(pending)”", symbol: "plus", label: "Insert: \(pending)", action: model.insertPending)
        } else if model.undoable != nil {
            LastDictation(model: model)
        } else if let hint {
            Text(hint)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.leading, 4)
        }
    }

    private var hint: String? {
        if !model.hasFullAccess { return "Tap to set up dictation" }
        return model.note
    }

    /// Talk; while talking, ✕ and ✓ either side of the voice; a word picked, what it could be instead.
    @ViewBuilder private var middle: some View {
        if model.talking {
            HStack(spacing: 10) {
                RoundButton(symbol: "xmark", size: 58, label: "Cancel", action: model.cancel)
                Capsule()
                    .fill(KeyColor.special)
                    .overlay(Capsule().strokeBorder(Look.coral.opacity(model.state == .listening ? 0.35 : 0), lineWidth: 1))
                    .overlay { Wave(levels: Array(model.levels.suffix(26)), live: model.state == .listening) }
                Button(action: model.mic) {
                    ZStack {
                        Circle().fill(Color.primary)
                        if model.state == .writing {
                            ProgressView().tint(Color(uiColor: .systemBackground))
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(Color(uiColor: .systemBackground))
                        }
                    }
                    .frame(width: 58, height: 58)
                    .contentShape(.circle)
                }
                .buttonStyle(KeyPress())
                .disabled(model.state == .writing)
                .accessibilityLabel(model.state == .writing ? "Writing" : "Done, put it in")
            }
        } else if let fix = model.fixing {
            Options(model: model, fix: fix)
        } else {
            HStack(spacing: 10) {
                DeleteKey(model: model, height: 58, radius: 29)
                    .frame(width: 58)
                talk
                ReturnKey(model: model, width: 58, height: 58, radius: 29, round: true)
            }
        }
    }

    private var talk: some View {
        Button(action: model.mic) {
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 19, weight: .semibold))
                    Text("Tap to talk")
                        .font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(Look.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Look.capsule, in: .capsule)
                .overlay(Capsule().strokeBorder(.white.opacity(0.5), lineWidth: 0.5).blendMode(.overlay))
                .shadow(color: Look.lilac.opacity(0.45), radius: 14, y: 2)
                .opacity(model.hasFullAccess ? 1 : 0.5)
                .contentShape(.capsule)
            }
            .buttonStyle(KeyPress())
            .accessibilityLabel("Dictate")
    }
}

/// Verbatim's colours on the keyboard: lilac while it waits, coral while it hears you.
private enum Look {
    static let lilac = Color(red: 0.66, green: 0.60, blue: 0.91)
    static let coral = Color(red: 0.95, green: 0.38, blue: 0.25)
    static let peach = Color(red: 1.0, green: 0.74, blue: 0.62)
    /// The talk capsule: pearl in the dark, ink in the light.
    static let capsule = LinearGradient(
        colors: [Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white : UIColor(red: 0.20, green: 0.17, blue: 0.33, alpha: 1) }),
                 Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.89, green: 0.86, blue: 0.98, alpha: 1) : UIColor(red: 0.13, green: 0.11, blue: 0.22, alpha: 1) })],
        startPoint: .top, endPoint: .bottom)
    static let ink = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.16, green: 0.13, blue: 0.31, alpha: 1) : .white })
}

/// A soft light behind the middle row: it breathes while the mic waits, and follows your voice while you talk.
private struct Glow: View {
    let model: KeyboardModel

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { t in
            let listening = model.state == .listening
            let breath = 0.5 + 0.5 * sin(t.date.timeIntervalSinceReferenceDate * 1.3)
            let level = CGFloat(min(1, (model.levels.last ?? 0) * 1.4))
            let color = listening ? Look.coral : Look.lilac
            Ellipse()
                .fill(RadialGradient(colors: [color.opacity(listening ? 0.55 : 0.35), color.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: 170))
                .frame(width: 340, height: 110)
                .scaleEffect(listening ? 1 + level * 0.35 : 0.94 + breath * 0.08)
                .opacity(model.state == .off || model.state == .writing ? 0.5 : 1)
                .blur(radius: 18)
                .animation(.easeOut(duration: 0.12), value: level)
        }
        .allowsHitTesting(false)
    }
}

/// The last dictation, word by word, newest on the right: tap a word to fix it; the arrow takes it all out.
private struct LastDictation: View {
    let model: KeyboardModel

    var body: some View {
        HStack(spacing: 4) {
            RoundButton(symbol: "arrow.uturn.backward", size: 30, label: "Undo dictation", action: model.undo)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(model.words) { w in
                        let on = model.fixing?.word == w.index
                        Button { model.pick(w.index) } label: {
                            Text(w.token)
                                .font(.system(size: 16))
                                .foregroundStyle(on ? .white : .primary)
                                .padding(.horizontal, 3.5)
                                .frame(height: 30)
                                .background(on ? Color.accentColor : .clear, in: .rect(cornerRadius: 8))
                                .contentShape(.rect)
                        }
                        .buttonStyle(KeyPress())
                        .disabled(w.length == 0)
                        .accessibilityLabel("Fix \(w.token)")
                    }
                }
                .padding(.horizontal, 4)
            }
            .defaultScrollAnchor(.trailing)
            // iOS 26 softens a scroll view's edges, and in a keyboard this short that blurs every word.
            .scrollEdgeEffectHidden()
            if model.canEdit {
                RoundButton(symbol: "wand.and.sparkles", size: 30, label: "Change it by voice", action: model.editByVoice)
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 2)
        .frame(height: 40)
        .background(KeyColor.card, in: .rect(cornerRadius: 14))
    }
}

/// The word picked: what it could be instead, or say it again.
private struct Options: View {
    let model: KeyboardModel
    let fix: KeyboardModel.Fix

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(fix.options.enumerated()), id: \.element) { i, option in
                        Button { model.replace(with: option) } label: {
                            Text(option)
                                .font(.system(size: 17, weight: i == 0 ? .semibold : .regular))
                                .foregroundStyle(i == 0 ? Color(uiColor: .systemBackground) : .primary)
                                .padding(.horizontal, 16)
                                .frame(height: 44)
                                .background(i == 0 ? Color.primary : KeyColor.special, in: .capsule)
                        }
                        .buttonStyle(KeyPress())
                    }
                    if fix.options.isEmpty {
                        Text("No other words: say it again")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .scrollEdgeEffectHidden()
            RoundButton(symbol: "mic.fill", size: 44, label: "Say the word again", action: model.sayAgain)
            RoundButton(symbol: "xmark", size: 44, label: "Done fixing", action: model.closeFix)
        }
    }
}

/// A short line between ⌫ and return: how long the mic stays ready, or how long you've been talking.
private struct Status: View {
    let model: KeyboardModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(text(context.date))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 16)
        }
    }

    private func text(_ now: Date) -> String {
        if model.fixing != nil { return model.redo ? "Say the word" : "Pick a word, or say it" }
        switch model.state {
        case .listening:
            let s = Int(now.timeIntervalSince(model.listenStart ?? now))
            if model.editing { return "Say what to change · \(clock(s))" }
            return model.redo ? "Say the word · \(clock(s))" : "Listening · \(clock(s))"
        case .writing: return model.editing ? "Changing it…" : "Writing…"
        case .ready:
            guard let until = model.warmUntil, until > now else { return "Mic ready" }
            return "Mic ready · \(clock(Int(until.timeIntervalSince(now))))"
        case .off: return model.hasFullAccess ? "Verbatim opens once to start the mic" : ""
        }
    }

    private func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
}

// MARK: The bar over the letters

/// What just happened on the left; back to the voice page and the mic on the right.
private struct TopBar: View {
    let model: KeyboardModel

    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) { Color.clear; leading }
            RoundButton(symbol: "keyboard.chevron.compact.down", size: 36, label: "Hide the letters") { model.hideLetters() }
            Button(action: model.mic) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .frame(width: 36, height: 36)
                    .background(Color.primary, in: .circle)
                    .opacity(model.hasFullAccess ? 1 : 0.45)
                    .contentShape(.circle)
            }
            .buttonStyle(KeyPress())
            .accessibilityLabel("Dictate")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
    }

    @ViewBuilder private var leading: some View {
        if let pending = model.pending {
            BarChip(text: "“\(pending)”", symbol: "plus", label: "Insert: \(pending)", action: model.insertPending)
        } else if model.undoable != nil {
            BarChip(text: "Undo dictation", symbol: "arrow.uturn.backward", label: "Undo dictation", action: model.undo)
        } else if let note = model.note {
            Text(note)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

private struct BarChip: View {
    let text: String
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(KeyColor.special, in: .capsule)
        }
        .buttonStyle(KeyPress())
        .accessibilityLabel(label)
    }
}

/// A grey circle with a symbol.
private struct RoundButton: View {
    let symbol: String
    let size: CGFloat
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: size, height: size)
                .background(KeyColor.special, in: .circle)
                .overlay(Circle().strokeBorder(KeyColor.edge, lineWidth: 0.5))
                .contentShape(.circle)
        }
        .buttonStyle(KeyPress())
        .accessibilityLabel(label)
    }
}

/// The loudness of the last couple of seconds, newest on the right; a row of dots when it's quiet.
private struct Wave: View {
    let levels: [Float]
    let live: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, l in
                Capsule()
                    .fill(live ? AnyShapeStyle(LinearGradient(colors: [Look.peach, Look.coral], startPoint: .top, endPoint: .bottom))
                               : AnyShapeStyle(Color.secondary))
                    .frame(width: 3, height: 3 + CGFloat(live ? min(1, l * 1.4) : 0) * 34)
            }
        }
        .frame(height: 40)
        .animation(.linear(duration: 0.1), value: levels)
    }
}

// MARK: Keys

private struct Keys: View {
    let model: KeyboardModel

    var body: some View {
        GeometryReader { g in
            let m = Metrics(width: g.size.width)
            VStack(spacing: m.rowGap) {
                switch model.page {
                case .letters: letters(m)
                case .numbers: symbols(m, KeyboardModel.numberRows, more: "#+=")
                case .symbols: symbols(m, KeyboardModel.symbolRows, more: "123")
                }
                bottomRow(m)
            }
            .padding(.horizontal, m.side)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder private func letters(_ m: Metrics) -> some View {
        let rows = KeyboardModel.letterRows
        HStack(spacing: m.gap) { ForEach(rows[0], id: \.self) { LetterKey(model: model, letter: $0, width: m.unit) } }
        HStack(spacing: m.gap) { ForEach(rows[1], id: \.self) { LetterKey(model: model, letter: $0, width: m.unit) } }
        HStack(spacing: 0) {
            ShiftKey(model: model).frame(width: m.wide)
            Spacer(minLength: 0)
            HStack(spacing: m.gap) {
                ForEach(rows[2], id: \.self) { LetterKey(model: model, letter: $0, width: m.unit) }
            }
            Spacer(minLength: 0)
            DeleteKey(model: model).frame(width: m.wide)
        }
    }

    @ViewBuilder private func symbols(_ m: Metrics, _ rows: [[String]], more: String) -> some View {
        HStack(spacing: m.gap) { ForEach(rows[0], id: \.self) { LetterKey(model: model, letter: $0, width: m.unit) } }
        HStack(spacing: m.gap) { ForEach(rows[1], id: \.self) { LetterKey(model: model, letter: $0, width: m.unit) } }
        HStack(spacing: 0) {
            TextKey(title: more, width: m.wide) { model.page = model.page == .numbers ? .symbols : .numbers }
            Spacer(minLength: 0)
            HStack(spacing: m.gap) {
                // Five wider keys, as on the system keyboard.
                ForEach(rows[2], id: \.self) { LetterKey(model: model, letter: $0, width: m.unit * 1.38) }
            }
            Spacer(minLength: 0)
            DeleteKey(model: model).frame(width: m.wide)
        }
    }

    private func bottomRow(_ m: Metrics) -> some View {
        HStack(spacing: m.gap) {
            TextKey(title: model.page == .letters ? "123" : "ABC", width: m.unit * 2 + m.gap) {
                model.page = model.page == .letters ? .numbers : .letters
            }
            if model.needsGlobe, let controller = model.controller {
                GlobeKey(controller: controller)
                    .frame(width: m.wide, height: Metrics.keyHeight)
                    .background(KeyColor.special, in: .rect(cornerRadius: Metrics.radius))
            }
            SpaceKey(model: model)
            ReturnKey(model: model, width: m.unit * 2.5 + m.gap * 2)
        }
    }
}

/// Key sizes from the keyboard's width, as the system keyboard lays out a ten-key row.
private struct Metrics {
    static let keyHeight: CGFloat = 43
    static let radius: CGFloat = 8.5
    let side: CGFloat = 3
    let gap: CGFloat = 6
    let rowGap: CGFloat = 11
    let unit: CGFloat
    /// Shift, delete, 123.
    var wide: CGFloat { unit * 1.3 + gap / 2 }

    init(width: CGFloat) {
        unit = (width - 2 * side - 9 * gap) / 10
    }
}

/// A letter, digit or symbol: shown bigger above your finger while pressed, typed when you let go. Held, a vowel
/// offers its accents (è, é, à…): slide to one and let go.
private struct LetterKey: View {
    let model: KeyboardModel
    let letter: String
    let width: CGFloat
    @State private var frame: CGRect = .zero
    @State private var held: Task<Void, Never>?

    var body: some View {
        Text(model.display(letter))
            .font(.system(size: 23))
            .frame(width: width, height: Metrics.keyHeight)
            .background(KeyColor.letter, in: .rect(cornerRadius: Metrics.radius))
            .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: 1)
            .opacity(model.trackpad ? 0.35 : 1)
            // Each key takes the touches up to half the gap around it, so a near miss still lands.
            .padding(.horizontal, 3)
            .padding(.vertical, 5.5)
            .contentShape(.rect)
            .padding(.horizontal, -3)
            .padding(.vertical, -5.5)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(KeyboardModel.space)) } action: { frame = $0 }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(KeyboardModel.space))
                    .onChanged { v in
                        if model.popup?.letter != letter {
                            model.click()
                            model.popup = .init(letter: letter, frame: frame)
                            let accents = KeyboardModel.accents[letter] ?? []
                            if !accents.isEmpty {
                                held = Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(0.4))
                                    guard !Task.isCancelled, model.popup?.letter == letter else { return }
                                    model.popup?.accents = accents
                                    model.click()
                                }
                            }
                        } else if let accents = model.popup?.accents, !accents.isEmpty {
                            model.popup?.selected = Popup.index(at: v.location.x, frame: frame, count: accents.count,
                                                                bounds: model.width)
                        }
                    }
                    .onEnded { _ in
                        held?.cancel()
                        let p = model.popup
                        model.popup = nil
                        if let accents = p?.accents, !accents.isEmpty {
                            model.type(accents[p?.selected ?? 0])
                        } else {
                            model.type(letter)
                        }
                    }
            )
            .accessibilityLabel(model.display(letter))
            .accessibilityAddTraits(.isKeyboardKey)
            .accessibilityAction { model.type(letter) }
    }
}

/// A grey key with a word on it (123, ABC, #+=).
private struct TextKey: View {
    let title: String
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17))
                .frame(width: width, height: Metrics.keyHeight)
                .background(KeyColor.special, in: .rect(cornerRadius: Metrics.radius))
                .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: 1)
        }
        .buttonStyle(KeyPress())
    }
}

/// Once for one capital, twice quickly for caps lock.
private struct ShiftKey: View {
    let model: KeyboardModel

    var body: some View {
        Button(action: model.tapShift) {
            Image(systemName: model.shift == .locked ? "capslock.fill" : model.shift == .once ? "shift.fill" : "shift")
                .font(.system(size: 18, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: Metrics.keyHeight)
                .background(model.shift == .off ? KeyColor.special : KeyColor.letter,
                            in: .rect(cornerRadius: Metrics.radius))
                .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: 1)
        }
        .buttonStyle(KeyPress())
        .accessibilityLabel(model.shift == .locked ? "Caps lock" : "Shift")
    }
}

/// Space. Held or slid, it moves the cursor like a trackpad, to get to a word to fix.
private struct SpaceKey: View {
    let model: KeyboardModel
    @State private var start: Date?
    @State private var lastX: CGFloat = 0
    @State private var held: Task<Void, Never>?

    var body: some View {
        Text("Verbatim")
            .font(.system(size: 16))
            .foregroundStyle(.secondary)
            .opacity(model.trackpad ? 0 : 1)
            .frame(maxWidth: .infinity)
            .frame(height: Metrics.keyHeight)
            .background(KeyColor.letter, in: .rect(cornerRadius: Metrics.radius))
            .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: 1)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if start == nil {
                            start = Date()
                            lastX = v.location.x
                            model.click()
                            held = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(0.4))
                                guard !Task.isCancelled, start != nil, !model.trackpad else { return }
                                model.trackpad = true
                                model.click()
                            }
                        }
                        if !model.trackpad, abs(v.translation.width) > 14 {
                            model.trackpad = true
                            lastX = v.location.x
                        }
                        guard model.trackpad else { return }
                        // One character every 9 points.
                        let steps = Int((v.location.x - lastX) / 9)
                        if steps != 0 {
                            model.moveCursor(steps)
                            lastX += CGFloat(steps) * 9
                        }
                    }
                    .onEnded { _ in
                        held?.cancel()
                        if !model.trackpad { model.space() }
                        model.trackpad = false
                        start = nil
                    }
            )
            .accessibilityLabel("Space")
            .accessibilityAddTraits(.isKeyboardKey)
            .accessibilityAction { model.space() }
    }
}

private struct ReturnKey: View {
    let model: KeyboardModel
    let width: CGFloat
    var height: CGFloat = Metrics.keyHeight
    var radius: CGFloat = Metrics.radius
    /// A circle: a symbol instead of the word.
    var round = false

    var body: some View {
        Button(action: model.enter) {
            Group {
                if let title, !round { Text(title).font(.system(size: 17)) } else { Image(systemName: symbol).font(.system(size: 19, weight: round ? .semibold : .regular)) }
            }
            .foregroundStyle(blue ? .white : .primary)
            .frame(width: width, height: height)
            .background(blue ? Color.accentColor : KeyColor.special, in: .rect(cornerRadius: radius))
            .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: 1)
        }
        .buttonStyle(KeyPress())
        .accessibilityLabel(title ?? "Return")
    }

    private var title: String? {
        switch model.returnKind {
        case .go: "Go"
        case .search, .google, .yahoo: "Search"
        case .send: "Send"
        case .done: "Done"
        case .next: "Next"
        case .join: "Join"
        case .route: "Route"
        case .continue: "Continue"
        case .emergencyCall: "Call"
        default: nil
        }
    }

    private var symbol: String {
        guard round else { return "return" }
        switch model.returnKind {
        case .send, .go, .join, .route: return "arrow.up"
        case .search, .google, .yahoo: return "magnifyingglass"
        default: return "return"
        }
    }

    private var blue: Bool { [.go, .search, .google, .yahoo, .send, .join, .route].contains(model.returnKind) }
}

/// Delete: once on touch, then again and again while held, whole words after a while.
private struct DeleteKey: View {
    let model: KeyboardModel
    var height: CGFloat = Metrics.keyHeight
    var radius: CGFloat = Metrics.radius
    @State private var repeating: Timer?
    @State private var pressed = false

    var body: some View {
        Image(systemName: "delete.backward")
            .font(.system(size: 19))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(pressed ? KeyColor.letter : KeyColor.special, in: .rect(cornerRadius: radius))
            .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: 1)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        model.click()
                        model.delete()
                        let start = Date()
                        repeating = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                            let held = Date().timeIntervalSince(start)
                            // A short pause first, as on the system keyboard; after two seconds, a word at a time.
                            guard held > 0.45 else { return }
                            MainActor.assumeIsolated { held > 2 ? model.deleteWord() : model.delete() }
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        repeating?.invalidate()
                        repeating = nil
                    }
            )
            .accessibilityLabel("Delete")
            .accessibilityAddTraits(.isKeyboardKey)
            .accessibilityAction { model.delete() }
    }
}

/// The globe must be a UIKit control: the system shows the keyboard list from its touches.
private struct GlobeKey: UIViewRepresentable {
    let controller: UIInputViewController

    func makeUIView(context: Context) -> UIButton {
        let b = UIButton(type: .system)
        b.setImage(UIImage(systemName: "globe", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)), for: .normal)
        b.tintColor = .label
        b.addTarget(controller, action: #selector(UIInputViewController.handleInputModeList(from:with:)), for: .allTouchEvents)
        b.accessibilityLabel = "Next keyboard"
        return b
    }

    func updateUIView(_ uiView: UIButton, context: Context) {}
}

// MARK: The bubble above a key

struct Popup: Equatable {
    let letter: String
    let frame: CGRect
    var accents: [String] = []
    var selected = 0

    static let cell: CGFloat = 38

    /// Where the accents row starts: over the key, and kept inside the keyboard.
    static func origin(_ frame: CGRect, count: Int, bounds: CGFloat) -> CGFloat {
        let wanted = frame.midX - cell / 2
        return min(max(4, wanted), bounds - 4 - CGFloat(count) * cell)
    }

    static func index(at x: CGFloat, frame: CGRect, count: Int, bounds: CGFloat) -> Int {
        let start = origin(frame, count: count, bounds: bounds)
        return min(count - 1, max(0, Int((x - start) / cell)))
    }
}

private struct PopupView: View {
    let model: KeyboardModel

    var body: some View {
        if let p = model.popup {
            if p.accents.isEmpty {
                // The letter, bigger, above the key.
                Text(model.display(p.letter))
                    .font(.system(size: 34))
                    .frame(width: p.frame.width + 14, height: 52)
                    .background(KeyColor.bubble, in: .rect(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .offset(x: p.frame.midX - (p.frame.width + 14) / 2, y: p.frame.minY - 56)
                    .allowsHitTesting(false)
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(p.accents.enumerated()), id: \.offset) { i, a in
                        Text(model.display(a))
                            .font(.system(size: 26))
                            .foregroundStyle(i == p.selected ? .white : .primary)
                            .frame(width: Popup.cell, height: 48)
                            .background(i == p.selected ? Color.accentColor : .clear, in: .rect(cornerRadius: 8))
                    }
                }
                .padding(3)
                .background(KeyColor.bubble, in: .rect(cornerRadius: 11))
                .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                .offset(x: Popup.origin(p.frame, count: p.accents.count, bounds: model.width) - 3, y: p.frame.minY - 58)
                .allowsHitTesting(false)
            }
        }
    }
}

private struct KeyPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The system keyboard's key colours, light and dark.
private enum KeyColor {
    static let letter = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.3) : .white })
    static let special = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.15) : UIColor(white: 0, alpha: 0.12) })
    /// A hairline round the voice page's buttons.
    static let edge = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.06) })
    /// Behind the last dictation on the voice page.
    static let card = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.07) : UIColor(white: 0, alpha: 0.05) })
    static let bubble = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white })
}

