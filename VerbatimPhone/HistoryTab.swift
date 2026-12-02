import SwiftData
import SwiftUI

/// The Mac's History on the iPhone: every dictation by day, with the app it went into. Synced through iCloud,
/// so deleting one here deletes it on the Mac too.
struct HistoryTab: View {
    @Query(sort: \Dictation.date, order: .reverse) private var all: [Dictation]
    @Environment(\.modelContext) private var context
    @State private var search = ""
    @State private var language = "all"

    private var days: [(day: Date, items: [Dictation])] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let shown = all.filter { d in
            (language == "all" || d.language == language) &&
            (q.isEmpty || d.text.localizedCaseInsensitiveContains(q) || (d.appName ?? "").localizedCaseInsensitiveContains(q))
        }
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
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(days, id: \.day) { group in
                        SectionTitle(title: Self.dayTitle(group.day), detail: Self.summary(group.items))
                            .padding(.top, 14)
                            .padding(.horizontal, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(group.items.enumerated()), id: \.element.persistentModelID) { i, d in
                                if i > 0 { Divider().padding(.leading, 16) }
                                NavigationLink(value: d) { DictationRow(d: d) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button { Clipboard.copy(d.text) } label: { Label("Copy", systemImage: "doc.on.doc") }
                                        Divider()
                                        Button(role: .destructive) { delete(d) } label: { Label("Delete", systemImage: "trash") }
                                    }
                            }
                        }
                        .tile()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .overlay {
                if all.isEmpty {
                    ContentUnavailableView("Nothing dictated yet", systemImage: "waveform",
                                           description: Text("What you dictate on your Mac shows up here, with what you said and what got pasted."))
                } else if days.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("History")
            .toolbarTitleDisplayMode(.inlineLarge)
            .navigationDestination(for: Dictation.self) { DictationDetail(d: $0) { delete($0) } }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search what you said")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Language", selection: $language) {
                            Text("All languages").tag("all")
                            Text("English").tag("en")
                            Text("Italian").tag("it")
                        }
                    } label: {
                        Label("Language", systemImage: language == "all" ? "globe" : "globe.badge.chevron.backward")
                    }
                }
            }
        }
    }

    private func delete(_ d: Dictation) {
        context.delete(d)
        try? context.save()
    }

    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    /// "12 · 840 words"
    static func summary(_ items: [Dictation]) -> String {
        let words = items.reduce(0) { $0 + $1.words }
        return "\(items.count) · \(Format.number(words)) words"
    }

    static func engineName(_ engine: String) -> String {
        switch engine {
        case "groq": "Groq cloud"
        case "parakeet": "Parakeet, on the Mac"
        case "whisper": "Whisper, on the Mac"
        default: "Apple, on the Mac"
        }
    }
}

/// The time, then what was pasted, then the app it went into (its icon from the Mac) and how long it was.
private struct DictationRow: View {
    let d: Dictation

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(d.text).lineLimit(3).lineSpacing(2).multilineTextAlignment(.leading)
            HStack(spacing: 5) {
                AppIconView(bundleID: d.appBundleID, size: 16)
                Text(d.appName ?? "Unknown app").lineLimit(1)
                Text("·").foregroundStyle(.tertiary)
                Text("\(d.words) words")
                Spacer(minLength: 8)
                Text(d.date.shortTime).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(.rect)
    }
}

/// What got pasted, what was said, and the rest, like the Mac's inspector.
private struct DictationDetail: View {
    let d: Dictation
    let onDelete: (Dictation) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    AppIconView(bundleID: d.appBundleID, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.appName ?? "Unknown app").font(.headline)
                        Text(d.date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pasted").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(d.text).textSelection(.enabled).lineSpacing(3)
                }
                .padding(16)
                .tile()
                if !d.raw.isEmpty, d.raw != d.text {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("What you said").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(d.raw).foregroundStyle(.secondary).textSelection(.enabled).lineSpacing(3)
                    }
                    .padding(16)
                    .tile()
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    row("Language", Format.languageName(d.language))
                    row("Words", "\(d.words)")
                    row("Speaking", Format.duration(d.audioSeconds))
                    row("Ready in", Format.seconds(d.latencyMs))
                    row("Engine", HistoryTab.engineName(d.engine))
                }
                .font(.callout)
                .padding(16)
                .tile()
            }
            .padding(16)
        }
        .navigationTitle(d.date.formatted(date: .omitted, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Clipboard.copy(d.text)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { dismiss(); onDelete(d) } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v)
        }
    }
}
