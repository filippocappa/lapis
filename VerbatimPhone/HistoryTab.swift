import SwiftData
import SwiftUI

/// Every dictation, newest first, by day. Synced with the Mac through iCloud: deleting one here deletes it there.
struct HistoryTab: View {
    @Query(sort: \Dictation.date, order: .reverse) private var all: [Dictation]
    @Environment(\.modelContext) private var context
    @State private var search = ""

    private var days: [(day: Date, items: [Dictation])] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? all : all.filter { $0.text.localizedCaseInsensitiveContains(q) || ($0.appName ?? "").localizedCaseInsensitiveContains(q) }
        let cal = Calendar.current
        var out: [(day: Date, items: [Dictation])] = []
        for d in shown {
            let day = cal.startOfDay(for: d.date)
            if out.last?.day == day { out[out.count - 1].items.append(d) } else { out.append((day, [d])) }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(days, id: \.day) { group in
                    Section(Self.dayTitle(group.day)) {
                        ForEach(group.items) { d in
                            NavigationLink(value: d) { DictationRow(d: d) }
                        }
                        .onDelete { offsets in
                            for i in offsets { context.delete(group.items[i]) }
                            try? context.save()
                        }
                    }
                }
            }
            .overlay {
                if all.isEmpty {
                    ContentUnavailableView("No dictations yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("What you dictate on your Mac shows up here."))
                } else if days.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: Dictation.self) { DictationDetail(d: $0) }
            .searchable(text: $search)
        }
    }

    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

private struct DictationRow: View {
    let d: Dictation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(d.text).lineLimit(3)
            Text([d.appName, d.date.formatted(date: .omitted, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private struct DictationDetail: View {
    let d: Dictation
    @State private var copied = false

    var body: some View {
        List {
            Section {
                Text(d.text).textSelection(.enabled)
            }
            Section {
                LabeledContent("When", value: d.date.formatted(date: .abbreviated, time: .shortened))
                if let app = d.appName { LabeledContent("App", value: app) }
                LabeledContent("Words", value: Format.number(d.words))
                LabeledContent("Spoken for", value: Format.duration(d.audioSeconds))
                if !d.engine.isEmpty { LabeledContent("Written by", value: d.engine) }
                if d.language != nil { LabeledContent("Language", value: Format.languageName(d.language)) }
            }
            if !d.raw.isEmpty, d.raw != d.text {
                Section("What was heard") {
                    Text(d.raw).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .navigationTitle(d.date.formatted(date: .omitted, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                UIPasteboard.general.string = d.text
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
        }
    }
}
