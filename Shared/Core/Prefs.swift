import Foundation
import os
import Security

enum AppInfo {
    /// The name shown everywhere. Set once in project.yml (APP_DISPLAY_NAME).
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Lapis"
    static let bundleID = Bundle.main.bundleIdentifier ?? "com.fcappa.Lapis"
}

/// User preferences, backed by UserDefaults. Read from anywhere; views bind via @AppStorage with the same keys.
enum Prefs {
    enum Key {
        static let cleanupStyle = "cleanupStyle"        // CleanupStyle raw value
        static let cleanupModel = "cleanupModel"
        static let recapModel = "recapModel"            // the Groq model for recaps, follow-ups, tone examples
        static let language = "language"                // "auto", "en", "it"
        static let offlineLanguage = "offlineLanguage"  // "en", "it"
        static let learnFromCorrections = "learnFromCorrections"
        static let sounds = "sounds"
        static let keepOnClipboard = "keepOnClipboard"
        static let microphone = "microphone"            // "auto" or a device UID
        static let typingWPM = "typingWPM"
        static let didOnboard = "didOnboard"
        static let paused = "paused"
        static let meetingOffer = "meetingOffer"        // offer to take notes when a call starts
        static let pillPlace = "pillPlace"              // "pill" (bottom, calls at the top) or "notch"
        static let speechEngine = "speechEngine"        // a SpeechService: "groq", "openai"… (local model as backup) or "local" (never sends audio)
        static let migratedTextService = "migratedTextService" // the one-time "Only this Mac" move below has been looked at
        static let textService = "textService"          // a TextService: who cleans up text and does commands (and recaps, unless:)
        static let recapService = "recapService"        // a TextService for recaps, names, follow-ups, Ask and ⌥⌥; empty is the same as textService
        static let localModel = "localModel"            // LocalModel raw value
        static let meetingCalendar = "meetingCalendar"
        static let keepRecording = "keepRecording"      // keep the call's audio next to the notes, to play from a line
        static let meetingFloat = "meetingFloat"        // the meeting being recorded in a panel above every window (Mac)
        static let meetingBrief = "meetingBrief"        // 5 minutes before a Calendar meeting, what was said last time
        static let meetingLocation = "meetingLocation"  // where this Mac is, when the Calendar event has no place  // read the attendees of the call from Calendar
        static let spokenSend = "spokenSend"            // "send" at the end of a dictation presses Return
        static let meetingAutoStart = "meetingAutoStart" // take notes as soon as a call starts, without asking
        static let liveWords = "liveWords"               // show what's heard in the pill while you talk (Parakeet)
        static let rememberVoices = "rememberVoices"     // name voices met in earlier meetings (VoiceBook)
        static let meetingsFolder = "meetingsFolder"     // the folder picked before iCloud, moved in once; also -meetingsFolder for test runs
        static let localText = "localText"               // the text model on this Mac: "apple" or "server" (Ollama and the like)
        static let localServerURL = "localServerURL"     // that server's OpenAI-style address, ending in /v1
        static let localServerModel = "localServerModel" // the model to ask there, e.g. qwen3:8b
        static let botName = "botName"                   // the name the meeting bot joins with as a guest (Mac)
        static let botChat = "botChat"                   // what the bot says in the chat once let in; empty: the default
        static let botWindow = "botWindow"               // show the bot's Chrome window, to watch what it does
    }

    static let defaultCleanupModel = "qwen/qwen3.8-27b"
    /// A different model from cleanup on purpose: Groq's free plan counts requests per model (100 a day from
    /// 14 Dec 2026), so recaps don't eat into dictation's allowance. Bigger, and recaps aren't in a hurry.
    static let defaultRecapModel = "openai/gpt-oss-120b"

    static var keepOnClipboard: Bool { UserDefaults.standard.bool(forKey: Key.keepOnClipboard) }

    static func registerDefaults() {
        // Before Dec 2026 "Only this Mac" kept the text here too: keep it that way for whoever chose it then.
        // Before registering, so an unset choice reads as nil.
        // Once only: the default is never written, so an unset choice would otherwise match on every launch.
        if !d.bool(forKey: Key.migratedTextService) {
            if d.object(forKey: Key.textService) == nil, d.string(forKey: Key.speechEngine) == "local" {
                d.set("local", forKey: Key.textService)
            }
            d.set(true, forKey: Key.migratedTextService)
        }
        let preferredItalian = Locale.preferredLanguages.first?.hasPrefix("it") == true
        UserDefaults.standard.register(defaults: [
            Key.cleanupStyle: CleanupStyle.clean.rawValue,
            Key.cleanupModel: defaultCleanupModel,
            Key.recapModel: defaultRecapModel,
            Key.language: "auto",
            Key.offlineLanguage: preferredItalian ? "it" : "en",
            Key.learnFromCorrections: true,
            Key.sounds: true,
            Key.keepOnClipboard: true,
            Key.microphone: "auto",
            Key.typingWPM: 40,
            Key.didOnboard: false,
            Key.paused: false,
            Key.meetingOffer: true,
            Key.speechEngine: "groq",
            Key.textService: "groq",
            Key.localModel: LocalModel.parakeet.rawValue,
            Key.pillPlace: "pill",
            Key.meetingCalendar: false,
            Key.meetingBrief: true,
            Key.keepRecording: true,
            Key.meetingFloat: false,
            Key.meetingLocation: false,
            Key.spokenSend: true,
            Key.meetingAutoStart: false,
            Key.rememberVoices: true,
            Key.botWindow: false,
        ])
    }

    private static var d: UserDefaults { .standard }

    static var cleanupStyle: CleanupStyle {
        CleanupStyle(rawValue: d.string(forKey: Key.cleanupStyle) ?? "") ?? .clean
    }
    static var cleanupModel: String {
        let m = d.string(forKey: Key.cleanupModel)?.trimmingCharacters(in: .whitespaces) ?? ""
        return m.isEmpty ? defaultCleanupModel : m
    }
    /// The Groq model for the slow, longer work: meeting recaps, follow-up emails, tone examples.
    static var recapModel: String {
        let m = d.string(forKey: Key.recapModel)?.trimmingCharacters(in: .whitespaces) ?? ""
        return m.isEmpty ? defaultRecapModel : m
    }
    static var language: String { d.string(forKey: Key.language) ?? "auto" }
    static var offlineLanguage: String { d.string(forKey: Key.offlineLanguage) ?? "en" }
    static var learnFromCorrections: Bool { d.bool(forKey: Key.learnFromCorrections) }
    static var sounds: Bool { d.bool(forKey: Key.sounds) }
    static var meetingOffer: Bool { d.bool(forKey: Key.meetingOffer) }
    static var meetingCalendar: Bool { d.bool(forKey: Key.meetingCalendar) }
    static var meetingBrief: Bool { d.bool(forKey: Key.meetingBrief) }
    static var keepRecording: Bool { d.bool(forKey: Key.keepRecording) }
    static var meetingFloat: Bool { d.bool(forKey: Key.meetingFloat) }
    static var meetingLocation: Bool { d.bool(forKey: Key.meetingLocation) }
    static var spokenSend: Bool { d.bool(forKey: Key.spokenSend) }
    static var meetingAutoStart: Bool { d.bool(forKey: Key.meetingAutoStart) }
    static var rememberVoices: Bool { d.bool(forKey: Key.rememberVoices) }
    static var liveWords: Bool { d.bool(forKey: Key.liveWords) }
    /// The meeting bot's name as a guest. A bot signed in to Google shows that account's name instead.
    static var botName: String {
        let n = d.string(forKey: Key.botName)?.trimmingCharacters(in: .whitespaces) ?? ""
        return n.isEmpty ? defaultBotName : n
    }
    static var defaultBotName: String { MeetingNotes.myName.map { "Lapis (\($0.components(separatedBy: " ").first ?? $0))" } ?? "Lapis" }
    /// What the bot writes in the call's chat when it's let in, so everyone knows it records.
    static var botChat: String {
        let m = d.string(forKey: Key.botChat)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return m.isEmpty ? defaultBotChat : m
    }
    static var defaultBotChat: String {
        let who = MeetingNotes.myName?.components(separatedBy: " ").first
        return Locale.preferredLanguages.first?.hasPrefix("it") == true
            ? "Ciao! Sono Lapis e prendo appunti\(who.map { " per \($0)" } ?? ""): questa call viene registrata."
            : "Hi! I'm Lapis, taking notes\(who.map { " for \($0)" } ?? ""). This call is being recorded."
    }
    static var botWindow: Bool { d.bool(forKey: Key.botWindow) }
    static var useNotch: Bool { d.string(forKey: Key.pillPlace) == "notch" }
    /// Audio stays on this Mac: a local model does the speech even when Groq is there.
    static var localOnly: Bool { d.string(forKey: Key.speechEngine) == "local" }
    static var localModel: LocalModel { LocalModel(rawValue: d.string(forKey: Key.localModel) ?? "") ?? .parakeet }
    static var microphone: String { d.string(forKey: Key.microphone) ?? "auto" }
    static var typingWPM: Int { max(10, d.integer(forKey: Key.typingWPM)) }
    static var paused: Bool {
        get { d.bool(forKey: Key.paused) }
        set { d.set(newValue, forKey: Key.paused) }
    }
}

/// API keys live in the login keychain, never in UserDefaults.
enum Keychain {
    static var groqKey: String? {
        get { read("groq-api-key") }
        set { write("groq-api-key", newValue) }
    }

    /// Claude, for fixing names in meeting notes.
    static var claudeKey: String? {
        get { read("anthropic-api-key") }
        set { write("anthropic-api-key", newValue) }
    }

    /// Any service's key, by its account ("openai-api-key"…, see SpeechService and TextService).
    static func key(_ account: String) -> String? { read(account) }
    static func setKey(_ value: String?, for account: String) { write(account, value) }

    private static let service = "com.fcappa.Lapis"
    /// Where the keys were before the app was renamed (Dec 2026). The entitlements keep Verbatim's keychain group
    /// readable, so they're copied over the first time each one is asked for.
    private static let verbatimService = "com.fcappa.Verbatim"

    /// The keys sync through iCloud Keychain (end-to-end encrypted), so the iPhone has them without typing them again.
    /// A build that can't use iCloud Keychain keeps them in this Mac's login keychain, as before.
    private static func base(_ account: String, synced: Bool, service: String = service) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if synced {
            q[kSecAttrSynchronizable as String] = true
            q[kSecUseDataProtectionKeychain as String] = true
        }
        return q
    }

    /// The keys once read. A meeting goes on with the Mac locked or the iPhone in a pocket, and keys saved
    /// before Dec 2026 can't be read then (they were "only while unlocked"): the notes came out with no Claude
    /// and no Groq.
    private static let remembered = OSAllocatedUnfairLock(initialState: [String: String]())

    private static func read(_ account: String) -> String? {
        if let s = stored(account) {
            remembered.withLock { $0[account] = s }
            return s
        }
        return remembered.withLock { $0[account] }
    }

    private static func stored(_ account: String) -> String? {
        if let s = read(account, synced: true) {
            readableWhenLocked(account)
            return s
        }
        // From before iCloud: move it over, once that works.
        if let old = read(account, synced: false) {
            if add(account, old, synced: true) { SecItemDelete(base(account, synced: false) as CFDictionary) }
            return old
        }
        // From before the rename: copied, not moved, so an iPhone still on Verbatim keeps working.
        guard let old = read(account, synced: true, service: verbatimService)
                ?? read(account, synced: false, service: verbatimService) else { return nil }
        if !add(account, old, synced: true) { add(account, old, synced: false) }
        return old
    }

    /// Keys saved before Dec 2026 could only be read while unlocked: from now on, after the first unlock.
    private static func readableWhenLocked(_ account: String) {
        let flag = "keyReadableWhenLocked." + account
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        let change = [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(base(account, synced: true) as CFDictionary, change as CFDictionary) == errSecSuccess {
            UserDefaults.standard.set(true, forKey: flag)
        }
    }

    private static func read(_ account: String, synced: Bool, service: String = service) -> String? {
        var query = base(account, synced: synced, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data, let s = String(data: data, encoding: .utf8), !s.isEmpty
        else { return nil }
        return s
    }

    private static func write(_ account: String, _ value: String?) {
        SecItemDelete(base(account, synced: true) as CFDictionary)
        SecItemDelete(base(account, synced: false) as CFDictionary)
        let v = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        remembered.withLock { $0[account] = v?.isEmpty == false ? v : nil }
        guard let v, !v.isEmpty else { return }
        if !add(account, v, synced: true) { add(account, v, synced: false) }
    }

    @discardableResult
    private static func add(_ account: String, _ value: String, synced: Bool) -> Bool {
        var add = base(account, synced: synced)
        add[kSecValueData as String] = Data(value.utf8)
        if synced { add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
