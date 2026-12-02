import Charts
import SwiftData
import SwiftUI

/// The Mac's Stats page, from the History synced through iCloud.
struct StatsTab: View {
    @Query(sort: \Dictation.date, order: .reverse) private var all: [Dictation]
    @Query private var vocab: [VocabEntry]

    var body: some View {
        let s = Stats(items: all, typingWPM: Prefs.typingWPM)
        let more = Insights(items: all, vocab: vocab)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        Tile(title: "Today", value: Format.number(s.todayWords), note: "words in \(s.todayDictations) dictations")
                        Tile(title: "All time", value: Format.number(s.totalWords), note: "next: \(Format.number(s.nextMilestone))")
                        Tile(title: "Speaking", value: "\(s.speakingWPM) wpm",
                             note: s.fasterThanTyping > 0 ? String(format: "%.1f× faster than typing", s.fasterThanTyping) : "")
                        Tile(title: "Time saved", value: Format.duration(s.secondsSaved), note: "against typing at \(s.typingWPM) wpm")
                        Tile(title: "Streak", value: "\(s.streakDays) \(s.streakDays == 1 ? "day" : "days")",
                             note: "longest \(more.longestStreak)")
                        Tile(title: "Talked", value: Format.duration(more.talkSeconds), note: "\(more.daysActive) days with Verbatim")
                    }

                    Card(title: "Last 14 days") {
                        Chart(s.perDay, id: \.day) { d in
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Words", d.words))
                                .foregroundStyle(Color.blue.gradient)
                                .cornerRadius(3)
                        }
                        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 3)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                        .frame(height: 160)
                    }

                    if !s.topApps.isEmpty {
                        Card(title: "Where you dictate") {
                            VStack(spacing: 8) {
                                ForEach(s.topApps, id: \.name) { a in
                                    HStack {
                                        Text(a.name)
                                        Spacer()
                                        Text(Format.number(a.words)).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    if !more.topWords.isEmpty {
                        Card(title: "Your words") {
                            Text(more.topWords.prefix(12).map(\.name).joined(separator: " · "))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Stats")
        }
    }
}

private struct Tile: View {
    let title: String
    let value: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .padding(14)
        .background(.fill.quinary, in: .rect(cornerRadius: 18))
    }
}

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.fill.quinary, in: .rect(cornerRadius: 18))
    }
}
