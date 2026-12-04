import NaturalLanguage
import SwiftUI
import UIKit

/// The Verbatim keyboard: you talk, the app writes, the text goes in where you're typing. A wrong word you fix with
/// a tap on it; the letters are there for the rest.
final class KeyboardViewController: UIInputViewController {
    private let model = KeyboardModel()
    private var height: NSLayoutConstraint?
    /// The system keyboard's height on a big iPhone, both pages: switching keyboards or pages doesn't jump.
    static let voiceHeight: CGFloat = 270, lettersHeight: CGFloat = 270

    func fit(typing: Bool) {
        height?.constant = typing ? Self.lettersHeight : Self.voiceHeight
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.controller = self
        let host = UIHostingController(rootView: KeyboardView(model: model))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        let height = view.heightAnchor.constraint(equalToConstant: Self.voiceHeight)
        height.priority = .init(999)
        height.isActive = true
        self.height = height
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        model.appear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model.disappear()
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        model.returnKind = textDocumentProxy.returnKeyType ?? .default
        model.textChanged()
    }

    /// Opens Verbatim. A keyboard has no `open(_:)` of its own; the app it's in does, up the responder chain.
    func openApp(_ url: URL) {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let r = responder {
            if r is UIApplication, let method = r.method(for: selector) {
                typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?) -> Void
                unsafeBitCast(method, to: Open.self)(r, selector, url as NSURL, NSDictionary(), nil)
                return
            }
            responder = r.next
        }
    }
}

/// What the keyboard shows, and what its keys do.
@MainActor @Observable
final class KeyboardModel {
    weak var controller: KeyboardViewController?

    static let space = "keyboard"

    private(set) var state: KeyLink.State = .off
    private(set) var note: String?
    /// Written while the keyboard was away (another app, another field): to put in by hand.
    private(set) var pending: String?
    /// The last dictation put in, while it's still just before the cursor: Undo takes it out.
    private(set) var undoable: String?
    /// Loudness slices, newest last, while listening.
    private(set) var levels: [Float] = Array(repeating: 0, count: 32)
    private(set) var warmUntil: Date?
    var returnKind: UIReturnKeyType = .default

    /// The letters are out; the keyboard opens without them.
    private(set) var typing = false
    /// A word of the last dictation picked to fix, and what it could be instead.
    struct Fix: Equatable {
        let word: Int
        var options: [String]
    }
    private(set) var fixing: Fix?
    /// The word picked is being said again: the next result replaces it.
    private(set) var redo = false
    /// What's being said is how to change the last dictation (the wand): the result takes its place.
    private(set) var editing = false
    /// Settings → Keyboard → Edit by Voice is on: the wand shows.
    private(set) var canEdit = false
    /// The last dictation as it was before the wand changed it: Undo puts it back.
    @ObservationIgnored private var beforeEdit: String?
    private(set) var listenStart: Date?
    /// Listening or writing: the voice page shows, with ✕ and ✓.
    var talking: Bool { state == .listening || state == .writing }

    /// A word of the last dictation: where its letters are (without the punctuation around them), in characters.
    struct Word: Identifiable {
        let index: Int
        let token: String
        let start: Int
        let length: Int
        var id: Int { index }
    }

    var words: [Word] { undoable.map(Self.words) ?? [] }

    static func words(in text: String) -> [Word] {
        let chars = Array(text)
        var out: [Word] = []
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            var j = i
            while j < chars.count, !chars[j].isWhitespace { j += 1 }
            var s = i, e = j
            while s < e, chars[s].isPunctuation || chars[s].isSymbol { s += 1 }
            while e > s, chars[e - 1].isPunctuation || chars[e - 1].isSymbol { e -= 1 }
            out.append(Word(index: out.count, token: String(chars[i..<j]), start: s, length: e - s))
            i = j
        }
        return out
    }

    enum Page { case letters, numbers, symbols }
    enum Shift { case off, once, locked }
    var page: Page = .letters
    private(set) var shift: Shift = .once
    /// The space bar is being slid: the cursor moves, the letters fade.
    var trackpad = false
    /// The key being pressed, for the bubble above it.
    var popup: Popup?
    /// The keyboard's width, to keep the accents bubble on screen.
    var width: CGFloat = 400

    var hasFullAccess: Bool { controller?.hasFullAccess ?? previewAccess }
    /// The preview in the app has no controller: draw it as set up.
    private var previewAccess = false
    var needsGlobe: Bool { controller?.needsInputModeSwitchKey ?? true }

    /// Stop was tapped here: the next result is for this text field.
    @ObservationIgnored private var awaiting: Date?
    @ObservationIgnored private var inserted: String?
    @ObservationIgnored private var poll: Timer?
    @ObservationIgnored private var shiftTapped: Date?
    @ObservationIgnored private var spaceTapped: Date?
    /// Our own edit is moving the cursor: the text changing then doesn't mean you went elsewhere.
    @ObservationIgnored private var editingUntil: Date?
    @ObservationIgnored private let tap = UIImpactFeedbackGenerator(style: .light)

    static let letterRows = [Array("qwertyuiop"), Array("asdfghjkl"), Array("zxcvbnm")].map { $0.map(String.init) }
    static let numberRows: [[String]] = [
        Array("1234567890").map(String.init),
        ["-", "/", ":", ";", "(", ")", Locale.current.currencySymbol ?? "$", "&", "@", "\""],
        [".", ",", "?", "!", "'"],
    ]
    static let symbolRows: [[String]] = [
        ["[", "]", "{", "}", "#", "%", "^", "*", "+", "="],
        ["_", "\\", "|", "~", "<", ">", "$", "£", "¥", "•"],
        [".", ",", "?", "!", "'"],
    ]
    /// Held, these offer their accented letters; the first is the one most often wanted in Italian.
    static let accents: [String: [String]] = [
        "e": ["è", "é", "ê", "ë", "ē"], "a": ["à", "á", "â", "ä", "æ", "ã", "å"], "o": ["ò", "ó", "ô", "ö", "õ", "ø"],
        "u": ["ù", "ú", "û", "ü"], "i": ["ì", "í", "î", "ï"], "c": ["ç", "ć", "č"], "n": ["ñ", "ń"],
        "s": ["ß", "ś", "š"], "z": ["ž", "ź", "ż"], "y": ["ÿ"], "'": ["’", "‘", "`"], "\"": ["“", "”", "«", "»"],
        "?": ["¿"], "!": ["¡"], "-": ["–", "—", "•"], "0": ["°"], "$": ["€", "£", "¥", "₩"],
    ]

    #if DEBUG
    static func preview(_ page: String) -> KeyboardModel {
        let m = KeyboardModel()
        m.previewAccess = true
        m.state = .ready
        m.warmUntil = Date().addingTimeInterval(252)
        switch page {
        case "letters": m.typing = true
        case "numbers": m.typing = true; m.page = .numbers
        case "symbols": m.typing = true; m.page = .symbols
        case "listening":
            m.state = .listening
            m.listenStart = Date().addingTimeInterval(-7)
            m.levels = (0..<32).map { i in Float(abs(sin(Double(i) * 0.7))) * (i > 12 ? 0.8 : 0.1) }
        case "words": m.undoable = "Domani mattino ci vediamo alle 9."
        case "fix":
            m.undoable = "Domani mattino ci vediamo alle 9."
            m.pick(1)
        case "accents":
            m.typing = true
            m.popup = Popup(letter: "e", frame: CGRect(x: 92, y: 60, width: 37, height: 43),
                            accents: KeyboardModel.accents["e"]!, selected: 0)
        case "off": m.state = .off
        default: break
        }
        return m
    }
    #endif

    func appear() {
        KeyLink.observe(.changed) { [weak self] in self?.refresh() }
        inserted = KeyLink.result?.id
        pending = nil
        undoable = nil
        fixing = nil
        redo = false
        editing = false
        beforeEdit = nil
        canEdit = KeyLink.editByVoice
        typing = false
        controller?.fit(typing: false)
        page = .letters
        refresh()
        textChanged()
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func disappear() {
        poll?.invalidate()
        poll = nil
    }

    private func tick() {
        if state == .listening {
            levels.removeFirst()
            levels.append(KeyLink.level)
        }
        // The app may have gone (closed, or ended by iOS): that only shows as its heartbeat stopping.
        let now = KeyLink.state
        if now != state { refresh() }
    }

    private func refresh() {
        let was = state
        state = KeyLink.state
        note = KeyLink.note
        warmUntil = KeyLink.warmUntil
        canEdit = KeyLink.editByVoice
        if state == .listening, was != .listening, listenStart == nil { listenStart = Date() }
        if state != .listening { listenStart = nil }
        if state != .listening, was == .listening { levels = Array(repeating: 0, count: levels.count) }
        guard let result = KeyLink.result, result.id != inserted else { return }
        inserted = result.id
        defer { KeyLink.clearResult() }
        // Only into the field you were dictating into: a result that comes when the keyboard has been away and
        // back waits in the bar instead.
        if let awaiting, result.at >= awaiting.timeIntervalSinceReferenceDate - 1 {
            self.awaiting = nil
            if editing {
                editing = false
                if !result.text.isEmpty { swapLast(for: result.text, undo: undoable) }
            } else if redo {
                redo = false
                let word = Self.spoken(result.text)
                if !word.isEmpty { replace(with: word, matchCase: true) }
            } else {
                put(result.text, send: result.send)
            }
        } else if !result.text.isEmpty {
            pending = result.text
        }
    }

    /// The text or the cursor moved (also by our own keys): capitals at the start of a sentence, and Undo only
    /// while the dictation is still right before the cursor.
    func textChanged() {
        let ours = editingUntil.map { Date() < $0 } ?? false
        if !ours, let undoable, !(proxy?.documentContextBeforeInput ?? "").hasSuffix(undoable) { self.undoable = nil }
        if undoable == nil { fixing = nil; redo = false; beforeEdit = nil }
        guard shift != .locked else { return }
        shift = startsSentence ? .once : .off
    }

    private var proxy: (any UITextDocumentProxy)? { controller?.textDocumentProxy }

    private var startsSentence: Bool {
        guard let proxy else { return false }
        switch proxy.autocapitalizationType ?? .sentences {
        case .none: return false
        case .allCharacters: return true
        case .words:
            let before = proxy.documentContextBeforeInput ?? ""
            return before.isEmpty || before.last?.isWhitespace == true
        default:
            let before = (proxy.documentContextBeforeInput ?? "")
            if before.isEmpty || before.hasSuffix("\n") { return true }
            let trimmed = before.trimmingCharacters(in: .whitespaces)
            guard trimmed.count < before.count else { return false }
            return trimmed.isEmpty || ".!?".contains(trimmed.last!)
        }
    }

    // MARK: Keys

    func mic() {
        tap.impactOccurred()
        guard hasFullAccess else {
            controller?.openApp(URL(string: "verbatim://keyboard?setup=1")!)
            return
        }
        if let busy = KeyLink.busy, state == .off {
            note = busy
            return
        }
        switch state {
        case .off:
            // The mic opens in the app, which starts listening. Back here, ✓ stops it.
            note = nil
            editing = false
            KeyLink.edit = nil
            controller?.openApp(KeyLink.url)
        case .ready:
            if fixing == nil { redo = false }
            editing = false
            listen()
        case .listening:
            state = .writing
            awaiting = Date()
            KeyLink.post(.stop)
        case .writing:
            break
        }
    }

    private func listen() {
        note = nil
        pending = nil
        state = .listening
        listenStart = Date()
        // Before `start`: the app reads it when it starts listening.
        KeyLink.edit = editing ? undoable?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        KeyLink.post(.start)
    }

    /// The wand: say how to change the last dictation ("more formal", "in English", "drop the last sentence").
    func editByVoice() {
        tap.impactOccurred()
        guard undoable != nil, !talking else { return }
        guard state == .ready else {
            // The mic closed (five minutes went by): opening it goes through the app, and the keyboard
            // forgets the dictation on the way back.
            note = "The mic has closed: tap to talk to open it again"
            return
        }
        fixing = nil
        redo = false
        editing = true
        listen()
    }

    /// Puts `new` in place of the last dictation, which is just before the cursor; `undo` is what Undo then
    /// puts back (nil: Undo takes it all out). If you've moved on, it waits in the bar instead.
    private func swapLast(for new: String, undo: String?) {
        guard let old = undoable, let proxy, (proxy.documentContextBeforeInput ?? "").hasSuffix(old) else {
            pending = new
            return
        }
        // The space put before the dictation stays.
        let text = String(old.prefix(while: \.isWhitespace)) + new.trimmingCharacters(in: .whitespacesAndNewlines)
        editingUntil = Date().addingTimeInterval(0.6)
        for _ in 0..<old.count { proxy.deleteBackward() }
        proxy.insertText(text)
        undoable = text
        beforeEdit = undo
        fixing = nil
        textChanged()
    }

    func cancel() {
        tap.impactOccurred()
        awaiting = nil
        redo = false
        editing = false
        KeyLink.post(.cancel)
    }

    func showLetters() {
        tap.impactOccurred()
        fixing = nil
        typing = true
        controller?.fit(typing: true)
    }

    func hideLetters() {
        tap.impactOccurred()
        typing = false
        page = .letters
        controller?.fit(typing: false)
    }

    // MARK: Fixing a word

    /// Picks a word of the last dictation (again: puts it down).
    func pick(_ index: Int) {
        tap.impactOccurred()
        guard fixing?.word != index, let text = undoable else {
            fixing = nil
            return
        }
        let ws = Self.words(in: text)
        guard ws.indices.contains(index), ws[index].length > 0 else { return }
        let chars = Array(text)
        let word = String(chars[ws[index].start..<(ws[index].start + ws[index].length)])
        fixing = Fix(word: index, options: Self.options(for: word, in: text))
    }

    func closeFix() {
        tap.impactOccurred()
        fixing = nil
        redo = false
    }

    /// Say the picked word again: the next dictation replaces it.
    func sayAgain() {
        guard fixing != nil else { return }
        // With the mic off the app opens and starts a dictation of its own: that one goes in as usual.
        guard state == .ready else { mic(); return }
        redo = true
        mic()
    }

    /// Puts `new` in place of the picked word, where it is in the text, and leaves the cursor where it was.
    func replace(with new: String, matchCase: Bool = false) {
        guard let fix = fixing, let text = undoable else { return }
        let ws = Self.words(in: text)
        guard ws.indices.contains(fix.word), let proxy,
              (proxy.documentContextBeforeInput ?? "").hasSuffix(text) || controller == nil else {
            fixing = nil
            return
        }
        tap.impactOccurred()
        let w = ws[fix.word]
        let chars = Array(text)
        let old = String(chars[w.start..<(w.start + w.length)])
        var new = new
        if matchCase, let f = old.first, f.isLowercase, let g = new.first, g.isUppercase, new.dropFirst().contains(where: \.isLowercase) {
            new = g.lowercased() + new.dropFirst()
        }
        let tail = String(chars[(w.start + w.length)...])
        editingUntil = Date().addingTimeInterval(0.6)
        // The cursor counts in UTF-16 units: emoji take two.
        proxy.adjustTextPosition(byCharacterOffset: -tail.utf16.count)
        for _ in 0..<w.length { proxy.deleteBackward() }
        proxy.insertText(new)
        proxy.adjustTextPosition(byCharacterOffset: tail.utf16.count)
        undoable = String(chars[..<w.start]) + new + tail
        fixing = nil
    }

    /// What a word may have been instead: the same word with another ending (mattino → mattina, the most common
    /// slip in Italian), then the spell checker's guesses.
    static func options(for word: String, in text: String) -> [String] {
        let checker = UITextChecker()
        let language = spellLanguage(for: text)
        func known(_ w: String) -> Bool {
            checker.rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: (w as NSString).length),
                                          startingAt: 0, wrap: false, language: language).location == NSNotFound
        }
        var out: [String] = []
        if ["it", "es", "pt"].contains(where: language.hasPrefix), word.count > 2, let last = word.last,
           "aeio".contains(last.lowercased()) {
            for v in "aeio" where String(v) != last.lowercased() {
                let other = String(word.dropLast()) + (last.isUppercase ? v.uppercased() : String(v))
                if known(other) { out.append(other) }
            }
        }
        out += checker.guesses(forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word,
                               language: language) ?? []
        var seen: Set<String> = [word.lowercased()]
        return out.filter { seen.insert($0.lowercased()).inserted }.prefix(3).map { $0 }
    }

    private static func spellLanguage(for text: String) -> String {
        let available = UITextChecker.availableLanguages
        let r = NLLanguageRecognizer()
        r.processString(text)
        let code = r.dominantLanguage?.rawValue ?? Locale.current.language.languageCode?.identifier ?? "en"
        return available.first { $0.hasPrefix(code) } ?? available.first { $0.hasPrefix("en") } ?? "en_US"
    }

    /// A word said again comes back as a sentence ("Mattina."): just the word.
    static func spoken(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".!?…")))
    }

    func insertPending() {
        guard let pending else { return }
        tap.impactOccurred()
        self.pending = nil
        put(pending, send: false)
    }

    /// Takes the last dictation out again; after the wand changed it, puts back what it was.
    func undo() {
        guard let undoable, let proxy, (proxy.documentContextBeforeInput ?? "").hasSuffix(undoable) else {
            self.undoable = nil
            return
        }
        tap.impactOccurred()
        if let beforeEdit {
            swapLast(for: beforeEdit, undo: nil)
            return
        }
        for _ in 0..<undoable.count { proxy.deleteBackward() }
        self.undoable = nil
        textChanged()
    }

    /// How a key's letter shows: a capital with shift on.
    func display(_ letter: String) -> String {
        page == .letters && shift != .off ? letter.uppercased() : letter
    }

    func type(_ letter: String) {
        proxy?.insertText(display(letter))
        undoable = nil
        if shift == .once { shift = .off }
        // After an apostrophe the word goes on: back to the letters, as the system keyboard does.
        if page != .letters, letter == "'" || letter == "’" { page = .letters }
        textChanged()
    }

    func tapShift() {
        tap.impactOccurred()
        if let last = shiftTapped, Date().timeIntervalSince(last) < 0.3 {
            shift = .locked
            shiftTapped = nil
            return
        }
        shiftTapped = Date()
        shift = shift == .off ? .once : .off
    }

    /// Space; two quickly after a word make a full stop, as on the system keyboard.
    func space() {
        let before = proxy?.documentContextBeforeInput ?? ""
        if let last = spaceTapped, Date().timeIntervalSince(last) < 0.6, before.hasSuffix(" "),
           let c = before.dropLast().last, c.isLetter || c.isNumber {
            proxy?.deleteBackward()
            proxy?.insertText(". ")
            spaceTapped = nil
        } else {
            proxy?.insertText(" ")
            spaceTapped = Date()
        }
        undoable = nil
        if page != .letters { page = .letters }
        textChanged()
    }

    func enter() {
        tap.impactOccurred()
        proxy?.insertText("\n")
        undoable = nil
        textChanged()
    }

    func delete() {
        proxy?.deleteBackward()
        undoable = nil
        textChanged()
    }

    /// The word before the cursor and the spaces after it.
    func deleteWord() {
        guard let proxy else { return }
        let before = proxy.documentContextBeforeInput ?? ""
        var n = 0
        var seenWord = false
        for c in before.reversed() {
            if c.isWhitespace || c.isPunctuation { if seenWord { break } } else { seenWord = true }
            n += 1
        }
        for _ in 0..<max(1, n) { proxy.deleteBackward() }
        textChanged()
    }

    func moveCursor(_ by: Int) {
        proxy?.adjustTextPosition(byCharacterOffset: by)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func click() {
        tap.impactOccurred(intensity: 0.6)
    }

    /// Puts the text in at the cursor, with a space before it if it would run into the word before.
    private func put(_ text: String, send: Bool) {
        guard let proxy else { return }
        var text = text
        if let c = proxy.documentContextBeforeInput?.last, !c.isWhitespace, !"([{\"'“‘/`".contains(c),
           let first = text.first, !",.;:!?\n".contains(first) {
            text = " " + text
        }
        if !text.isEmpty {
            proxy.insertText(text)
            undoable = text
            beforeEdit = nil
        }
        if send {
            proxy.insertText("\n")
            undoable = nil
        }
        textChanged()
    }
}
