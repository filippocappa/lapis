import AppKit
import ApplicationServices

/// The names shown on the video tiles of a call, read through Accessibility (which Verbatim already has).
/// Google Meet in the browser (tested in Safari, Nov 2026): each person's name is plain text on their tile;
/// the controls, captions and panels are labelled groups, so they're skipped.
/// The Zoom app (tested Dec 2026, Zoom 6, English): each tile is a tab group titled
/// "Marco Rossi, Computer audio unmuted, Video on", and the first one is whoever is talking.
@MainActor
enum CallPeople {
    /// The people on screen in the call, without you. Empty if the window can't be read.
    static func names(in call: MeetingWatcher.Call) -> [String] {
        if isZoom(call) { return zoomNames(in: call) }
        guard call.service == "meet.google.com" else { return [] }
        var found: [String] = []
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: call.app.bundleID) {
            let app = AXUIElementCreateApplication(running.processIdentifier)
            // A busy browser can stall Accessibility calls for seconds: give up quickly.
            AXUIElementSetMessagingTimeout(app, 0.3)
            for window in (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                guard let title = value(window, kAXTitleAttribute) as? String, title.hasPrefix("Meet") else { continue }
                var budget = 4000
                for area in webAreas(window, budget: &budget) {
                    var texts: [String] = []
                    collect(area, into: &texts, budget: &budget)
                    for t in texts {
                        if let name = clean(t), !found.contains(name) { found.append(name) }
                    }
                }
            }
        }
        return found
    }

    // MARK: Zoom

    struct ZoomTile: Equatable {
        let name: String
        /// Their mic is on. True when the tile doesn't say (a Zoom in another language).
        let unmuted: Bool
        /// Your own tile.
        let isYou: Bool
    }

    static func isZoom(_ call: MeetingWatcher.Call) -> Bool { call.app.bundleID == "us.zoom.xos" }

    /// The tiles in Zoom's meeting window, in order, yours included. Anything that isn't a name is left out.
    static func zoomTiles(in call: MeetingWatcher.Call) -> [ZoomTile] {
        var tiles: [ZoomTile] = []
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: call.app.bundleID) {
            let app = AXUIElementCreateApplication(running.processIdentifier)
            // A busy Zoom mustn't hold up the main thread.
            AXUIElementSetMessagingTimeout(app, 0.3)
            for window in (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                // The tiles are direct children of the meeting window; other windows (chat, settings) have none.
                for c in children(window) where value(c, kAXRoleAttribute) as? String == "AXTabGroup" {
                    guard let title = (value(c, kAXTitleAttribute) as? String) ?? (value(c, kAXDescriptionAttribute) as? String),
                          let first = title.split(separator: ",").first else { continue }
                    let raw = first.trimmingCharacters(in: .whitespaces)
                    let you = isYou(raw)
                    guard let name = you ? raw : clean(raw) else { continue }
                    let lower = title.lowercased()
                    let muted = lower.contains("audio muted") || lower.contains("no audio")
                    tiles.append(ZoomTile(name: name, unmuted: !muted, isYou: you))
                }
            }
        }
        return tiles
    }

    /// Whoever is talking, when Zoom is in speaker view: the big tile comes first and the same person shows again
    /// in the strip of small tiles (or there's no strip). In gallery view the first tile is just the first
    /// person, so that gives nil, as does you talking: a wrong name is worse than none.
    static func zoomSpeaker(in call: MeetingWatcher.Call) -> ZoomTile? {
        let tiles = zoomTiles(in: call)
        guard let first = tiles.first, !first.isYou,
              tiles.count == 1 || tiles.dropFirst().contains(where: { $0.name == first.name }) else { return nil }
        return first
    }

    /// The names on the tiles, plus the participants list when it's open ("Marco Rossi (Host)", "Filippo (me)").
    private static func zoomNames(in call: MeetingWatcher.Call) -> [String] {
        var found: [String] = []
        for tile in zoomTiles(in: call) where !tile.isYou && !found.contains(tile.name) { found.append(tile.name) }
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: call.app.bundleID) {
            let app = AXUIElementCreateApplication(running.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.3)
            for window in (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                var budget = 2000
                for outline in outlines(window, budget: &budget) {
                    var texts: [String] = []
                    var inner = 400
                    allText(outline, into: &texts, budget: &inner)
                    // "(me)" has to go before clean(), which keeps what's before the bracket.
                    for t in texts where !t.contains("(me)") && !t.contains("(io)") {
                        if let name = clean(t), !found.contains(name) { found.append(name) }
                    }
                }
            }
        }
        return found
    }

    private static func outlines(_ e: AXUIElement, budget: inout Int) -> [AXUIElement] {
        budget -= 1
        guard budget > 0 else { return [] }
        if value(e, kAXRoleAttribute) as? String == "AXOutline" { return [e] }
        var out: [AXUIElement] = []
        for c in children(e) { out += outlines(c, budget: &budget) }
        return out
    }

    private static func allText(_ e: AXUIElement, into texts: inout [String], budget: inout Int) {
        budget -= 1
        guard budget > 0 else { return }
        for c in children(e) {
            if value(c, kAXRoleAttribute) as? String == "AXStaticText", let v = value(c, kAXValueAttribute) as? String { texts.append(v) }
            else { allText(c, into: &texts, budget: &budget) }
        }
    }

    // MARK: Captions

    /// Meet's captions box, when captions are on: "test" then what they said, "You" then what you said…
    /// Found by its label (English and Italian Meet) or its class.
    static func captionsBox(in call: MeetingWatcher.Call) -> AXUIElement? {
        guard call.service == "meet.google.com" else { return nil }
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: call.app.bundleID) {
            let app = AXUIElementCreateApplication(running.processIdentifier)
            // A busy browser can stall Accessibility calls for seconds: give up quickly.
            AXUIElementSetMessagingTimeout(app, 0.3)
            for window in (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                guard let title = value(window, kAXTitleAttribute) as? String, title.hasPrefix("Meet") else { continue }
                var budget = 4000
                for area in webAreas(window, budget: &budget) {
                    if let box = findCaptions(area, budget: &budget) { return box }
                }
            }
        }
        return nil
    }

    private static func findCaptions(_ e: AXUIElement, budget: inout Int) -> AXUIElement? {
        budget -= 1
        guard budget > 0 else { return nil }
        for c in children(e) where value(c, kAXRoleAttribute) as? String == "AXGroup" {
            let label = value(c, kAXDescriptionAttribute) as? String ?? ""
            let classes = value(c, "AXDOMClassList") as? [String] ?? []
            if ["Captions", "Sottotitoli"].contains(label) || classes.contains("vNKgIf") { return c }
            if label.isEmpty, let box = findCaptions(c, budget: &budget) { return box }
        }
        return nil
    }

    /// The last thing each person said in the captions box, by the name Meet shows ("You" for you).
    /// nil when the box is gone.
    static func captions(_ box: AXUIElement) -> [String: String]? {
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(box, kAXChildrenAttribute as CFString, &kids) == .success,
              let list = kids as? [AXUIElement] else { return nil }
        let texts = list.map { group -> String in
            var all: [String] = []
            var budget = 50
            collect(group, into: &all, budget: &budget)
            return all.joined(separator: " ")
        }
        var said: [String: String] = [:]
        var i = 0
        while i + 1 < texts.count {
            if !texts[i].isEmpty { said[texts[i]] = texts[i + 1] }
            i += 2
        }
        return said
    }

    private static func value(_ e: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attribute as CFString, &v) == .success ? v : nil
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        value(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func webAreas(_ e: AXUIElement, budget: inout Int) -> [AXUIElement] {
        budget -= 1
        guard budget > 0 else { return [] }
        if value(e, kAXRoleAttribute) as? String == "AXWebArea" { return [e] }
        var out: [AXUIElement] = []
        for c in children(e) { out += webAreas(c, budget: &budget) }
        return out
    }

    /// Plain text that isn't inside a labelled part of the page (call controls, captions, side panel…).
    private static func collect(_ e: AXUIElement, into texts: inout [String], budget: inout Int) {
        budget -= 1
        guard budget > 0 else { return }
        for c in children(e) {
            let role = value(c, kAXRoleAttribute) as? String ?? ""
            if role == "AXStaticText" {
                if let v = value(c, kAXValueAttribute) as? String { texts.append(v) }
                continue
            }
            guard role == "AXGroup" else { continue }
            let label = (value(c, kAXDescriptionAttribute) as? String ?? "") + (value(c, kAXTitleAttribute) as? String ?? "")
            if label.isEmpty { collect(c, into: &texts, budget: &budget) }
        }
    }

    /// "Marco Rossi" from a tile, or nil for anything that isn't a name ("9:50", "Your microphone is off.").
    static func clean(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Marco Rossi (Presentation)" when sharing the screen.
        if let paren = t.firstIndex(of: "(") { t = t[..<paren].trimmingCharacters(in: .whitespaces) }
        let words = t.split(separator: " ")
        guard (1...5).contains(words.count), (2...60).contains(t.count),
              !t.contains(where: { $0.isNumber || ".!?:,;@/|".contains($0) }),
              // "protected by reCAPTCHA": a name of several words starts with a capital.
              words.count == 1 || words[0].first?.isUppercase == true,
              !["you", "am", "pm", "me", "tu", "io"].contains(t.lowercased()),
              !isYou(t)
        else { return nil }
        return t
    }

    /// Your own tile: the Mac's user name ("Filippo Cappa"), or just its first name. A typo in the name
    /// you gave the call ("Filippo Capap") still counts: same first name, surname off by two letters at most.
    private static func isYou(_ name: String) -> Bool {
        let full = NSFullUserName().lowercased().split(separator: " ").map(String.init)
        let n = name.lowercased().split(separator: " ").map(String.init)
        guard let first = full.first, n.first == first else { return false }
        if n.count == 1 || n == full { return true }
        guard full.count >= 2, n.count == full.count else { return false }
        return zip(n.dropFirst(), full.dropFirst()).allSatisfy { a, b in a == b || (a.count >= 4 && distance(a, b) <= 2) }
    }

    /// Letters to add, remove or change to turn one word into the other.
    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var prev = row[0]
            row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count]
    }
}
