import Foundation

/// A round number reached: words said, dictations, days in a row, hours saved, a fast dictation. Each one is a
/// card in the Milestones collection, foil once it's earned.
struct Milestone: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case words, dictations, streak, saved, speed

        var symbol: String {
            switch self {
            case .words: "text.bubble.fill"
            case .dictations: "waveform"
            case .streak: "flame.fill"
            case .saved: "hourglass"
            case .speed: "hare.fill"
            }
        }

        /// The card's corner, short.
        var label: String {
            switch self {
            case .words: "Words"
            case .dictations: "Dictations"
            case .streak: "Streak"
            case .saved: "Time saved"
            case .speed: "Speed"
            }
        }

        /// The section heading in the collection.
        var title: String {
            switch self {
            case .words: "Words said"
            case .dictations: "Dictations"
            case .streak: "Days in a row"
            case .saved: "Time saved"
            case .speed: "Fastest dictation"
            }
        }

        /// What counts, in one line under the heading.
        var explain: String {
            switch self {
            case .words: "Every word that got pasted, all added up."
            case .dictations: "Each time you talked instead of typing."
            case .streak: "Days you dictated something, one after the other. Your best run counts."
            case .saved: "Typing the same words at your typing speed, minus the time spent talking."
            case .speed: "Words a minute in one dictation of at least 8 words."
            }
        }

        /// Where you are now: "46,114 words", "best 14 days".
        func now(_ value: Double) -> String {
            switch self {
            case .words: "\(Format.number(Int(value))) words"
            case .dictations: "\(Format.number(Int(value))) so far"
            case .streak: "best \(Int(value)) \(Int(value) == 1 ? "day" : "days")"
            case .saved: value < 1 ? "\(Int(value * 60)) min" : String(format: "%.1f h", value)
            case .speed: "best \(Int(value)) wpm"
            }
        }
    }

    enum Tier: Int, Comparable {
        case bronze, silver, gold, holo
        static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
        var name: String {
            switch self {
            case .bronze: "Bronze"
            case .silver: "Silver"
            case .gold: "Gold"
            case .holo: "Holo"
            }
        }
    }

    let kind: Kind
    let goal: Int
    let tier: Tier
    /// When it was reached; nil while it's still ahead.
    var earned: Date?
    /// How far along, 0 to 1. 1 once earned.
    var progress: Double
    /// Its place in the whole set, like a collector's card: 7 of 44.
    var number = 0

    var id: String { "\(kind.rawValue)-\(goal)" }

    var value: String {
        switch kind {
        case .words, .dictations:
            goal >= 1_000_000 ? "\(goal / 1_000_000)M"
                : goal >= 1000 ? (goal % 1000 == 0 ? "\(goal / 1000)K" : String(format: "%.1fK", Double(goal) / 1000))
                : "\(goal)"
        case .streak, .speed: "\(goal)"
        case .saved: "\(goal)h"
        }
    }

    var caption: String {
        switch kind {
        case .words: "words said"
        case .dictations: goal == 1 ? "dictation" : "dictations"
        case .streak: "days in a row"
        case .saved: goal == 1 ? "hour saved" : "hours saved"
        case .speed: "words a minute"
        }
    }

    /// The milestone in a sentence: "Say 25,000 words".
    var goalText: String {
        switch kind {
        case .words: "Say \(Format.number(goal)) words"
        case .dictations: "Dictate \(Format.number(goal)) times"
        case .streak: "Dictate \(goal) days in a row"
        case .saved: "Save \(goal) \(goal == 1 ? "hour" : "hours") of typing"
        case .speed: "Talk \(goal) words a minute"
        }
    }

    /// One line for when it's held up close.
    var story: String {
        switch kind {
        case .words:
            let pages = goal / 300
            return pages >= 2 ? "About \(Format.number(pages)) pages, all said out loud." : "Your first page, said out loud."
        case .dictations: return "\(Format.number(goal)) times you talked instead of typing."
        case .streak: return "\(goal) days without missing one."
        case .saved: return "Time you'd have spent typing at your speed."
        case .speed: return "About \(max(1, goal / 40))× as fast as typing on a phone."
        }
    }
}

enum Milestones {
    static let goals: [Milestone.Kind: [(Int, Milestone.Tier)]] = [
        .words: [(1_000, .bronze), (5_000, .bronze), (10_000, .silver), (25_000, .silver), (50_000, .gold),
                 (100_000, .gold), (250_000, .gold), (500_000, .holo), (1_000_000, .holo), (2_000_000, .holo),
                 (5_000_000, .holo), (10_000_000, .holo)],
        .dictations: [(10, .bronze), (50, .bronze), (100, .silver), (250, .silver), (500, .gold), (1_000, .gold),
                      (2_500, .gold), (5_000, .holo), (10_000, .holo), (25_000, .holo)],
        .streak: [(3, .bronze), (7, .silver), (14, .gold), (30, .gold), (60, .holo), (100, .holo), (200, .holo), (365, .holo)],
        .saved: [(1, .bronze), (5, .silver), (10, .gold), (25, .gold), (50, .holo), (100, .holo), (250, .holo), (500, .holo)],
        .speed: [(120, .bronze), (160, .silver), (200, .gold), (250, .holo), (300, .holo)],
    ]

    /// Every milestone, with when each was reached. `items` newest first, as the History query gives them.
    static func all(items: [Dictation], typingWPM: Int) -> [Milestone] {
        progress(items: items, typingWPM: typingWPM).milestones
    }

    /// Every milestone, and where each kind is now.
    static func progress(items: [Dictation], typingWPM: Int) -> (milestones: [Milestone], now: [Milestone.Kind: Double]) {
        let cal = Calendar.current
        var reached: [String: Date] = [:]
        var words = 0, count = 0, fastest = 0
        var saved = 0.0
        var days: [Date] = []
        let wpm = Double(max(10, typingWPM))
        for d in items.reversed() {
            words += d.words
            count += 1
            saved += max(0, Double(d.words) / wpm * 60 - d.audioSeconds - Double(d.latencyMs) / 1000)
            mark(.words, words, d.date, &reached)
            mark(.dictations, count, d.date, &reached)
            mark(.saved, Int(saved / 3600), d.date, &reached)
            // The same rule as the fun fact: short clips give silly speeds.
            if d.audioSeconds >= 4, d.words >= 8 {
                let speed = Int(Double(d.words) / d.audioSeconds * 60)
                if speed < 320, speed > fastest {
                    fastest = speed
                    mark(.speed, speed, d.date, &reached)
                }
            }
            let day = cal.startOfDay(for: d.date)
            if days.last != day { days.append(day) }
        }
        // Days in a row, the first time each run length was reached.
        var run = 0, best = 0
        for (i, day) in days.enumerated() {
            run = i > 0 && cal.date(byAdding: .day, value: 1, to: days[i - 1]) == day ? run + 1 : 1
            best = max(best, run)
            mark(.streak, run, day, &reached)
        }

        let now: [Milestone.Kind: Double] = [.words: Double(words), .dictations: Double(count), .streak: Double(best),
                                             .saved: saved / 3600, .speed: Double(fastest)]
        var out: [Milestone] = []
        for kind in Milestone.Kind.allCases {
            for (goal, tier) in goals[kind] ?? [] {
                out.append(Milestone(kind: kind, goal: goal, tier: tier, earned: reached["\(kind.rawValue)-\(goal)"],
                                     progress: min(1, (now[kind] ?? 0) / Double(goal))))
            }
        }
        for i in out.indices { out[i].number = i + 1 }
        return (out, now)
    }

    private static func mark(_ kind: Milestone.Kind, _ value: Int, _ date: Date, _ reached: inout [String: Date]) {
        for (goal, _) in goals[kind] ?? [] where value >= goal {
            let key = "\(kind.rawValue)-\(goal)"
            if reached[key] == nil { reached[key] = date }
        }
    }

    /// The latest ones earned, newest first.
    static func recent(_ all: [Milestone], _ n: Int) -> [Milestone] {
        Array(all.filter { $0.earned != nil }.sorted { $0.earned! > $1.earned! }.prefix(n))
    }

    /// The one still ahead that's closest to done.
    static func next(_ all: [Milestone]) -> Milestone? {
        Milestone.Kind.allCases.compactMap { k in all.first { $0.kind == k && $0.earned == nil } }
            .max { $0.progress < $1.progress }
    }
}
