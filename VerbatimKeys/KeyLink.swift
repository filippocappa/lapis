import Foundation

/// How the Verbatim keyboard and the app talk. A keyboard can't use the mic, so the app listens for it:
/// the first tap opens the app (`url`), which keeps the mic ready in the background; after that the keyboard
/// sends `start` and `stop`, and the app hands the text back. The state sits in the App Group's defaults;
/// Darwin notifications, which carry nothing, say when to look. Compiled into the keyboard and the app.
nonisolated enum KeyLink {
    static let group = "group.com.fcappa.Verbatim"
    nonisolated(unsafe) static let defaults = UserDefaults(suiteName: group) ?? .standard
    /// Opens the app and starts listening straight away.
    static let url = URL(string: "verbatim://keyboard?start=1")!
    /// How long the mic stays ready after the last dictation.
    static let warmFor: TimeInterval = 5 * 60

    /// Keyboard to app: `start`, `stop`, `cancel`. App to keyboard: `changed` (the state or a result).
    enum Signal: String, Sendable {
        case start, stop, cancel, changed
        var name: String { "com.fcappa.Verbatim.keys.\(rawValue)" }
    }

    enum State: String, Sendable {
        /// The mic isn't open: the next tap goes through the app.
        case off
        case ready, listening, writing
    }

    private enum Key {
        static let state = "keys.state", alive = "keys.alive", warmUntil = "keys.warmUntil", level = "keys.level"
        static let result = "keys.result", note = "keys.note", busy = "keys.busy"
        static let edit = "keys.edit", editByVoice = "keys.editByVoice", busyAt = "keys.busyAt"
    }

    // MARK: The app writes

    static func set(_ state: State) {
        defaults.set(state.rawValue, forKey: Key.state)
        beat()
        post(.changed)
    }

    /// Said every second while the mic is open, so the keyboard knows the app is still there (it may have
    /// been closed, or iOS may have ended it).
    static func beat(warmUntil: Date? = nil) {
        defaults.set(Date().timeIntervalSinceReferenceDate, forKey: Key.alive)
        if let warmUntil { defaults.set(warmUntil.timeIntervalSinceReferenceDate, forKey: Key.warmUntil) }
    }

    static func setLevel(_ level: Float) { defaults.set(level, forKey: Key.level) }

    /// A short line for the keyboard ("Didn't hear anything"), nil to clear.
    static func setNote(_ note: String?) {
        defaults.set(note, forKey: Key.note)
        post(.changed)
    }

    /// Something else has the mic (a meeting being recorded): what to say instead of listening.
    /// The meeting says it again every few seconds (`refreshBusy`), so if iOS ends the app the keyboard stops believing it.
    static func setBusy(_ why: String?) {
        defaults.set(why, forKey: Key.busy)
        defaults.set(why == nil ? 0 : Date().timeIntervalSinceReferenceDate, forKey: Key.busyAt)
    }

    /// Says the meeting is still being recorded.
    static func refreshBusy() {
        guard defaults.string(forKey: Key.busy) != nil else { return }
        defaults.set(Date().timeIntervalSinceReferenceDate, forKey: Key.busyAt)
    }

    /// Drops the text of the last result once it's been put in (or dropped): dictations aren't kept in the
    /// shared defaults. The id stays so the keyboard doesn't take the same result twice.
    static func clearResult() {
        guard var d = defaults.dictionary(forKey: Key.result), (d["text"] as? String)?.isEmpty == false else { return }
        d["text"] = ""
        defaults.set(d, forKey: Key.result)
    }

    static func deliver(_ text: String, send: Bool) {
        let r = Result(id: UUID().uuidString, text: text, send: send, at: Date().timeIntervalSinceReferenceDate)
        defaults.set(["id": r.id, "text": r.text, "send": r.send, "at": r.at], forKey: Key.result)
        post(.changed)
    }

    // MARK: The keyboard reads

    struct Result: Sendable, Equatable {
        let id: String
        let text: String
        let send: Bool
        /// Reference-date seconds.
        let at: Double
    }

    /// The state, `off` when the app hasn't said anything for a few seconds.
    static var state: State {
        let alive = defaults.double(forKey: Key.alive)
        guard Date().timeIntervalSinceReferenceDate - alive < 3.5 else { return .off }
        return State(rawValue: defaults.string(forKey: Key.state) ?? "") ?? .off
    }

    /// When the mic closes if it's not used.
    static var warmUntil: Date? {
        let t = defaults.double(forKey: Key.warmUntil)
        return t > 0 ? Date(timeIntervalSinceReferenceDate: t) : nil
    }

    static var level: Float { defaults.float(forKey: Key.level) }
    static var note: String? { defaults.string(forKey: Key.note) }
    /// nil when the meeting hasn't said it's still going for half a minute: the app was ended.
    static var busy: String? {
        let at = defaults.double(forKey: Key.busyAt)
        guard Date().timeIntervalSinceReferenceDate - at < 30 else { return nil }
        return defaults.string(forKey: Key.busy)
    }

    static var result: Result? {
        guard let d = defaults.dictionary(forKey: Key.result), let id = d["id"] as? String,
              let text = d["text"] as? String else { return nil }
        return Result(id: id, text: text, send: d["send"] as? Bool ?? false, at: d["at"] as? Double ?? 0)
    }

    // MARK: Editing by voice

    /// Settings → Keyboard → Edit by Voice: the wand next to the last dictation. Off until turned on.
    static var editByVoice: Bool {
        get { defaults.bool(forKey: Key.editByVoice) }
        set { defaults.set(newValue, forKey: Key.editByVoice) }
    }

    /// Written by the keyboard just before `start`: the dictation to change, and what's said next is how.
    /// nil for a plain dictation.
    static var edit: String? {
        get { defaults.string(forKey: Key.edit) }
        set { defaults.set(newValue, forKey: Key.edit) }
    }

    // MARK: Signals

    static func post(_ signal: Signal) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(signal.name as CFString), nil, nil, true)
    }

    /// Calls `handler` on the main thread each time `signal` is posted, by either side. One handler a signal.
    @MainActor static func observe(_ signal: Signal, _ handler: @escaping @MainActor () -> Void) {
        let first = Observers.shared.handlers[signal.name] == nil
        Observers.shared.handlers[signal.name] = handler
        guard first else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(Observers.shared).toOpaque(),
            { _, _, name, _, _ in
                guard let name = name?.rawValue as String? else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { Observers.shared.handlers[name]?() } }
            },
            signal.name as CFString, nil, .deliverImmediately)
    }

    @MainActor private final class Observers {
        static let shared = Observers()
        var handlers: [String: @MainActor () -> Void] = [:]
    }
}
