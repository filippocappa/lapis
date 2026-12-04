import AppKit
import os

/// A Google Chrome of the bot's own, driven over the DevTools protocol: the installed Chrome, started with a
/// profile of its own (so the person's Chrome, tabs and accounts are never touched) and a debugging port only
/// this Mac can reach. No Node, no Playwright: one WebSocket to the page.
///
/// Why Chrome and not a WKWebView: Meet, Teams and Zoom are made for it, every open-source bot runs it, and
/// WebKit has open bugs with remote WebRTC audio (Dec 2026 research in docs/meeting-bot-plan.md).
final class ChromeDevTools {
    enum Failure: LocalizedError {
        case noChrome, didntStart, noPage, closed, protocolError(String)
        var errorDescription: String? {
            switch self {
            case .noChrome: "The bot needs Google Chrome. Install it from google.com/chrome."
            case .didntStart: "Chrome for the bot didn't start."
            case .noPage: "Chrome for the bot has no page to open the call in."
            case .closed: "Chrome for the bot was closed."
            case .protocolError(let m): "Chrome: \(m)"
            }
        }
    }

    private let log = Logger(subsystem: "com.verbatim", category: "bot")
    /// The bot's profile, kept between calls: cookies Meet sets, and later a Google account if one is linked.
    let profile: URL
    private(set) var process: Process?
    private var socket: URLSessionWebSocketTask?
    private var reader: Task<Void, Never>?
    private var nextID = 0
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    /// Each event the page sends (`Runtime.bindingCalled`, `Inspector.detached`…), on the main actor.
    var onEvent: ((String, [String: Any]) -> Void)?
    /// Chrome went away: quit, crashed, or its window was closed.
    var onClose: (() -> Void)?

    init(profile: URL = URL.applicationSupportDirectory.appending(path: "Verbatim/Bot Chrome")) {
        self.profile = profile
    }

    static var chromeApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") }

    var pid: pid_t? { process.map { $0.processIdentifier } }

    // MARK: Start and stop

    /// Starts Chrome on a blank page and connects to it. `visible` puts its window on screen (to watch the bot);
    /// otherwise it sits off screen: not minimised, which would slow the page down. `muted` keeps the call out
    /// of the speakers; the bot hears it inside the page either way.
    func launch(visible: Bool, muted: Bool, headless: Bool = false) async throws {
        guard let app = Self.chromeApp else { throw Failure.noChrome }
        let binary = app.appending(path: "Contents/MacOS/Google Chrome")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        closeLeftover()
        let portFile = profile.appending(path: "DevToolsActivePort")
        try? FileManager.default.removeItem(at: portFile)

        var args = [
            "--user-data-dir=\(profile.path)",
            "--remote-debugging-port=0",
            "--no-first-run", "--no-default-browser-check",
            // A new profile would otherwise ask for the login keychain ("Chrome Safe Storage").
            "--use-mock-keychain", "--password-store=basic",
            // Meet's buttons are found by their English labels.
            "--accept-lang=en-US,en", "--lang=en-US",
            "--autoplay-policy=no-user-gesture-required",
            "--disable-blink-features=AutomationControlled",
            // A window nobody looks at is slowed down by Chrome and macOS: keep the call running at full speed.
            "--disable-backgrounding-occluded-windows", "--disable-renderer-backgrounding",
            "--disable-background-timer-throttling",
            "--disable-features=Translate,MediaRouter,DialMediaRouteProvider,GlobalMediaControls",
            "--window-size=960,720",
        ]
        // Headless has no window and no Dock icon, but Meet can tell and may refuse or serve another page
        // (every open-source bot runs a real window for that reason): tried with -botHeadless.
        if headless { args.append("--headless=new") } else if !visible { args.append("--window-position=-3000,-3000") }
        if muted { args.append("--mute-audio") }
        args.append("about:blank")

        let p = Process()
        p.executableURL = binary
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.closed() }
        }
        try p.run()
        process = p
        log.notice("chrome started, pid \(p.processIdentifier)")

        // Chrome writes the port it picked into the profile.
        var port: Int?
        for _ in 0..<100 {
            if let text = try? String(contentsOf: portFile, encoding: .utf8),
               let first = text.split(separator: "\n").first, let n = Int(first) { port = n; break }
            try await Task.sleep(for: .milliseconds(150))
        }
        guard let port else { close(); throw Failure.didntStart }

        var pageSocket: URL?
        for _ in 0..<40 {
            if let page = try? await firstPage(port: port) { pageSocket = page; break }
            try await Task.sleep(for: .milliseconds(250))
        }
        guard let pageSocket else { close(); throw Failure.noPage }
        let task = URLSession.shared.webSocketTask(with: pageSocket)
        task.maximumMessageSize = 64 << 20
        task.resume()
        socket = task
        reader = Task { [weak self] in await self?.read(task) }
    }

    /// The bot's Chrome on screen and not driven at all, on Google's sign-in page: you sign the bot in to its
    /// Google account once, and the profile keeps it for every call. Not driven because Google refuses to sign
    /// in a browser under DevTools control ("This browser or app may not be secure"), and since Nov 2026 Meet
    /// refuses automated guests that aren't signed in ("You can't join this video call").
    /// Same keychain flags as `launch`, or the saved sign-in couldn't be read back.
    static func openForSignIn(profile: URL = ChromeDevTools().profile) throws {
        guard let app = chromeApp else { throw Failure.noChrome }
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = app.appending(path: "Contents/MacOS/Google Chrome")
        p.arguments = ["--user-data-dir=\(profile.path)", "--no-first-run", "--no-default-browser-check",
                       "--use-mock-keychain", "--password-store=basic", "--accept-lang=en-US,en", "--lang=en-US",
                       "https://accounts.google.com/ServiceLogin?continue=https://meet.google.com/&hl=en"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    /// The Google account signed in to the bot's Chrome ("Verbatim Bot <bot@gmail.com>"), from the profile's
    /// own preferences; nil when none is.
    static func signedInAccount(profile: URL = ChromeDevTools().profile) -> String? {
        guard let data = try? Data(contentsOf: profile.appending(path: "Default/Preferences")),
              let prefs = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = prefs["account_info"] as? [[String: Any]],
              let first = accounts.first(where: { ($0["email"] as? String)?.isEmpty == false }),
              let email = first["email"] as? String else { return nil }
        let name = (first["full_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return name.map { "\($0) <\(email)>" } ?? email
    }

    /// Closes Chrome and the connection. Safe to call twice.
    func close() {
        reader?.cancel(); reader = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        if let p = process, p.isRunning { p.terminate() }
        process = nil
        fail(Failure.closed)
    }

    /// A Chrome left running with the bot's profile (Verbatim quit mid-call) would take the new launch over
    /// and exit at once: close it first. Chrome names its lock "host-pid".
    private func closeLeftover() {
        let lock = profile.appending(path: "SingletonLock")
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: lock.path),
              let pid = Int32(target.split(separator: "-").last ?? "") else { return }
        if kill(pid, 0) == 0 {
            log.notice("closing a bot chrome left from before, pid \(pid)")
            kill(pid, SIGTERM)
            for _ in 0..<20 where kill(pid, 0) == 0 { usleep(100_000) }
        }
        try? FileManager.default.removeItem(at: lock)
    }

    private func closed() {
        guard process != nil else { return }
        log.notice("chrome went away")
        process = nil
        reader?.cancel(); reader = nil
        socket = nil
        fail(Failure.closed)
        onClose?()
    }

    private func firstPage(port: Int) async throws -> URL? {
        let url = URL(string: "http://127.0.0.1:\(port)/json/list")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        let page = list.first { $0["type"] as? String == "page" }
        return (page?["webSocketDebuggerUrl"] as? String).flatMap(URL.init(string:))
    }

    // MARK: Protocol

    private func read(_ task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            guard let message = try? await task.receive() else { break }
            let data: Data
            switch message {
            case .string(let s): data = Data(s.utf8)
            case .data(let d): data = d
            @unknown default: continue
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let id = json["id"] as? Int, let waiter = waiting.removeValue(forKey: id) {
                if let error = json["error"] as? [String: Any] {
                    waiter.resume(throwing: Failure.protocolError(error["message"] as? String ?? "error"))
                } else {
                    let result = (try? JSONSerialization.data(withJSONObject: json["result"] ?? [String: Any]())) ?? Data("{}".utf8)
                    waiter.resume(returning: result)
                }
            } else if let method = json["method"] as? String {
                onEvent?(method, json["params"] as? [String: Any] ?? [:])
            }
        }
        if socket === task { closed() }
    }

    private func fail(_ error: Error) {
        let all = waiting
        waiting = [:]
        for (_, w) in all { w.resume(throwing: error) }
    }

    /// One DevTools command; its result.
    @discardableResult
    func send(_ method: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        guard let socket else { throw Failure.closed }
        nextID += 1
        let id = nextID
        let body = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        let result: Data = try await withCheckedThrowingContinuation { c in
            waiting[id] = c
            socket.send(.string(String(decoding: body, as: UTF8.self))) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.waiting.removeValue(forKey: id)?.resume(throwing: error) }
            }
        }
        return (try? JSONSerialization.jsonObject(with: result) as? [String: Any]) ?? [:]
    }

    /// Runs `js` in the page and returns its value (awaited if it's a promise). Nil for undefined.
    func evaluate(_ js: String) async throws -> Any? {
        let r = try await send("Runtime.evaluate", ["expression": js, "returnByValue": true, "awaitPromise": true])
        if let e = r["exceptionDetails"] as? [String: Any] {
            let text = ((e["exception"] as? [String: Any])?["description"] as? String) ?? e["text"] as? String ?? "exception"
            throw Failure.protocolError(text)
        }
        return (r["result"] as? [String: Any])?["value"]
    }

    /// Sets the page up before anything loads: `script` runs first in every page and frame, and `binding`
    /// becomes a function the page calls to hand strings to `onEvent`.
    func prepare(script: String, binding: String) async throws {
        try await send("Page.enable")
        try await send("Runtime.enable")
        // Meet's page rules would refuse the audio worklet the script loads from a blob.
        try await send("Page.setBypassCSP", ["enabled": true])
        try await send("Runtime.addBinding", ["name": binding])
        try await send("Page.addScriptToEvaluateOnNewDocument", ["source": script])
    }

    func navigate(_ url: URL) async throws {
        try await send("Page.navigate", ["url": url.absoluteString])
    }

    // MARK: Input, as a person's (trusted) clicks and typing

    func click(x: Double, y: Double) async throws {
        try await send("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": x, "y": y])
        try await Task.sleep(for: .milliseconds(Int.random(in: 60...160)))
        try await send("Input.dispatchMouseEvent", ["type": "mousePressed", "x": x, "y": y, "button": "left", "clickCount": 1])
        try await Task.sleep(for: .milliseconds(Int.random(in: 50...120)))
        try await send("Input.dispatchMouseEvent", ["type": "mouseReleased", "x": x, "y": y, "button": "left", "clickCount": 1])
    }

    /// Types `text` a few letters at a time, at the speed of someone typing.
    func type(_ text: String) async throws {
        var rest = Substring(text)
        while !rest.isEmpty {
            let n = min(Int.random(in: 1...3), rest.count)
            try await send("Input.insertText", ["text": String(rest.prefix(n))])
            rest = rest.dropFirst(n)
            try await Task.sleep(for: .milliseconds(Int.random(in: 60...180)))
        }
    }

    /// Empties the focused text field (a name already filled in): select all, then delete.
    func clearField() async throws {
        let a: [String: Any] = ["key": "a", "code": "KeyA", "windowsVirtualKeyCode": 65, "modifiers": 4, "commands": ["selectAll"]]
        try await send("Input.dispatchKeyEvent", a.merging(["type": "rawKeyDown"]) { $1 })
        try await send("Input.dispatchKeyEvent", a.merging(["type": "keyUp"]) { $1 })
        let del: [String: Any] = ["key": "Backspace", "code": "Backspace", "windowsVirtualKeyCode": 8]
        try await send("Input.dispatchKeyEvent", del.merging(["type": "rawKeyDown"]) { $1 })
        try await send("Input.dispatchKeyEvent", del.merging(["type": "keyUp"]) { $1 })
    }

    func pressEnter() async throws {
        let key: [String: Any] = ["key": "Enter", "code": "Enter", "windowsVirtualKeyCode": 13, "nativeVirtualKeyCode": 13]
        try await send("Input.dispatchKeyEvent", key.merging(["type": "keyDown", "text": "\r"]) { $1 })
        try await send("Input.dispatchKeyEvent", key.merging(["type": "keyUp"]) { $1 })
    }
}
