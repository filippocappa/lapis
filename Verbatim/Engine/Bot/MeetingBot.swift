import Foundation
import Observation
import os

/// A bot that goes into a call instead of you, on this Mac: its own Chrome opens the call link, joins as a
/// guest named `name` with the mic and camera off, waits to be let in, and from then on hears the call
/// (`audio`) and who is talking (`onHeard`, from the call's own captions). It leaves when the call ends, when
/// it's left alone, or on `leave()`. Google Meet for now.
@Observable
final class MeetingBot {
    enum State: Equatable {
        case starting, joining, waiting, inCall
        /// Over: the call ended, the bot was refused or removed, or something went wrong. The reason, for people.
        case done(String)

        var isOver: Bool { if case .done = self { true } else { false } }
    }

    let link: URL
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

    init(link: URL, name: String, chatMessage: String? = nil) {
        self.link = link
        self.name = name
        self.chatMessage = chatMessage
    }

    /// Chrome's process, to leave out of call detection.
    var chromePID: pid_t? { chrome.pid }

    static func canJoin(_ link: URL) -> Bool { link.host == "meet.google.com" }

    // MARK: Running

    /// Joins and stays until the call is over; returns then. `visible` shows the bot's Chrome window.
    func run(visible: Bool = false, headless: Bool = false) async {
        guard Self.canJoin(link) else { return finish("The bot only goes into Google Meet calls for now.") }
        do {
            chrome.onEvent = { [weak self] method, params in self?.event(method, params) }
            chrome.onClose = { [weak self] in
                guard let self, !self.state.isOver else { return }
                self.finish(self.leaving ? "The bot left the call." : "The bot's Chrome was closed.")
            }
            let d = UserDefaults.standard
            if d.bool(forKey: "botFreshProfile") { try? FileManager.default.removeItem(at: chrome.profile) }
            try await chrome.launch(visible: visible, muted: !visible, headless: headless)
            let script = try Self.script("bot-common") + "\n" + Self.script("bot-meet")
            // Debug -botBare: nothing set up before the page loads (no script, no Runtime domain), the script
            // added afterwards: to find what Meet's bot check reacts to.
            bare = d.bool(forKey: "botBare")
            if bare { lateScript = script } else { try await chrome.prepare(script: script, binding: "__verbatimBot") }
            try await chrome.navigate(Self.inEnglish(link))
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

    /// Debug: where a screenshot and the page's text go when joining fails, to see what Meet showed.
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

    /// Through Meet's join page and the waiting room. False when it didn't get in (the reason is in `state`).
    private func join() async throws -> Bool {
        var named = false, clicked: Date?
        let start = Date()
        while !leaving {
            let s = try await meet("state()") as? String ?? "loading"
            switch s {
            case "incall":
                return true
            case "prejoin":
                if let p = try await where_("continueWithout") {
                    try await pause()
                    try await chrome.click(x: p.x, y: p.y)
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                if !named, try await where_("name") == nil, let p = try await where_("guest") {
                    try await pause()
                    try await chrome.click(x: p.x, y: p.y)
                    try await Task.sleep(for: .seconds(1.5))
                    continue
                }
                if !named, let p = try await where_("name") {
                    try await pause()
                    try await chrome.click(x: p.x, y: p.y)
                    try await chrome.type(name)
                    named = true
                }
                for what in ["micOff", "cameraOff"] {
                    if let p = try await where_(what) { try await pause(); try await chrome.click(x: p.x, y: p.y) }
                }
                // Clicked and still here after a while: the click was missed, try again.
                if clicked.map({ Date().timeIntervalSince($0) > 12 }) ?? true, let p = try await where_("join") {
                    try await pause()
                    try await chrome.click(x: p.x, y: p.y)
                    clicked = Date()
                    log.notice("asked to join")
                    Task { try? await Task.sleep(for: .seconds(3)); await snapshot("asked") }
                }
            case "lobby":
                set(.waiting)
            case "denied": finish("Nobody let the bot in."); return false
            case "blocked": finish("Meet didn't let the bot join (\"You can't join this video call\")."); return false
            case "invalid": finish("Meet says the call link doesn't work."); return false
            case "signin": finish("This call only lets in people signed in to Google."); return false
            case "removed": finish("The bot was removed from the call."); return false
            case "ended": finish("The call ended."); return false
            default:
                if Date().timeIntervalSince(start) > 60, clicked == nil { finish("Meet's page didn't load."); return false }
            }
            if let p = try await where_("dialog") { try await chrome.click(x: p.x, y: p.y) }
            // Meet itself gives up on a waiting room after about 10 minutes; this is the backstop.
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
        try await captionsOn()
        _ = try await meet("watchCaptions()")
        if let message = chatMessage, !message.isEmpty { try? await say(message) }
        await snapshot("in-call")

        var lastSeenSomeone = Date()
        var tick = 0
        while !leaving {
            try await Task.sleep(for: .seconds(2))
            tick += 1
            let s = try await meet("state()") as? String ?? ""
            if s == "ended" { return finish("The call ended.") }
            if s == "removed" { return finish("The bot was removed from the call.") }
            if let p = try await where_("dialog") { try await chrome.click(x: p.x, y: p.y) }
            if tick % 5 == 0 {
                let names = try await meet("people()") as? [String] ?? []
                let others = names.filter { $0 != name && $0 != "You" }
                if !others.isEmpty { lastSeenSomeone = Date() }
                people.formUnion(others)
                try await captionsOn()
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

    /// Meet's captions name whoever is talking: turned on as soon as the bot is in, and again if they go off.
    private func captionsOn() async throws {
        guard let p = try await where_("captions") else { return }
        try await chrome.click(x: p.x, y: p.y)
        log.notice("captions on")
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
            guard name != self.name, name != "You" else { return }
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

    private func meet(_ call: String) async throws -> Any? {
        if bare { _ = try await chrome.evaluate("if (!window.__vb) { \(lateScript) }") }
        return try await chrome.evaluate("window.__vb && __vb.meet ? __vb.meet.\(call) : null")
    }

    private func where_(_ what: String) async throws -> (x: Double, y: Double)? {
        guard let p = try await meet("where('\(what)')") as? [String: Any],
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

    /// Meet in English (`hl=en`), whatever the bot's Chrome would pick: the bot reads Meet's English labels.
    static func inEnglish(_ link: URL) -> URL {
        guard var c = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return link }
        var items = (c.queryItems ?? []).filter { $0.name != "hl" }
        items.append(URLQueryItem(name: "hl", value: "en"))
        c.queryItems = items
        return c.url ?? link
    }
}
