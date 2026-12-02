import Foundation

/// A round number reached: words said, dictations, days in a row, hours saved. Each one is a card on the
/// Stats page, foil once it's earned.
struct Milestone: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case words, dictations, streak, saved

        var symbol: String {
            switch self {
            case .words: "text.bubble.fill"
            case .dictations: "waveform"
            case .streak: "flame.fill"
            case .saved: "hourglass"
            }
        }

        var label: String {
            switch self {
            case .words: "Words"
            case .dictations: "Dictations"
            case .streak: "Streak"
            case .saved: "Time saved"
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
    /// The number card number, like a collector's set: "07/24".
    var number = 0

    var id: String { "\(kind.rawValue)-\(goal)" }

    var value: String {
        switch kind {
        case .words, .dictations: goal >= 1_000_000 ? "\(goal / 1_000_000)M" : goal >= 1000 ? "\(goal / 1000)K" : "\(goal)"
        case .streak: "\(goal)"
        case .saved: "\(goal)h"
        }
    }

    var caption: String {
        switch kind {
        case .words: "words said"
        case .dictations: goal == 1 ? "dictation" : "dictations"
        case .streak: "days in a row"
        case .saved: goal == 1 ? "hour saved" : "hours saved"
        }
    }

    /// One line for the back of the card.
    var story: String {
        switch kind {
        case .words:
            let pages = goal / 300
            return pages >= 2 ? "About \(Format.number(pages)) pages, all said out loud." : "Your first page, said out loud."
        case .dictations: return "\(Format.number(goal)) times you talked instead of typing."
        case .streak: return "\(goal) days without missing one."
        case .saved: return "Time you'd have spent typing at your speed."
        }
    }
}

enum Milestones {
    static let goals: [Milestone.Kind: [(Int, Milestone.Tier)]] = [
        .words: [(1_000, .bronze), (5_000, .bronze), (10_000, .silver), (25_000, .silver), (50_000, .gold),
                 (100_000, .gold), (250_000, .holo), (500_000, .holo), (1_000_000, .holo)],
        .dictations: [(10, .bronze), (100, .silver), (500, .gold), (1_000, .gold), (5_000, .holo)],
        .streak: [(3, .bronze), (7, .silver), (14, .gold), (30, .holo), (100, .holo)],
        .saved: [(1, .bronze), (5, .silver), (10, .gold), (25, .holo), (50, .holo)],
    ]

    /// Every milestone, with when each was reached. `items` newest first, as the History query gives them.
    static func all(items: [Dictation], typingWPM: Int) -> [Milestone] {
        let cal = Calendar.current
        var reached: [String: Date] = [:]
        var words = 0, count = 0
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

        let now: [Milestone.Kind: Double] = [.words: Double(words), .dictations: Double(count), .streak: Double(best), .saved: saved / 3600]
        var out: [Milestone] = []
        for kind in Milestone.Kind.allCases {
            for (goal, tier) in goals[kind] ?? [] {
                let m = Milestone(kind: kind, goal: goal, tier: tier, earned: reached["\(kind.rawValue)-\(goal)"],
                                  progress: min(1, (now[kind] ?? 0) / Double(goal)))
                out.append(m)
            }
        }
        for i in out.indices { out[i].number = i + 1 }
        return out
    }

    private static func mark(_ kind: Milestone.Kind, _ value: Int, _ date: Date, _ reached: inout [String: Date]) {
        for (goal, _) in goals[kind] ?? [] where value >= goal {
            let key = "\(kind.rawValue)-\(goal)"
            if reached[key] == nil { reached[key] = date }
        }
    }

    /// What the Stats page shows: the ones earned, newest first, then the next one of each kind.
    static func shown(_ all: [Milestone]) -> [Milestone] {
        let earned = all.filter { $0.earned != nil }.sorted { $0.earned! > $1.earned! }
        let next = Milestone.Kind.allCases.compactMap { k in all.first { $0.kind == k && $0.earned == nil } }
            .sorted { $0.progress > $1.progress }
        return earned + next
    }
}
