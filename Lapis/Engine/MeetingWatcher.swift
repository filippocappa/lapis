import AppKit
import ApplicationServices
import os

/// Notices when a call starts and ends, by checking every 2 s which apps are using the microphone.
/// Nothing is recorded here; it only tells `MeetingController` what's going on.
@MainActor
final class MeetingWatcher {
    /// An app that can hold a call.
    struct App: Equatable, Sendable {
        let name: String
        /// The app to show the icon of.
        let bundleID: String
        /// Every process to listen to: the app and its helpers, which are often the ones playing the sound.
        let prefixes: [String]
        let isBrowser: Bool
        /// Only counts while the app itself is open (FaceTime shares its call service with Safari).
        var needsAppOpen = false
        /// Processes that aren't only this app's. avconferenced also carries iPhone calls answered on the Mac,
        /// so on its own it only counts when a window shows a call (Meet, Zoom… in Safari); otherwise it's a phone call.
        var shared: [String] = []
    }

    /// The call going on right now: which app, and what it looks like ("Google Meet" in Chrome).
    struct Call: Equatable, Sendable {
        let app: App
        let title: String
        /// The web service in a browser ("meet.google.com"), for its logo. nil for call apps, which show their own icon.
        var service: String? = nil
    }

    static let apps: [App] = {
        #if DEBUG
        // -meetingTestApp com.apple.QuickTimePlayerX makes any app count as a call app, for testing.
        if let id = UserDefaults.standard.string(forKey: "meetingTestApp") {
            return [App(name: "Test", bundleID: id, prefixes: [id], isBrowser: false)] + known
        }
        #endif
        return known
    }()

    private static let known: [App] = [
        App(name: "Zoom", bundleID: "us.zoom.xos", prefixes: ["us.zoom"], isBrowser: false),
        App(name: "Webex", bundleID: "Cisco-Systems.Spark", prefixes: ["Cisco-Systems.Spark", "com.cisco.webex"], isBrowser: false),
        App(name: "Teams", bundleID: "com.microsoft.teams2", prefixes: ["com.microsoft.teams"], isBrowser: false),
        App(name: "FaceTime", bundleID: "com.apple.FaceTime", prefixes: ["com.apple.FaceTime", "com.apple.avconferenced"], isBrowser: false, needsAppOpen: true),
        App(name: "Slack", bundleID: "com.tinyspeck.slackmacgap", prefixes: ["com.tinyspeck.slackmacgap"], isBrowser: false),
        App(name: "Discord", bundleID: "com.hnc.Discord", prefixes: ["com.hnc.Discord"], isBrowser: false),
        App(name: "Chrome", bundleID: "com.google.Chrome", prefixes: ["com.google.Chrome"], isBrowser: true),
        App(name: "Arc", bundleID: "company.thebrowser.Browser", prefixes: ["company.thebrowser.Browser"], isBrowser: true),
        App(name: "Dia", bundleID: "company.thebrowser.dia", prefixes: ["company.thebrowser.dia"], isBrowser: true),
        App(name: "Edge", bundleID: "com.microsoft.edgemac", prefixes: ["com.microsoft.edgemac"], isBrowser: true),
        App(name: "Brave", bundleID: "com.brave.Browser", prefixes: ["com.brave.Browser"], isBrowser: true),
        App(name: "Firefox", bundleID: "org.mozilla.firefox", prefixes: ["org.mozilla"], isBrowser: true),
        // Safari's sound and mic go through WebKit's shared helper.
        App(name: "Safari", bundleID: "com.apple.Safari", prefixes: ["com.apple.Safari", "com.apple.WebKit.GPU", "com.apple.avconferenced"], isBrowser: true,
            shared: ["com.apple.avconferenced"]),
    ]

    /// An iPhone call answered on the Mac. Its sound and mic go through avconferenced, which nothing else claims
    /// unless a call window is open (FaceTime, Meet in Safari).
    static let phone = App(name: "Phone", bundleID: "com.apple.mobilephone", prefixes: ["com.apple.avconferenced"], isBrowser: false)

    /// Browser window titles that mean a call, and the name to show for it.
    private static let webCalls: [(match: String, name: String, domain: String)] = [
        ("Meet - ", "Google Meet", "meet.google.com"), ("Meet – ", "Google Meet", "meet.google.com"),
        ("Google Meet", "Google Meet", "meet.google.com"), ("meet.google.com", "Google Meet", "meet.google.com"),
        ("Microsoft Teams", "Teams", "teams.microsoft.com"), ("Webex", "Webex", "webex.com"), ("Zoom", "Zoom", "zoom.us"),
        ("Whereby", "Whereby", "whereby.com"), ("Jitsi", "Jitsi", "meet.jit.si"),
    ]

    /// Every service logo that may be needed, so they're ready before the first call.
    static var serviceDomains: [String] { Array(Set(webCalls.map(\.domain))) }

    /// Processes to look past: the meeting bot's Chrome, whose window shows a call that isn't yours.
    static var ignored: Set<pid_t> = []

    /// Called on every change: a call started (non-nil) or ended (nil).
    var onChange: ((Call?) -> Void)?
    private(set) var current: Call?
    private var timer: Timer?
    /// When the current call was last seen using the mic. It counts as over after `grace` seconds without.
    private var lastSeen = Date.distantPast
    private let grace: TimeInterval = 20

    /// True when nobody, on the call or at the mic, has been heard for the last few seconds. Set by
    /// `MeetingController`, which says true when it isn't recording: then a gone meeting window is enough.
    var isQuiet: (() -> Bool)?
    /// Whether the current call's meeting window has been seen, and since when it hasn't been.
    private var windowSeen = false
    private var windowGoneSince: Date?
    /// How long the meeting window must be gone before the call counts as over, whatever the mic says.
    private let windowGrace: TimeInterval = 8
    /// The app whose call ended because its meeting window went away while it kept the mic: not a new call until
    /// the window is back or the app lets go of the mic.
    private var endedByWindow: App?

    /// Ticks since the last look.
    private var ticks = 0

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        check()
    }

    /// Every 2 s for a call to start; once on one, every 6 s is enough to see it end (it counts as over after
    /// 20 s without the mic). Each look reads every process that has used audio, and a browser's windows.
    private func tick() {
        ticks += 1
        guard current == nil || ticks >= 3 else { return }
        ticks = 0
        check()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Looks once, right now. Also used by "Take notes" when no call was noticed, to pick the app.
    func detect() -> Call? {
        let busy = SystemAudio.processes().filter { $0.input && $0.pid != getpid() }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "meetingTrace") {
            Logger(subsystem: AppInfo.bundleID, category: "meetings").info("mic in use by: \(busy.map(\.description).joined(separator: ", "), privacy: .public)")
        }
        #endif
        let apps = Self.apps.filter { app in
            func using(_ prefixes: [String]) -> Bool { busy.contains { p in prefixes.contains { p.bundleID.hasPrefix($0) } } }
            guard using(app.prefixes),
                  !app.needsAppOpen || !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
            else { return false }
            // Only a shared process on the mic (an iPhone call, say): a call only if a window shows one.
            return app.shared.isEmpty || using(app.prefixes.filter { !app.shared.contains($0) }) || Self.webCall(app) != nil
        }
        // A dedicated call app wins over a browser that happens to use the mic.
        if let app = apps.first(where: { !$0.isBrowser }) { return Call(app: app, title: "\(app.name) call") }
        for app in apps {
            if let web = Self.webCall(app) { return Call(app: app, title: "\(web.name) in \(app.name)", service: web.domain) }
        }
        if busy.contains(where: { p in Self.phone.prefixes.contains { p.bundleID.hasPrefix($0) } }) {
            return Call(app: Self.phone, title: "Phone call")
        }
        if let app = apps.first { return Call(app: app, title: "Call in \(app.name)") }
        return nil
    }

    private func check() {
        var now = detect()
        if let ended = endedByWindow {
            // Zoom still on the mic after the meeting it left: no call until a meeting window shows again.
            if now?.app == ended, Self.callWindow(ended) != true { now = nil } else { endedByWindow = nil }
        }
        if let now {
            lastSeen = Date()
            // A new call, or the same one now with a clearer name ("Call in Safari" → "Google Meet in Safari").
            if current == nil || current?.app != now.app || (current?.title.hasPrefix("Call in") == true && now.title != current?.title) {
                if current?.app != now.app { windowSeen = false; windowGoneSince = nil }
                current = now
                onChange?(now)
            }
            if windowClosed(now.app) {
                Logger(subsystem: AppInfo.bundleID, category: "meetings").notice("call over: \(now.app.name, privacy: .public) meeting window gone, app still on the mic")
                endedByWindow = now.app
                end()
            }
        } else if let current, Self.stillPlaying(current.app), !(windowSeen && Self.callWindow(current.app) == false) {
            // Muted mic but the call still playing sound: still on the call.
            lastSeen = Date()
        } else if current != nil, Date().timeIntervalSince(lastSeen) > grace {
            end()
        }
    }

    private func end() {
        current = nil
        windowSeen = false
        windowGoneSince = nil
        onChange?(nil)
    }

    /// The call app still holds the mic, but its meeting window, seen earlier in this call, has been gone for a
    /// few seconds and nobody is talking: Zoom can keep the mic after a meeting ends. From Yogurt (Dec 2026).
    private func windowClosed(_ app: App) -> Bool {
        guard let open = Self.callWindow(app) else { return false }
        if open {
            windowSeen = true
            windowGoneSince = nil
            return false
        }
        guard windowSeen else { return false }
        let since = windowGoneSince ?? Date()
        windowGoneSince = since
        return Date().timeIntervalSince(since) >= windowGrace && isQuiet?() != false
    }

    /// A muted mic but the app still playing sound. A browser only counts while a window still shows the call:
    /// a video playing in another tab after the meeting isn't the meeting.
    private static func stillPlaying(_ app: App) -> Bool {
        guard SystemAudio.processes().contains(where: { p in p.output && app.prefixes.contains { p.bundleID.hasPrefix($0) } }) else { return false }
        return !app.isBrowser || webCall(app) != nil
    }

    /// Whether the app shows a meeting window: true or false for apps whose meeting window can be told apart,
    /// nil for the others or when Accessibility didn't answer (no answer isn't a closed window).
    /// Zoom's meeting window has an identifier starting "zm.meeting" and a title like "Zoom Meeting"; while you
    /// share your screen it hides that and shows "zoom floating video window". A window on another desktop or in
    /// full screen is missing from the window list but still among the app's children.
    static func callWindow(_ app: App) -> Bool? {
        guard app.bundleID == "us.zoom.xos" else { return nil }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        if running.isEmpty { return false }
        var answered = false
        for r in running {
            let element = AXUIElementCreateApplication(r.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.3)
            var windows: CFTypeRef?, children: CFTypeRef?
            let w = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows)
            let c = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
            guard w == .success || c == .success else { continue }
            answered = true
            for window in ((windows as? [AXUIElement]) ?? []) + ((children as? [AXUIElement]) ?? []) {
                var id: CFTypeRef?, title: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXIdentifierAttribute as CFString, &id)
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
                let i = id as? String ?? "", t = title as? String ?? ""
                if i.hasPrefix("zm.meeting") || t.hasPrefix("Zoom Meeting") || t.hasPrefix("Zoom Webinar") || t == "zoom floating video window" {
                    return true
                }
            }
        }
        return answered ? false : nil
    }

    /// "Google Meet" when one of the browser's windows shows a call. Needs Accessibility, which Lapis already has.
    private static func webCall(_ app: App) -> (name: String, domain: String)? {
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        where !ignored.contains(running.processIdentifier) {
            let element = AXUIElementCreateApplication(running.processIdentifier)
            // A busy browser can stall Accessibility calls for seconds: give up quickly.
            AXUIElementSetMessagingTimeout(element, 0.3)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
                  let list = windows as? [AXUIElement] else { continue }
            for window in list {
                var title: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
                guard let t = title as? String else { continue }
                if let hit = webCalls.first(where: { t.contains($0.match) }) { return (hit.name, hit.domain) }
                // Meet's waiting room is titled just "Meet".
                if t == "Meet" || t.hasPrefix("Meet ") { return ("Google Meet", "meet.google.com") }
            }
        }
        return nil
    }
}
