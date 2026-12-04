import Foundation
import Observation
import os

/// A bot that goes into a call instead of you, on this Mac: its own Chrome opens the call link, joins as a
/// guest named `name` with the mic and camera off, waits to be let in, and from then on hears the call
/// (`audio`) and who is talking (`onHeard`: Meet's captions, or the speaker shown by Zoom and Teams). It leaves
/// when the call ends, when it's left alone, or on `leave()`.
///
/// What's particular to each service is in its page script (Resources/Bot/bot-<service>.js), which answers the
/// same questions for all of them: what the page is showing (`state`), where to click (`where`), what to click
/// before joining and once in (`prejoin`, `setup`), who's there (`people`) and who's talking (`watchSpeakers`).
@Observable
final class MeetingBot {
    enum Platform: String {
        case meet, zoom, teams

        init?(_ link: URL) {
            let host = link.host?.lowercased() ?? ""
            if host == "meet.google.com" { self = .meet }
            else if host == "zoom.us" || host.hasSuffix(".zoom.us") { self = .zoom }
            else if ["teams.microsoft.com", "teams.live.com", "teams.microsoft.us", "teams.cloud.microsoft"].contains(host)
                        || host.hasSuffix(".teams.microsoft.com") { self = .teams }
            else { return nil }
        }

        /// The web service, for its logo and for how its speakers are read in the notes.
        var service: String {
            switch self {
            case .meet: "meet.google.com"
            case .zoom: "zoom.us"
            case .teams: "teams.microsoft.com"
            }
        }

        var name: String {
            switch self {
            case .meet: "Google Meet"
            case .zoom: "Zoom"
            case .teams: "Teams"
            }
        }
    }

    enum State: Equatable {
        case starting, joining, waiting, inCall
        /// Over: the call ended, the bot was refused or removed, or something went wrong. The reason, for people.
        case done(String)

        var isOver: Bool { if case .done = self { true } else { false } }
    }

    let link: URL
    let platform: Platform
    let name: String
    let chatMessage: String?
    private(set) var state: State = .starting
    /// When the bot was let in: the recording's time 0.
    private(set) var joinedAt: Date?
    /// Everyone seen in the call (not the bot), by the name the call shows.
    private(set) var people: Set<String> = []
    let audio = BotAudio()

    /// A person talking, at a time in `audio` (seconds).
    @ObservationIgnored var onHeard: ((String, Double) -> Void)?
    @ObservationIgnored var onState: ((State) -> Void)?

    @ObservationIgnored private let chrome = ChromeDevTools()
    @ObservationIgnored private let log = Logger(subsystem: AppInfo.bundleID, category: "bot")
    @ObservationIgnored private var leaving = false
    @ObservationIgnored private var bare = false
    @ObservationIgnored private var lateScript = ""

    @ObservationIgnored private var lastAudio = Date()

    /// Leave after this long alone in the call, or this long in all.
    static let aloneLimit: TimeInterval = 120
    static let longest: TimeInterval = 4 * 3600

    /// nil when `link` isn't a call the bot can go to (see `canJoin`).
    init?(link: URL, name: String, chatMessage: String? = nil) {
        guard let platform = Platform(link) else { return nil }
        self.link = link
        self.platform = platform
        self.name = Self.shown(name, on: platform)
        self.chatMessage = chatMessage
    }

    /// Chrome's process, to leave out of call detection.
    var chromePID: pid_t? { chrome.pid }

    static func canJoin(_ link: URL) -> Bool { Platform(link) != nil }

    /// The name as the service will take it. Teams only allows letters, digits, spaces and - ' . _ @ (Join
    /// stays greyed out otherwise): "Verbatim (Filippo)" goes in as "Verbatim - Filippo".
    static func shown(_ name: String, on platform: Platform) -> String {
        guard platform == .teams else { return name }
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " -'._@"))
        var s = name.replacingOccurrences(of: " (", with: " - ").replacingOccurrences(of: "(", with: "- ")
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter { allowed.contains($0) }))
        while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return s.isEmpty ? "Verbatim" : s
    }

    // MARK: Running

    /// Joins and stays until the call is over; returns then. `visible` shows the bot's Chrome window.
    func run(visible: Bool = false, headless: Bool = false) async {
        do {
            chrome.onEvent = { [weak self] method, params in self?.event(method, params) }
            chrome.onClose = { [weak self] in
                guard let self, !self.state.isOver else { return }
                self.finish(self.leaving ? "The bot left the call." : "The bot's Chrome was closed.")
            }
            let d = UserDefaults.standard
            if d.bool(forKey: "botFreshProfile") { try? FileManager.default.removeItem(at: chrome.profile) }
            try await chrome.launch(visible: visible, muted: !visible, headless: headless)
            let script = try Self.script("bot-common") + "\n" + Self.script("bot-\(platform.rawValue)")
            // Debug -botBare: nothing set up before the page loads (no script, no Runtime domain), the script
            // added afterwards: to find what Meet's bot check reacts to.
            bare = d.bool(forKey: "botBare")
            if bare { lateScript = script } else { try await chrome.prepare(script: script, binding: "__verbatimBot") }
            try await chrome.navigate(Self.joinLink(link, platform))
            set(.joining)
            guard try await join() else { await snapshot("join-failed"); return close() }
            try await inCall()
        } catch {
            if !state.isOver { finish(leaving ? "The bot left the call." : error.localizedDescription) }
        }
        close()
    }

    /// Leaves the call (from the app's Stop). `run` returns soon after.
    func leave() {
        guard !leaving, !state.isOver else { return }
        leaving = true
        log.notice("leaving")
        Task {
            if let p = try? await where_("leave") { try? await chrome.click(x: p.x, y: p.y) }
            try? await Task.sleep(for: .seconds(1))
            // Zoom and Teams ask again ("Leave meeting").
            if let p = try? await where_("leaveConfirm") { try? await chrome.click(x: p.x, y: p.y); try? await Task.sleep(for: .seconds(1)) }
            if !state.isOver { finish("The bot left the call.") }
            close()
        }
    }

    private func close() { chrome.close() }

    private func set(_ s: State) {
        guard state != s, !state.isOver else { return }
        state = s
        log.notice("state: \(String(describing: s), privacy: .public)")
        onState?(s)
    }

    private func finish(_ reason: String) { set(.done(reason)) }

    /// Debug: where a screenshot and the page's text go when joining fails, to see what the page showed.
    @ObservationIgnored var debugFolder: URL?

    private func snapshot(_ label: String) async {
        guard let folder = debugFolder else { return }
        if let r = try? await chrome.send("Page.captureScreenshot", ["format": "png"]),
           let b64 = r["data"] as? String, let png = Data(base64Encoded: b64) {
            try? png.write(to: folder.appending(path: "\(label).png"))
        }
        let text = (try? await chrome.evaluate("location.href + '\\n\\n' + (document.body ? document.body.innerText : '')")) as? String
        try? (text ?? "").write(to: folder.appending(path: "\(label).txt"), atomically: true, encoding: .utf8)
    }

    // MARK: Joining

    /// Through the join page and the waiting room. False when it didn't get in (the reason is in `state`).
    /// The page script lists what to do on the join page, in order (`prejoin`): "step" clicks move to
    /// another screen ("Continue as guest"), "name" is the field to type the bot's name in, "toggle" the mic
    /// and camera buttons, "join" the button that asks to join (clicked again if nothing happens).
    private func join() async throws -> Bool {
        var named = false, clicked: Date?
        // A step that stays on screen after three clicks isn't moving anything: past it.
        var stepClicks: [String: Int] = [:]
        let start = Date()
        while !leaving {
            let s = try await page("state()") as? String ?? "loading"
            switch s {
            case "incall":
                return true
            case "prejoin":
                let steps = try await page("prejoin") as? [[String]] ?? []
                for step in steps where step.count == 2 {
                    let (what, kind) = (step[0], step[1])
                    if kind == "name", named { continue }
                    if kind == "step", stepClicks[what, default: 0] >= 3 { continue }
                    // Clicked and still here after a while: the click was missed, try again.
                    if kind == "join", let c = clicked, Date().timeIntervalSince(c) < 12 { continue }
                    guard let p = try await where_(what) else { continue }
                    try await pause()
                    try await chrome.click(x: p.x, y: p.y)
                    if kind == "step" { stepClicks[what, default: 0] += 1; try await Task.sleep(for: .seconds(1.5)); break }
                    if kind == "name" {
                        try await chrome.clearField()
                        try await chrome.type(name)
                        named = true
                    }
                    if kind == "join" {
                        clicked = Date()
                        log.notice("asked to join")
                        Task { try? await Task.sleep(for: .seconds(3)); await snapshot("asked") }
                    }
                }
            case "lobby":
                set(.waiting)
            case "denied": finish("Nobody let the bot in."); return false
            case "blocked": finish("\(platform.name) didn't let the bot join."); return false
            case "invalid": finish("\(platform.name) says the call link doesn't work."); return false
            case "signin": finish(platform == .meet ? "This call only lets in people signed in to Google." : "This call only lets in people who are signed in."); return false
            case "passcode": finish("This Zoom call asks for a passcode: use the invite link that has it."); return false
            case "notStarted":
                // Zoom: the host hasn't started it. The page waits and joins by itself when they do.
                set(.waiting)
            case "removed": finish("The bot was removed from the call."); return false
            case "ended": finish("The call ended."); return false
            default:
                if Date().timeIntervalSince(start) > 60, clicked == nil { finish("\(platform.name)'s page didn't load."); return false }
            }
            if let p = try await where_("dialog") { try await chrome.click(x: p.x, y: p.y) }
            // The services give up on a waiting room after 10–15 minutes; this is the backstop.
            if Date().timeIntervalSince(start) > 20 * 60 { finish("Nobody let the bot in."); return false }
            try await Task.sleep(for: .seconds(1))
        }
        return false
    }

    // MARK: In the call

    private func inCall() async throws {
        _ = try await chrome.evaluate("__vb.startCapture()")
        joinedAt = Date()
        lastAudio = Date()
        set(.inCall)
        try await Task.sleep(for: .seconds(2))
        if let p = try await where_("dialog") { try await chrome.click(x: p.x, y: p.y) }
        try await setUp()
        _ = try await page("watchSpeakers()")
        if let message = chatMessage, !message.isEmpty { try? await say(message) }
        await snapshot("in-call")

        var lastSeenSomeone = Date()
        var tick = 0
        while !leaving {
            try await Task.sleep(for: .seconds(2))
            tick += 1
            let s = try await page("state()") as? String ?? ""
            if s == "ended" { return finish("The call ended.") }
            if s == "removed" { return finish("The bot was removed from the call.") }
            if let p = try await where_("dialog") { try await chrome.click(x: p.x, y: p.y) }
            if tick % 5 == 0 {
                let names = try await page("people()") as? [String] ?? []
                let others = names.filter { $0 != name && $0 != "You" && !$0.hasPrefix(name + " (") }
                if !others.isEmpty { lastSeenSomeone = Date() }
                people.formUnion(others)
                try await setUp()
            }
            if Date().timeIntervalSince(lastSeenSomeone) > Self.aloneLimit {
                log.notice("alone in the call, leaving")
                leave()
                return finish("Everyone else left.")
            }
            if let j = joinedAt, Date().timeIntervalSince(j) > Self.longest { leave(); return finish("The bot left after 4 hours.") }
            if Date().timeIntervalSince(lastAudio) > 20 { log.error("no audio from the page for 20 s") ; lastAudio = Date() }
        }
    }

    /// What the page script says to click once in (`setup`): Meet's captions, Zoom's "Join Audio by Computer"…
    /// Right after joining, and again every 10 s in case it went off.
    private func setUp() async throws {
        let steps = try await page("setup") as? [String] ?? []
        for what in steps {
            guard let p = try await where_(what) else { continue }
            try await chrome.click(x: p.x, y: p.y)
            log.notice("in the call: \(what, privacy: .public)")
            try await Task.sleep(for: .seconds(1))
        }
    }

    /// Says `message` in the call's chat: who the bot is and that it records.
    private func say(_ message: String) async throws {
        guard let open = try await where_("chat") else { return }
        try await chrome.click(x: open.x, y: open.y)
        try await Task.sleep(for: .seconds(1.5))
        guard let box = try await where_("chatBox") else { return }
        try await chrome.click(x: box.x, y: box.y)
        try await chrome.type(message)
        try await chrome.pressEnter()
        try await Task.sleep(for: .seconds(1))
        // Close the panel again.
        if let p = try await where_("chat") { try await chrome.click(x: p.x, y: p.y) }
        log.notice("said hello in the chat")
    }

    // MARK: The page

    private func event(_ method: String, _ params: [String: Any]) {
        guard method == "Runtime.bindingCalled", params["name"] as? String == "__verbatimBot",
              let payload = params["payload"] as? String,
              let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return }
        switch json["t"] as? String {
        case "audio":
            guard let frame = json["frame"] as? Int, let b64 = json["data"] as? String,
                  let samples = Self.samples(base64: b64) else { return }
            audio.add(samples, at: frame)
            lastAudio = Date()
        case "speaking":
            guard let name = json["name"] as? String, let at = json["at"] as? Double else { return }
            guard name != self.name, name != "You", !name.hasPrefix(self.name + " (") else { return }
            people.insert(name)
            onHeard?(name, at)
        case "captionsMissing":
            log.notice("captions box missing")
        case "log":
            log.notice("page: \(json["m"] as? String ?? "", privacy: .public)")
        default: break
        }
    }

    /// The page's Float32 samples, sent as base64.
    static func samples(base64: String) -> [Float]? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        var samples = [Float](repeating: 0, count: data.count / 4)
        samples.withUnsafeMutableBytes { _ = data.copyBytes(to: $0) }
        return samples
    }

    /// `call` on the page script's object for this service (`__vb.call`).
    private func page(_ call: String) async throws -> Any? {
        if bare { _ = try await chrome.evaluate("if (!window.__vb) { \(lateScript) }") }
        return try await chrome.evaluate("window.__vb && __vb.call ? __vb.call.\(call) : null")
    }

    private func where_(_ what: String) async throws -> (x: Double, y: Double)? {
        guard let p = try await page("where('\(what)')") as? [String: Any],
              let x = p["x"] as? Double, let y = p["y"] as? Double else { return nil }
        return (x, y)
    }

    /// A person's pause before a click.
    private func pause() async throws { try await Task.sleep(for: .milliseconds(Int.random(in: 400...1100))) }

    private static func script(_ name: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
            throw ChromeDevTools.Failure.protocolError("\(name).js is missing from the app")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Where to send the bot's Chrome for `link`: the service's join page in the browser, in English (the page
    /// scripts read English labels).
    static func joinLink(_ link: URL, _ platform: Platform) -> URL {
        switch platform {
        case .meet: return inEnglish(link)
        case .zoom: return zoomWebLink(link)
        case .teams: return teamsWebLink(link)
        }
    }

    /// Meet in English (`hl=en`), whatever the bot's Chrome would pick: the bot reads Meet's English labels.
    static func inEnglish(_ link: URL) -> URL {
        guard var c = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return link }
        var items = (c.queryItems ?? []).filter { $0.name != "hl" }
        items.append(URLQueryItem(name: "hl", value: "en"))
        c.queryItems = items
        return c.url ?? link
    }

    /// Zoom's web client for a meeting link, which needs no Zoom app: zoom.us/j/123?pwd=… →
    /// app.zoom.us/wc/123/join?pwd=… Other links (a personal /my/ link, events) go as they are: their page
    /// offers "Join from your browser".
    static func zoomWebLink(_ link: URL) -> URL {
        guard let c = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return link }
        let parts = c.path.split(separator: "/")
        guard parts.count >= 2, parts[0] == "j" || parts[0] == "s", parts[1].allSatisfy(\.isNumber) else { return link }
        var web = URLComponents()
        web.scheme = "https"
        web.host = "app.zoom.us"
        web.path = "/wc/\(parts[1])/join"
        if let pwd = c.queryItems?.first(where: { $0.name == "pwd" }) { web.queryItems = [pwd] }
        return web.url ?? link
    }

    /// Teams goes as it is: its page offers to "Continue on this browser".
    static func teamsWebLink(_ link: URL) -> URL { link }
}
