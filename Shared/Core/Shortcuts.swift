import Foundation

/// A key that's tapped twice to start something on the Mac: the right-hand copy of a modifier, so ⌘C and the
/// like never count, or fn. Chosen per action in Settings → Shortcuts.
nonisolated enum ShortcutKey: String, CaseIterable, Identifiable, Sendable {
    case rightCommand, rightOption, rightShift, rightControl, fn, off

    var id: String { rawValue }

    /// On a key cap: "⌘".
    var cap: String {
        switch self {
        case .rightCommand: "⌘"
        case .rightOption: "⌥"
        case .rightShift: "⇧"
        case .rightControl: "⌃"
        case .fn: "fn"
        case .off: ""
        }
    }

    /// In a menu.
    var name: String {
        switch self {
        case .rightCommand: "Right ⌘ Command"
        case .rightOption: "Right ⌥ Option"
        case .rightShift: "Right ⇧ Shift"
        case .rightControl: "Right ⌃ Control"
        case .fn: "fn 🌐"
        case .off: "Off"
        }
    }

    /// In a sentence: "the right ⌘".
    var phrase: String {
        switch self {
        case .fn: "fn"
        case .off: "nothing"
        default: "the right \(cap)"
        }
    }
}

/// What a key starts.
nonisolated enum Shortcut: String, CaseIterable, Identifiable, Sendable {
    case dictate, command, translate

    var id: String { rawValue }
    var prefKey: String { "shortcut.\(rawValue)" }

    var title: String {
        switch self {
        case .dictate: "Dictate"
        case .command: "Command"
        case .translate: "Translate"
        }
    }

    var standard: ShortcutKey {
        switch self {
        case .dictate: .rightCommand
        case .command: .rightOption
        case .translate: .rightShift
        }
    }

    var key: ShortcutKey {
        UserDefaults.standard.string(forKey: prefKey).flatMap(ShortcutKey.init(rawValue:)) ?? standard
    }

    /// Two key caps, for showing it: ["⌘", "⌘"]. None when it's off.
    var caps: [String] { key == .off ? [] : [key.cap, key.cap] }

    /// "⌘⌘", for running text. "fn fn" for fn.
    var twice: String { key == .off ? "" : key == .fn ? "fn fn" : key.cap + key.cap }

    /// Sets `key` for this action. Another action on the same key gets this one's old key, so no key starts two things.
    func set(_ new: ShortcutKey) {
        let old = key
        guard new != old else { return }
        if new != .off, let other = Shortcut.allCases.first(where: { $0 != self && $0.key == new }) {
            UserDefaults.standard.set(old.rawValue, forKey: other.prefKey)
        }
        UserDefaults.standard.set(new.rawValue, forKey: prefKey)
    }
}
